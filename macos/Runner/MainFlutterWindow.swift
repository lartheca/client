import Cocoa
import FlutterMacOS
import Security
import Darwin

// The Rust ABI is loaded from the signed application bundle, never a user path.
private final class NativeTransport: @unchecked Sendable {
  typealias Connect = @convention(c) (UnsafePointer<CChar>, UnsafePointer<UInt8>) -> OpaquePointer?
  typealias Request = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
  typealias Redeem = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
  typealias Disconnect = @convention(c) (OpaquePointer) -> Void
  typealias Free = @convention(c) (UnsafeMutablePointer<CChar>) -> Void

  private let queue = DispatchQueue(label: "org.lartheca.transport")
  private var library: UnsafeMutableRawPointer?
  private var handle: OpaquePointer?

  private enum Failure: Error { case unavailable, identity(OSStatus), connection, arguments }

  private func symbol<T>(_ name: String, as type: T.Type) throws -> T {
    if library == nil {
      guard let url = Bundle.main.privateFrameworksURL?.appendingPathComponent("liblartheca_client_core.dylib") else {
        throw Failure.unavailable
      }
      library = dlopen(url.path, RTLD_NOW | RTLD_LOCAL)
    }
    guard let library, let address = dlsym(library, name) else { throw Failure.unavailable }
    return unsafeBitCast(address, to: type)
  }

  private func identity() throws -> Data {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "org.lartheca.client.identity",
      kSecAttrAccount as String: "iroh-v1",
      kSecAttrSynchronizable as String: false,
      kSecUseDataProtectionKeychain as String: true,
    ]
    var read = query
    read[kSecReturnData as String] = true
    read[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(read as CFDictionary, &item)
    if status == errSecSuccess {
      guard let data = item as? Data, data.count == 32 else { throw Failure.identity(errSecDecode) }
      return data
    }
    guard status == errSecItemNotFound else { throw Failure.identity(status) }
    var key = Data(count: 32)
    let random = key.withUnsafeMutableBytes { bytes in
      SecRandomCopyBytes(kSecRandomDefault, 32, bytes.baseAddress!)
    }
    guard random == errSecSuccess else { throw Failure.identity(random) }
    var add = query
    add[kSecValueData as String] = key
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let saved = SecItemAdd(add as CFDictionary, nil)
    if saved == errSecDuplicateItem { return try identity() }
    guard saved == errSecSuccess else { throw Failure.identity(saved) }
    return key
  }

  private func close() throws {
    if let handle {
      let disconnect = try symbol("lartheca_disconnect", as: Disconnect.self)
      self.handle = nil
      disconnect(handle)
    }
  }

  private func exchange(_ method: String, _ args: [String: Any]) throws -> Any? {
    switch method {
    case "connect":
      guard let ticket = args["ticket"] as? String, ticket.utf8.count <= 8192,
            !ticket.utf8.contains(0) else { throw Failure.arguments }
      try close()
      let connect = try symbol("lartheca_connect", as: Connect.self)
      var key = try identity()
      defer { key.resetBytes(in: 0..<key.count) }
      handle = ticket.withCString { text in
        key.withUnsafeBytes { bytes in
          connect(text, bytes.bindMemory(to: UInt8.self).baseAddress!)
        }
      }
      guard handle != nil else { throw Failure.connection }
      return true
    case "disconnect":
      try close()
      return nil
    case "request", "redeem":
      guard let handle, let path = args["path"] as? String,
            let body = args["body"] as? String else { throw Failure.arguments }
      let verb = args["method"] as? String ?? ""
      let session = args["session"] as? String ?? ""
      let unlock = args["unlock"] as? String ?? ""
      guard [path, body, verb, session, unlock].allSatisfy({ !$0.utf8.contains(0) }) else {
        throw Failure.arguments
      }
      let free = try symbol("lartheca_free", as: Free.self)
      let response: UnsafeMutablePointer<CChar>?
      if method == "redeem" {
        let redeem = try symbol("lartheca_redeem", as: Redeem.self)
        response = path.withCString { p in body.withCString { b in redeem(handle, p, b) } }
      } else {
        let request = try symbol("lartheca_request", as: Request.self)
        response = verb.withCString { v in path.withCString { p in body.withCString { b in
          session.withCString { s in unlock.withCString { u in request(handle, v, p, b, s, u) } }
        } } }
      }
      guard let response else { throw Failure.connection }
      defer { free(response) }
      let data = Data(String(cString: response).utf8)
      return try JSONSerialization.jsonObject(with: data)
    default:
      throw Failure.arguments
    }
  }

  func invoke(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let method = call.method
    guard ["connect", "disconnect", "request", "redeem"].contains(method) else {
      result(FlutterMethodNotImplemented)
      return
    }
    let args = call.arguments as? [String: Any] ?? [:]
    queue.async {
      let value: Any?
      do {
        value = try self.exchange(method, args)
      } catch {
        let code: String
        switch error {
        case Failure.identity(let status):
          NSLog("Lartheca Keychain operation failed: OSStatus %d", status)
          code = "KEYCHAIN"
        case Failure.unavailable: code = "NATIVE_LIBRARY"
        case Failure.arguments: code = "INVALID_ARGUMENT"
        default: code = "TRANSPORT"
        }
        value = FlutterError(code: code, message: "Native operation failed.", details: nil)
      }
      DispatchQueue.main.async { result(value) }
    }
  }
}

class MainFlutterWindow: NSWindow {
  private let transport = NativeTransport()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let channel = FlutterMethodChannel(
      name: "lartheca/iroh",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [transport] call, result in
      transport.invoke(call, result: result)
    }

    super.awakeFromNib()
  }
}
