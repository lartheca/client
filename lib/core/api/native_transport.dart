import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

/// The native implementation owns the device identity and connection.
/// Never persist or log ticket, session, unlock or response values here.
class NativeTransport {
  const NativeTransport();

  static const _channel = MethodChannel('lartheca/iroh');

  Future<void> applyBranding(String name, Uint8List? logo) async {
    await _channel.invokeMethod<void>('applyBranding', {'name': name, 'logo': logo});
  }

  Future<bool> openTrailer(String key, {String language = 'en'}) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(key)) return false;
    return await _channel.invokeMethod<bool>('openTrailer', {'key': key, 'language': language}) ?? false;
  }

  Future<Uint8List?> pickAppearanceImage() =>
      _channel.invokeMethod<Uint8List>('pickAppearanceImage');

  Future<String?> pickMediaFile() =>
      _channel.invokeMethod<String>('pickMediaFile');

  Future<String?> hashMediaFile(String path) =>
      _channel.invokeMethod<String>('hashMediaFile', {'path': path});

  Future<Map<String, Object?>> uploadChunk(
    String path, Uint8List body, {
    required String session,
    required String unlock,
  }) async {
    if (body.isEmpty || body.length > 512 * 1024) {
      throw ArgumentError('Invalid upload chunk size');
    }
    final result = await _channel.invokeMapMethod<String, Object?>(
      'uploadChunk', {'path': path, 'body': body, 'session': session, 'unlock': unlock});
    return result ?? const {'error': 'Native request failed'};
  }

  /// Open one device-bound grant. Only a short-lived loopback URL is returned.
  /// Never expose the server streaming token to the Flutter player.
  Future<Map<String, Object?>> startPlayback({
    required String itemId,
    required String options,
    required String session,
    required String unlock,
  }) async {
    final result = await _channel.invokeMapMethod<String, Object?>('playbackStart', {
      'item': itemId, 'options': options, 'session': session, 'unlock': unlock,
    });
    return result ?? const {'error': 'Native playback failed'};
  }

  /// Abort the private listener and revoke the remote playback grant.
  Future<void> stopPlayback() => _channel.invokeMethod<void>('playbackStop');

  /// Compact the existing macOS player window; no second stream is created.
  Future<bool> setFloatingPlayback(bool enabled) async =>
      await _channel.invokeMethod<bool>('setFloatingPlayback', {'enabled': enabled}) ?? false;

  Future<bool> connect(String ticket) async =>
      await _channel.invokeMethod<bool>('connect', {'ticket': ticket}) ?? false;

  Future<Map<String, String>?> restore() =>
      _channel.invokeMapMethod<String, String>('restore');

  Future<void> remember(String session, String email) =>
      _channel.invokeMethod<void>('remember', {'session': session, 'email': email});

  Future<void> clearSession() => _channel.invokeMethod<void>('clearSession');

  Future<void> forget() => _channel.invokeMethod<void>('forget');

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
