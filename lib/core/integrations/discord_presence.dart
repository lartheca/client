import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

const discordApplicationId = '1580867339128414301';

// Development-only override: LaunchServices may not preserve the terminal's
// TMPDIR, and a sandboxed process can receive a different Darwin temp directory.
const _debugSocketDirectory = String.fromEnvironment('LARTHECA_DISCORD_SOCKET_DIR');

List<String> discordSocketPaths(Iterable<String> directories, {required bool macOS}) {
  final paths = <String>{};
  for (final raw in directories) {
    if (!raw.startsWith('/') || raw.contains('\u0000')) continue;
    final directory = raw.replaceFirst(RegExp(r'/+$'), '');
    for (var index = 0; index < 10; index++) {
      final path = '$directory/discord-ipc-$index';
      if (utf8.encode(path).length < (macOS ? 104 : 108)) paths.add(path);
    }
  }
  return paths.toList(growable: false);
}

/// Local Discord IPC only. Never accepts account credentials, stream URLs,
/// media identifiers, server paths or other private server metadata.
Map<String, Object?> discordActivity({
  required bool playing,
  required bool shareTitle,
  required String title,
  required bool shareProgress,
  required int positionMs,
  required int durationMs,
  required double rate,
  required bool french,
  required DateTime now,
}) {
  final clean = String.fromCharCodes(title.runes.where((c) => c >= 32 && c != 127).take(100)).trim();
  final result = <String, Object?>{
    'type': 3,
    'details': shareTitle && clean.isNotEmpty
      ? clean : (french ? 'Regarde un contenu' : 'Watching media'),
    'state': playing ? (french ? 'Lecture en cours' : 'Playing') : (french ? 'En pause' : 'Paused'),
    'instance': false,
  };
  if (shareProgress && durationMs > 0 && positionMs >= 0 &&
      positionMs <= durationMs && rate.isFinite && rate > 0) {
    String clock(int ms) {
      final seconds = ms ~/ 1000;
      return [seconds ~/ 3600, (seconds ~/ 60) % 60, seconds % 60]
        .map((n) => n.toString().padLeft(2, '0')).join(':');
    }
    result['state'] = (playing ? (french ? 'Lecture' : 'Playing') : (french ? 'Pause' : 'Paused'))+
      ' · '+clock(positionMs)+' / '+clock(durationMs);
    if (playing && positionMs < durationMs) {
      final epoch = now.millisecondsSinceEpoch;
      result['timestamps'] = {
        'start': (epoch - positionMs / rate).round() ~/ 1000,
        'end': (epoch + (durationMs - positionMs) / rate).round() ~/ 1000,
      };
    }
  }
  return result;
}

Uint8List discordFrame(int opcode, Map<String, Object?> payload) {
  final body = utf8.encode(jsonEncode(payload));
  if (body.length > 65536) throw const FormatException('RPC payload too large');
  final head = ByteData(8)..setUint32(0, opcode, Endian.little)
    ..setUint32(4, body.length, Endian.little);
  return Uint8List.fromList([...head.buffer.asUint8List(), ...body]);
}

/// Session-owned IPC client. An unavailable Discord socket is nonfatal.
/// Do not disable sandboxing or bypass local permission checks.
class DiscordPresence {
  Socket? _socket;
  StreamSubscription<Uint8List>? _subscription;
  final _buffer = <int>[];
  Completer<bool>? _ready;
  Completer<bool>? _ack;
  String? _nonce;
  int _sequence = 0;
  bool _closed = false;
  bool _busy = false;
  bool _handshaken = false;
  Future<void>? _disposal;
  bool get connected => !_closed && _socket != null && _handshaken;
  String diagnostic = 'socket_not_found';
  final List<String> extraDirectories;
  DiscordPresence({this.extraDirectories = const []});

  Future<bool> connect() async {
    if (_closed) return false;
    if (_socket != null) return connected;
    if (!Platform.isMacOS && !Platform.isLinux) return false;
    final override = kDebugMode ? _debugSocketDirectory : '';
    final dirs = override.isNotEmpty ? <String>{override} : <String>{
      for (final name in ['XDG_RUNTIME_DIR', 'TMPDIR', 'TMP', 'TEMP'])
        if (Platform.environment[name]?.isNotEmpty == true) Platform.environment[name]!,
      ...extraDirectories,
      Directory.systemTemp.path,
      '/tmp',
    };
    final paths = discordSocketPaths(dirs, macOS: Platform.isMacOS);
    var permissionDenied = false;
    var handshakeFailed = false;
    var connectionRefused = false;
    var timedOut = false;
    var invalidAddress = false;
    final errors = <int>{};
    for (final path in paths) {
      if (_closed) return false;
      final Socket socket;
      try {
        socket = await Socket.connect(
          InternetAddress(path, type: InternetAddressType.unix),
          0, timeout: const Duration(milliseconds: 350));
      } on SocketException catch (error) {
        final code = error.osError?.errorCode;
        if (code != null) errors.add(code);
        if (code == 1 || code == 13) permissionDenied = true;
        if (code == (Platform.isMacOS ? 61 : 111)) connectionRefused = true;
        if (code == (Platform.isMacOS ? 60 : 110)) timedOut = true;
        if (code == 22 || code == (Platform.isMacOS ? 63 : 36)) invalidAddress = true;
        continue;
      } on TimeoutException {
        timedOut = true;
        continue;
      } on ArgumentError {
        invalidAddress = true;
        continue;
      } catch (_) {
        invalidAddress = true;
        continue;
      }
      if (_closed) { socket.destroy(); return false; }
      _socket = socket;
      _ready = Completer<bool>();
      _subscription = socket.listen(_receive,
        onError: (Object _) => _lost(), onDone: _lost, cancelOnError: true);
      try {
        socket.add(discordFrame(0, {'v': 1, 'client_id': discordApplicationId}));
        if (await _ready!.future.timeout(const Duration(seconds: 3))) {
          diagnostic = 'ready';
          return !_closed;
        }
      } catch (_) {}
      handshakeFailed = true;
      await _disconnect();
    }
    if (!diagnostic.startsWith('rpc_error_')) {
      diagnostic = handshakeFailed ? 'handshake_failed' :
        permissionDenied ? 'permission_denied' :
        connectionRefused ? 'connection_refused' :
        timedOut ? 'socket_timeout' :
        invalidAddress || paths.isEmpty ? 'invalid_socket_address' :
        errors.any((code) => code != 2) ? 'socket_error' : 'socket_not_found';
    }
    if (kDebugMode && !_closed) {
      final codes = errors.toList()..sort();
      debugPrint('Lartheca Discord IPC: override='+ (override.isNotEmpty ? 'yes' : 'no')+
        ' candidates='+paths.length.toString()+' errno='+codes.join(',')+
        ' result='+diagnostic);
    }
    return false;
  }

  void _receive(Uint8List chunk) {
    if (_closed) return;
    if (_buffer.length + chunk.length > 131072) { _lost(); return; }
    _buffer.addAll(chunk);
    try {
      while (_buffer.length >= 8) {
        final header = ByteData.sublistView(Uint8List.fromList(_buffer.take(8).toList()));
        final opcode = header.getUint32(0, Endian.little);
        final length = header.getUint32(4, Endian.little);
        if (length > 65536) { _lost(); return; }
        if (_buffer.length < 8 + length) return;
        final raw = _buffer.sublist(8, 8 + length);
        _buffer.removeRange(0, 8 + length);
        if (opcode == 2) { _lost(); return; }
        if (opcode == 3) {
          final h = ByteData(8)..setUint32(0, 4, Endian.little)..setUint32(4, length, Endian.little);
          _socket?.add([...h.buffer.asUint8List(), ...raw]);
          continue;
        }
        if (opcode != 1) continue;
        final data = jsonDecode(utf8.decode(raw));
        if (data is! Map) continue;
        if (data['evt'] == 'ERROR') {
          final detail = data['data'];
          final code = detail is Map ? detail['code'] : null;
          diagnostic = code is int ? 'rpc_error_'+code.toString() : 'rpc_rejected';
          if (_ready?.isCompleted == false) _ready!.complete(false);
        }
        if (data['evt'] == 'READY' && _ready?.isCompleted == false) {
          _handshaken = true;
          _ready!.complete(true);
        }
        if (data['nonce'] == _nonce && _ack?.isCompleted == false) {
          _ack!.complete(data['evt'] != 'ERROR' && data['cmd'] == 'SET_ACTIVITY');
        }
      }
    } catch (_) { _lost(); }
  }

  void _lost() {
    _handshaken = false;
    if (_ready?.isCompleted == false) _ready!.complete(false);
    if (_ack?.isCompleted == false) _ack!.complete(false);
    _socket?.destroy();
    _socket = null;
  }

  Future<void> _disconnect() async {
    _lost();
    await _subscription?.cancel();
    _subscription = null;
    _ready = null;
    _buffer.clear();
  }

  Future<bool> publish(Map<String, Object?>? activity) async {
    if (!connected || _busy) return false;
    _busy = true;
    try {
      _nonce = 'lartheca-'+(++_sequence).toString();
      final ack = _ack = Completer<bool>();
      _socket!.add(discordFrame(1, {
        'cmd': 'SET_ACTIVITY',
        'args': {'pid': pid, 'activity': activity},
        'nonce': _nonce,
      }));
      final ok = await ack.future.timeout(const Duration(seconds: 3));
      if (ok) diagnostic = 'ready';
      else if (!diagnostic.startsWith('rpc_error_')) diagnostic = 'activity_rejected';
      return ok;
    } catch (_) { diagnostic = 'activity_timeout'; return false; }
    finally { _busy = false; _ack = null; }
  }

  Future<void> dispose() => _disposal ??= _disposeOnce();

  Future<void> _disposeOnce() async {
    if (_closed) return;
    // Wait briefly for a prior update before clearing the same activity.
    for (var i = 0; _busy && i < 32; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (connected) await publish(null);
    _closed = true;
    await _disconnect();
  }
}
