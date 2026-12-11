import Cocoa
import AVKit
import AVFoundation
import CryptoKit
import AppIntents
import UniformTypeIdentifiers
import FlutterMacOS
import Security
import Darwin

// The Rust ABI is loaded from the signed application bundle, never a user path.
private final class NativeTransport: @unchecked Sendable {
  typealias Connect = @convention(c) (UnsafePointer<CChar>, UnsafePointer<UInt8>) -> OpaquePointer?
  typealias Request = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
  typealias UploadChunk = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<UInt8>, UInt, UnsafePointer<CChar>, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
  typealias PlaybackStart = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
  typealias PlaybackStop = @convention(c) (OpaquePointer) -> Void
  typealias Redeem = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
  typealias Locator = @convention(c) (OpaquePointer) -> UnsafeMutablePointer<CChar>?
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

  private func savedQuery() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "org.lartheca.client.connection",
      kSecAttrAccount as String: "single-server-v1",
      kSecAttrSynchronizable as String: false,
      kSecUseDataProtectionKeychain as String: true,
    ]
  }

  private func loadSaved() throws -> [String: String]? {
    var query = savedQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess else { throw Failure.identity(status) }
    guard let data = item as? Data,
          let value = try JSONSerialization.jsonObject(with: data) as? [String: String],
          let locator = value["locator"], !locator.isEmpty else {
      throw Failure.identity(errSecDecode)
    }
    return value
  }

  private func storeSaved(_ value: [String: String]) throws {
    let data = try JSONSerialization.data(withJSONObject: value)
    let query = savedQuery()
    let update = [kSecValueData as String: data]
    let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
    if status == errSecSuccess { return }
    guard status == errSecItemNotFound else { throw Failure.identity(status) }
    var add = query
    add[kSecValueData as String] = data
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let result = SecItemAdd(add as CFDictionary, nil)
    guard result == errSecSuccess else { throw Failure.identity(result) }
  }

  private func locator() throws -> String {
    guard let handle else { throw Failure.connection }
    let get = try symbol("lartheca_server_locator", as: Locator.self)
    let free = try symbol("lartheca_free", as: Free.self)
    guard let value = get(handle) else { throw Failure.connection }
    defer { free(value) }
    return String(cString: value)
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
    case "restore":
      guard let saved = try loadSaved() else { return nil }
      _ = try exchange("connect", ["ticket": saved["locator"]!])
      return ["session": saved["session"] ?? "", "email": saved["email"] ?? ""]
    case "remember":
      guard let session = args["session"] as? String,
            let email = args["email"] as? String,
            session.utf8.count <= 512, email.utf8.count <= 254 else { throw Failure.arguments }
      try storeSaved(["locator": try locator(), "session": session, "email": email])
      return nil
    case "clearSession":
      if let handle, let stop = try? symbol("lartheca_playback_stop", as: PlaybackStop.self) { stop(handle) }
      if var saved = try loadSaved() {
        saved["session"] = ""
        try storeSaved(saved)
      }
      return nil
    case "forget":
      let status = SecItemDelete(savedQuery() as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.identity(status) }
      try close()
      return nil
    case "disconnect":
      try close()
      return nil
    case "playbackStart":
      guard let handle, let item = args["item"] as? String,
            let options = args["options"] as? String,
            let session = args["session"] as? String,
            let unlock = args["unlock"] as? String,
            [item, options, session, unlock].allSatisfy({ !$0.utf8.contains(0) }),
            options.utf8.count <= 8192 else { throw Failure.arguments }
      let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
      let start = try symbol("lartheca_playback_start", as: PlaybackStart.self)
      let free = try symbol("lartheca_free", as: Free.self)
      let response = item.withCString { i in options.withCString { o in
        session.withCString { s in unlock.withCString { u in
          nonce.withCString { n in start(handle, i, o, s, u, n) }
        } }
      } }
      guard let response else { throw Failure.connection }
      defer { free(response) }
      return try JSONSerialization.jsonObject(with: Data(String(cString: response).utf8))
    case "playbackStop":
      if let handle {
        let stop = try symbol("lartheca_playback_stop", as: PlaybackStop.self)
        stop(handle)
      }
      return nil
    case "uploadChunk":
      guard let handle, let path = args["path"] as? String,
            let body = args["body"] as? FlutterStandardTypedData,
            let session = args["session"] as? String,
            let unlock = args["unlock"] as? String,
            !session.isEmpty, !unlock.isEmpty,
            !body.data.isEmpty, body.data.count <= 512 * 1024,
            [path, session, unlock].allSatisfy({ !$0.utf8.contains(0) }) else {
        throw Failure.arguments
      }
      let upload = try symbol("lartheca_upload_chunk", as: UploadChunk.self)
      let free = try symbol("lartheca_free", as: Free.self)
      let response = path.withCString { p in
        session.withCString { s in unlock.withCString { u in
          body.data.withUnsafeBytes { bytes in
            upload(handle, p, bytes.bindMemory(to: UInt8.self).baseAddress!,
                   UInt(body.data.count), s, u)
          }
        } }
      }
      guard let response else { throw Failure.connection }
      defer { free(response) }
      return try JSONSerialization.jsonObject(with: Data(String(cString: response).utf8))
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
    perform(method, args: call.arguments as? [String: Any] ?? [:], result: result)
  }

  func perform(_ method: String, args: [String: Any], result: @escaping FlutterResult) {
    guard ["connect", "disconnect", "request", "redeem", "restore", "remember", "clearSession", "forget", "uploadChunk", "playbackStart", "playbackStop"].contains(method) else {
      result(FlutterMethodNotImplemented)
      return
    }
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

// The first shortcut opens the app only. It never grants access to a profile,
// exports media metadata or performs an authenticated operation in the background.
@available(macOS 13.0, *)
struct OpenLarthecaIntent: AppIntent {
  static let title: LocalizedStringResource = "Open Lartheca"
  static let description = IntentDescription("Open the Lartheca client and use its normal authentication flow.")
  static let openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.windows.first(where: { $0 is MainFlutterWindow })?.makeKeyAndOrderFront(nil)
    return .result()
  }
}

@available(macOS 13.0, *)
struct LarthecaShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: OpenLarthecaIntent(),
      phrases: ["Open \(.applicationName)", "Ouvre \(.applicationName)"],
      shortTitle: "Open Lartheca",
      systemImageName: "play.rectangle"
    )
  }
}

// The sheet holds the foreground playback lifecycle. Closing it immediately
// stops local decoding and then revokes the remote playback grant.
private final class PlaybackSheet: NSObject {
  let panel: NSPanel
  private let player: AVPlayer
  private let playerView = AVPlayerView()
  private let statusLabel = NSTextField(labelWithString: "")
  private var observation: NSKeyValueObservation?
  private var onClose: ((Bool) -> Void)?
  private var failed = false;

  init(url: URL, title: String, mode: String, closeLabel: String,
       failureLabel: String, onClose: @escaping (Bool) -> Void) {
    player = AVPlayer(url: url)
    panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    self.onClose = onClose
    super.init()
    panel.title = title
    panel.minSize = NSSize(width: 420, height: 300)
    playerView.player = player
    playerView.controlsStyle = .floating
    playerView.showsFullScreenToggleButton = true
    playerView.allowsPictureInPicturePlayback = false
    playerView.translatesAutoresizingMaskIntoConstraints = false
    let close = NSButton(title: closeLabel, target: self, action: #selector(finish))
    close.keyEquivalent = "\u{1b}"
    close.translatesAutoresizingMaskIntoConstraints = false
    statusLabel.stringValue = mode
    statusLabel.lineBreakMode = .byTruncatingTail
    statusLabel.translatesAutoresizingMaskIntoConstraints = false
    let root = NSView()
    root.addSubview(playerView)
    root.addSubview(statusLabel)
    root.addSubview(close)
    panel.contentView = root
    NSLayoutConstraint.activate([
      playerView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      playerView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      playerView.topAnchor.constraint(equalTo: root.topAnchor),
      playerView.bottomAnchor.constraint(equalTo: close.topAnchor, constant: -12),
      statusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
      statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -12),
      statusLabel.centerYAnchor.constraint(equalTo: close.centerYAnchor),
      close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
      close.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
    ])
    observation = player.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
      if item.status == .failed {
        DispatchQueue.main.async {
          self?.failed = true
          self?.statusLabel.stringValue = failureLabel
        }
      }
    }
  }

  func play() { player.play() }

  @objc func finish() {
    guard let callback = onClose else { return }
    onClose = nil
    observation = nil
    player.pause()
    player.replaceCurrentItem(with: nil)
    playerView.player = nil
    callback(failed)
  }
}

class MainFlutterWindow: NSWindow {
  private let transport = NativeTransport()
  private var originalIcon: NSImage?
  private var brandingName = "Lartheca"
  private var playbackSheet: PlaybackSheet?
  private var playbackStarting = false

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
    channel.setMethodCallHandler { [weak self, transport] call, result in
      if call.method == "applyBranding" {
        guard let self else { result(nil); return }
        self.applyBranding(call, result: result)
      } else if call.method == "playMedia" {
        guard let self else { result(nil); return }
        self.playMedia(call, result: result)
      } else if call.method == "pickMediaFile" {
        guard let self else { result(nil); return }
        self.pickMediaFile(result: result)
      } else if call.method == "hashMediaFile" {
        guard let self else { result(nil); return }
        self.hashMediaFile(call, result: result)
      } else if call.method == "pickAppearanceImage" {
        guard let self else {
          result(FlutterError(code: "WINDOW_UNAVAILABLE", message: "Window unavailable.", details: nil))
          return
        }
        self.pickAppearanceImage(result: result)
      } else {
        transport.invoke(call, result: result)
      }
    }

    originalIcon = NSApp.applicationIconImage
    super.awakeFromNib()
  }

  private func playMedia(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard !playbackStarting, playbackSheet == nil,
          let args = call.arguments as? [String: Any] else {
      result(FlutterError(code: "PLAYBACK_BUSY", message: "Playback already open.", details: nil))
      return
    }
    playbackStarting = true
    transport.perform("playbackStart", args: args) { [weak self] response in
      guard let self else { result(nil); return }
      self.playbackStarting = false
      guard let map = response as? [String: Any], map["status"] as? Int == 201 else {
        result(response)
        return
      }
      guard let body = map["body"] as? [String: Any],
            let raw = body["url"] as? String, let url = URL(string: raw),
            url.scheme == "http", url.host == "127.0.0.1",
            let mode = body["mode"] as? String else {
        self.transport.perform("playbackStop", args: [:]) { _ in
          result(FlutterError(code: "PLAYBACK_INVALID", message: "Invalid playback grant.", details: nil))
        }
        return
      }
      let fr = args["language"] as? String == "fr"
      let label: String
      switch mode {
      case "direct_play": label = "Direct Play"
      case "direct_stream": label = "Direct Stream"
      default: label = fr ? "HLS · Transcodage" : "HLS · Transcoding"
      }
      let sheet = PlaybackSheet(url: url, title: args["title"] as? String ?? "Lartheca",
        mode: label, closeLabel: fr ? "Fermer" : "Close",
        failureLabel: fr ? "Lecture interrompue. Vérifiez le serveur ou choisissez un autre mode."
          : "Playback interrupted. Check the server or choose another mode.") { [weak self] failed in
          guard let self, let active = self.playbackSheet else { result(nil); return }
          if self.attachedSheet === active.panel { self.endSheet(active.panel) }
          self.playbackSheet = nil
          self.transport.perform("playbackStop", args: [:]) { _ in
            result(["status": failed ? 422 : 200, "body": ["mode": mode]])
          }
        }
      self.playbackSheet = sheet
      self.beginSheet(sheet.panel) { [weak sheet] _ in sheet?.finish() }
      sheet.play()
    }
  }

  private func applyBranding(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let name = args["name"] as? String ?? "Lartheca"
    guard !name.isEmpty, name.count <= 64,
          name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
      result(FlutterError(code: "INVALID_ARGUMENT", message: "Invalid server name.", details: nil))
      return
    }
    var icon = originalIcon
    if let bytes = args["logo"] as? FlutterStandardTypedData {
      guard bytes.data.count <= 512 * 1024, let decoded = NSImage(data: bytes.data) else {
        result(FlutterError(code: "INVALID_ARGUMENT", message: "Invalid branding image.", details: nil))
        return
      }
      icon = decoded
    }
    brandingName = name
    title = name == "Lartheca" ? name : "\(name) — Lartheca"
    NSApp.applicationIconImage = icon
    if let menu = NSApp.mainMenu?.items.first?.submenu,
       let about = menu.items.first(where: { $0.action == #selector(NSApplication.orderFrontStandardAboutPanel(_:)) || $0.action == #selector(showBrandedAbout(_:)) }) {
      about.title = "About \(name)"
      about.target = self
      about.action = #selector(showBrandedAbout(_:))
    }
    result(nil)
  }

  @objc private func showBrandedAbout(_ sender: Any?) {
    var options: [NSApplication.AboutPanelOptionKey: Any] = [
      .applicationName: brandingName == "Lartheca" ? "Lartheca" : "\(brandingName) — Lartheca",
      .credits: NSAttributedString(string: "Lartheca client. Server-controlled appearance does not change the application publisher or signature.")
    ]
    if let icon = NSApp.applicationIconImage { options[.applicationIcon] = icon }
    NSApp.orderFrontStandardAboutPanel(options: options)
  }

  // Only a user-selected file may be hashed. No path is persisted.
  private var selectedMediaURL: URL?
  private let mediaHashQueue = DispatchQueue(label: "org.lartheca.media-hash", qos: .utility)

  private func pickMediaFile(result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = false
    panel.beginSheetModal(for: self) { [weak self] response in
      guard let self, response == .OK, let url = panel.url else {
        result(nil)
        return
      }
      self.selectedMediaURL = url
      result(url.path)
    }
  }

  private func hashMediaFile(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let path = args["path"] as? String,
          let url = selectedMediaURL, url.path == path else {
      result(FlutterError(code: "INVALID_ARGUMENT", message: "Select a media file first.", details: nil))
      return
    }
    mediaHashQueue.async {
      do {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        var size: UInt64 = 0
        while let chunk = try handle.read(upToCount: 512 * 1024), !chunk.isEmpty {
          size += UInt64(chunk.count)
          guard size <= 100 * 1024 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
          hash.update(data: chunk)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        DispatchQueue.main.async { result(digest) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "MEDIA_READ", message: "Unable to read the selected media file.", details: nil))
        }
      }
    }
  }

  private func pickAppearanceImage(result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.png, .jpeg]
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = false
    panel.beginSheetModal(for: self) { response in
      guard response == .OK, let url = panel.url else {
        result(nil)
        return
      }
      do {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let limit = 512 * 1024
        var data = Data()
        while data.count <= limit {
          let chunk = try handle.read(upToCount: min(65536, limit + 1 - data.count)) ?? Data()
          if chunk.isEmpty { break }
          data.append(chunk)
        }
        guard !data.isEmpty, data.count <= limit else {
          result(FlutterError(code: "IMAGE_SIZE", message: "Choose an image up to 512 KiB.", details: nil))
          return
        }
        result(FlutterStandardTypedData(bytes: data))
      } catch {
        result(FlutterError(code: "IMAGE_READ", message: "Unable to read the selected image.", details: nil))
      }
    }
  }
}
