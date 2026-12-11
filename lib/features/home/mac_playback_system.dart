import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

/// App-owned bridge to Apple's Now Playing and media keys. It publishes only
/// generic local playback state, never the media URL, account or server token.
class MacPlaybackSystem {
  MacPlaybackSystem(this.player, {required this.sourceOffsetMs,
    required this.sourceDurationMs});
  final Player player;
  final int sourceOffsetMs;
  final int? sourceDurationMs;
  static const _channel = MethodChannel('lartheca/playback-system');
  static MacPlaybackSystem? _active;
  static int _sequence = 0;
  final String _owner = (++_sequence).toString();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Timer? _timer;
  bool _closed = false;
  bool _publishing = false;
  bool _pending = false;
  bool _commandBusy = false;

  static Future<void> toggleFullscreen() async {
    if (!Platform.isMacOS) return;
    if (await _channel.invokeMethod<bool>('toggleFullscreen') != true) {
      throw StateError('Native fullscreen unavailable');
    }
  }

  Future<void> start() async {
    if (!Platform.isMacOS || _closed || _active != null) return;
    _active = this;
    _channel.setMethodCallHandler(_handle);
    try {
      final ready = await _channel.invokeMethod<bool>('begin', {'owner': _owner});
      if (_closed || _active != this) {
        await _channel.invokeMethod<void>('clear', {'owner': _owner});
        return;
      }
      if (ready != true) { await dispose(); return; }
      for (final stream in <Stream<dynamic>>[
        player.stream.playing, player.stream.rate, player.stream.buffering,
        player.stream.completed, player.stream.duration,
      ]) {
        _subscriptions.add(stream.listen((_) => refresh()));
      }
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
      refresh();
    } catch (_) { await dispose(); }
  }

  void refresh() {
    if (_closed || _active != this) return;
    _pending = true;
    if (!_publishing) unawaited(_publish());
  }

  Future<void> _publish() async {
    _publishing = true;
    try {
      while (_pending && !_closed && _active == this) {
        _pending = false;
        final state = player.state;
        final localDuration = state.duration.inMilliseconds;
        final duration = sourceDurationMs ?? (localDuration > 0 ? sourceOffsetMs + localDuration : 0);
        final absolute = sourceOffsetMs + state.position.inMilliseconds;
        await _channel.invokeMethod<void>('update', {
          'owner': _owner,
          'positionMs': duration > 0 ? absolute.clamp(0, duration).toInt() : absolute.clamp(0, 1 << 52).toInt(),
          'durationMs': duration > 0 ? duration : 0,
          'seekable': localDuration > 0,
          'absoluteSeekable': localDuration > 0 && sourceOffsetMs == 0,
          'playing': state.playing && !state.buffering && !state.completed,
          'rate': state.rate.isFinite && state.rate > 0 ? state.rate : 1.0,
        });
      }
    } catch (_) {
      // System controls are optional and must never interrupt playback.
    } finally { _publishing = false; }
  }

  Future<dynamic> _handle(MethodCall call) async {
    if (_closed || _active != this || _commandBusy || call.method != 'command') return false;
    final args = call.arguments;
    if (args is! Map || args['owner'] != _owner) return false;
    _commandBusy = true;
    try {
      final state = player.state;
      switch (args['action']) {
        case 'play':
          if (state.completed) await player.seek(Duration.zero);
          if (!_closed) await player.play();
        case 'pause':
          await player.pause();
        case 'toggle':
          if (state.completed) {
            await player.seek(Duration.zero);
            if (!_closed) await player.play();
          } else {
            await player.playOrPause();
          }
        case 'seek':
          if (sourceOffsetMs != 0) return false;
          final ms = args['positionMs'];
          if (ms is! num || !ms.isFinite || state.duration <= Duration.zero) return false;
          final relative = (ms.round() - sourceOffsetMs).clamp(0, state.duration.inMilliseconds).toInt();
          await player.seek(Duration(milliseconds: relative));
        case 'back':
        case 'forward':
          if (state.duration <= Duration.zero) return false;
          final delta = args['action'] == 'back' ? -10000 : 10000;
          final target = (state.position.inMilliseconds + delta).clamp(0, state.duration.inMilliseconds).toInt();
          await player.seek(Duration(milliseconds: target));
        default:
          return false;
      }
      refresh();
      return true;
    } catch (_) { return false; }
    finally { _commandBusy = false; }
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    for (final subscription in _subscriptions) { unawaited(subscription.cancel()); }
    _subscriptions.clear();
    if (_active == this) {
      _active = null;
      _channel.setMethodCallHandler(null);
      try { await _channel.invokeMethod<void>('clear', {'owner': _owner}); } catch (_) {}
    }
  }
}
