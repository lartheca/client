import 'package:flutter/services.dart';

/// The native implementation owns the device identity and connection.
/// Never persist or log ticket, session, unlock or response values here.
class NativeTransport {
  const NativeTransport();

  static const _channel = MethodChannel('lartheca/iroh');

  Future<bool> connect(String ticket) async =>
      await _channel.invokeMethod<bool>('connect', {'ticket': ticket}) ?? false;

  Future<void> disconnect() => _channel.invokeMethod<void>('disconnect');

  Future<Map<String, Object?>> request(
    String method,
    String path, {
    String body = '',
    String session = '',
    String unlock = '',
  }) async {
    final result = await _channel.invokeMapMethod<String, Object?>(
      'request',
      {
        'method': method,
        'path': path,
        'body': body,
        'session': session,
        'unlock': unlock,
      },
    );
    return result ?? const {'error': 'Native request failed'};
  }

  Future<Map<String, Object?>> redeem(String path, String body) async {
    final result = await _channel.invokeMapMethod<String, Object?>(
      'redeem',
      {'path': path, 'body': body},
    );
    return result ?? const {'error': 'Native request failed'};
  }
}
