import 'dart:convert';
import 'dart:typed_data';

import '../api/native_transport.dart';

class AppearanceAssets {
  AppearanceAssets(this.transport, this.session);

  final NativeTransport transport;
  final String session;
  final Map<String, Uint8List> _cache = {};

  static const maxBytes = 512 * 1024;
  static bool validId(Object? id) =>
      id is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(id);

  Future<Uint8List?> load(Object? id) async {
    if (!validId(id)) return null;
    final key = id as String;
    if (_cache.containsKey(key)) return _cache[key];
    try {
      final result = await transport.request(
        'GET', '/api/v1/appearance/assets/$key', session: session,
      );
      final body = result['body'];
      if (result['status'] != 200 || body is! Map ||
          !['image/png', 'image/jpeg'].contains(body['media_type'])) return null;
      final data = body['data'];
      if (data is! String || data.length > 699052) return null;
      final bytes = base64Decode(data);
      if (bytes.isEmpty || bytes.length > maxBytes) return null;
      if (_cache.length >= 8) _cache.remove(_cache.keys.first);
      _cache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }
}
