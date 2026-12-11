import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../api/native_transport.dart';
import 'discord_presence.dart';

enum DiscordMediaKind { video, music, book, comic, audiobook }

/// A media consumer supplies actual playback/reading state, never a catalogue
/// selection. A null result suppresses publication for private content.
typedef DiscordActivitySource = Map<String, Object?>? Function(
  bool shareTitle, bool shareProgress, bool french);

Map<String, Object?> discordBrowsingActivity(bool french) => {
  'type': 0,
  'details': french ? 'Sur Lartheca' : 'Using Lartheca',
  'state': french ? 'Navigation dans l’application' : 'Browsing the app',
  'instance': false,
};

Map<String, Object?> discordMediaActivity({
  required DiscordMediaKind kind,
  required bool shareTitle,
  required String title,
  required bool shareProgress,
  required bool playing,
  required int positionMs,
  required int durationMs,
  required double rate,
  required bool french,
  required DateTime now,
}) {
  final activity = discordActivity(playing: playing, shareTitle: shareTitle,
    title: title, shareProgress: shareProgress, positionMs: positionMs,
    durationMs: durationMs, rate: rate, french: french, now: now);
  if (kind == DiscordMediaKind.music || kind == DiscordMediaKind.audiobook) {
    activity['type'] = 2;
    if (!shareTitle) activity['details'] = french ? 'Écoute un contenu' : 'Listening to media';
  } else if (kind == DiscordMediaKind.book || kind == DiscordMediaKind.comic) {
    activity['type'] = 0;
    if (!shareTitle) activity['details'] = french ? 'Lit un contenu' : 'Reading media';
    activity['state'] = french ? 'Lecture' : 'Reading';
    activity.remove('timestamps');
  }
  return activity;
}

/// One instance per unlocked profile. Connection and activity outlive a video
/// route, but never outlive profile consent. No secrets or profile IDs are sent.
class DiscordProfilePresence extends ChangeNotifier {
  DiscordProfilePresence(this.transport);
  final NativeTransport transport;
  bool enabled = false;
  bool shareTitle = false;
  bool shareProgress = false;
  bool french = true;
  String diagnostic = 'disabled';
  bool _disposed = false;
  bool _running = false;
  bool _pending = false;
  bool _permissionBlocked = false;
  Timer? _timer;
  DiscordPresence? _rpc;
  Object? _owner;
  DiscordActivitySource? _source;
  Future<void>? _draining;
  bool get supported => Platform.isMacOS || Platform.isLinux;
  bool get connected => _rpc?.connected == true;

  void configure({required bool enabled, required bool shareTitle,
    required bool shareProgress, required bool french}) {
    if (_disposed) return;
    final wasEnabled = this.enabled;
    this.enabled = enabled && supported;
    if (!this.enabled || !wasEnabled) _permissionBlocked = false;
    this.shareTitle = shareTitle;
    this.shareProgress = shareProgress;
    this.french = french;
    _timer?.cancel();
    if (this.enabled) {
      _timer = Timer.periodic(const Duration(seconds: 15), (_) => refresh());
    }
    refresh();
    notifyListeners();
  }

  /// The owner token prevents a stale route from clearing a newer activity.
  void attach(Object owner, DiscordActivitySource source) {
    if (_disposed) return;
    _owner = owner;
    _source = source;
    refresh();
  }

  void detach(Object owner) {
    if (_owner != owner || _disposed) return;
    _owner = null;
    _source = null;
    refresh();
  }

  /// Explicit retry is the only way to retry a known OS permission refusal
  /// while the integration remains enabled.
  void retry() {
    if (_disposed || !enabled) return;
    _permissionBlocked = false;
    refresh();
  }

  void refresh() {
    if (_disposed || (enabled && _permissionBlocked)) return;
    _pending = true;
    if (!_running) {
      _running = true;
      _draining = _drain();
    }
  }

  Future<void> _drain() async {
    try {
      while (_pending && !_disposed && !(enabled && _permissionBlocked)) {
        _pending = false;
        final activity = !enabled ? null :
          _source == null ? discordBrowsingActivity(french) :
          _source!(shareTitle, shareProgress, french);
        if (activity == null) {
          final old = _rpc;
          _rpc = null;
          if (old != null) await old.dispose();
          diagnostic = enabled ? 'private' : 'disabled';
        } else {
          var rpc = _rpc;
          if (rpc == null || !rpc.connected) {
            if (rpc != null) await rpc.dispose();
            var dirs = const <String>[];
            if (Platform.isMacOS) {
              try { dirs = await transport.discordSocketDirectories(); } catch (_) {}
            }
            if (_disposed || !enabled || _pending) continue;
            rpc = DiscordPresence(extraDirectories: dirs);
            _rpc = rpc;
            diagnostic = 'connecting';
            if (!_disposed) notifyListeners();
            final ok = await rpc.connect();
            diagnostic = rpc.diagnostic;
            if (!ok) {
              if (enabled && diagnostic == 'permission_denied') {
                _permissionBlocked = true;
                _pending = false;
              }
              await rpc.dispose();
              if (_rpc == rpc) _rpc = null;
              if (!_disposed) {
                if (kDebugMode) debugPrint('Lartheca Discord: '+diagnostic);
                notifyListeners();
              }
              continue;
            }
          }
          // Recompute after async connection: never publish a stale private title.
          if (_disposed || !enabled || _pending) continue;
          final current = _source == null ? discordBrowsingActivity(french) :
            _source!(shareTitle, shareProgress, french);
          if (current == null) { _pending = true; continue; }
          final ok = await rpc.publish(current);
          diagnostic = rpc.diagnostic;
          if (!ok) {
            await rpc.dispose();
            if (_rpc == rpc) _rpc = null;
          }
        }
        if (!_disposed) {
          if (kDebugMode && diagnostic != 'ready' && diagnostic != 'disabled' && diagnostic != 'private') {
            debugPrint('Lartheca Discord: '+diagnostic);
          }
          notifyListeners();
        }
      }
    } catch (_) {
      diagnostic = 'unavailable';
      final old = _rpc;
      _rpc = null;
      if (old != null) await old.dispose();
      if (!_disposed) notifyListeners();
    } finally {
      _running = false;
      if (_pending && !_disposed && !(enabled && _permissionBlocked)) refresh();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    enabled = false;
    _timer?.cancel();
    _owner = null;
    _source = null;
    final old = _rpc;
    _rpc = null;
    // The IPC client is idempotent and aborts in-flight connection attempts.
    if (old != null) unawaited(old.dispose());
    final drain = _draining;
    if (drain != null) unawaited(drain);
    super.dispose();
  }
}
