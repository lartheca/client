import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/api/native_transport.dart';

/// Accept only the private, per-playback endpoint issued by the native core.
/// No server token or arbitrary URL can be supplied to the media player.
Uri? playbackLoopbackUri(Object? raw, {bool subtitle = false}) {
  final uri = raw is String ? Uri.tryParse(raw) : null;
  if (uri == null || uri.scheme != 'http' || uri.host != '127.0.0.1' ||
      !uri.hasPort || uri.port < 1 || uri.port > 65535 ||
      uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
      uri.pathSegments.length != 2 ||
      !RegExp(r'^[a-f0-9]{32}$').hasMatch(uri.pathSegments.first)) return null;
  final asset = uri.pathSegments.last;
  if (subtitle ? asset != 'subtitles.vtt' : !const {'file', 'index.m3u8'}.contains(asset)) {
    return null;
  }
  return uri;
}

class PlaybackOutcome {
  const PlaybackOutcome({this.failed = false, this.started = false,
    this.mediaAttempted = false, this.progressSaved});
  final bool failed;
  final bool started;
  final bool mediaAttempted;
  final bool? progressSaved;
}

/// Open a grant, present the integrated video screen, and always stop the
/// grant afterwards. Automatic fallback is limited to startup incompatibility,
/// never authentication or mid-play errors.
Future<Map<String, Object?>> presentMediaPlayback({
  required BuildContext context,
  required NativeTransport transport,
  required String itemId,
  required Map<String, Object?> options,
  required String session,
  required String unlock,
  required String title,
  required String language,
  required int startMs,
  int? sourceDurationMs,
}) async {
  final automatic = options['mode'] == 'auto';
  var requested = Map<String, Object?>.of(options);
  // A saved position does not itself require conversion: try the original
  // stream and seek locally first when no server track selection is requested.
  if (automatic && requested['audio_stream_index'] == null &&
      requested['subtitle_stream_index'] == null) {
    requested.remove('start_position_ms');
  }
  var attempts = 0;
  var lastMode = '';
  while (context.mounted && attempts++ < 4) {
    Map<String, Object?> response;
    try {
      response = await transport.startPlayback(
        itemId: itemId, options: jsonEncode(requested),
        session: session, unlock: unlock,
      );
    } catch (_) {
      try { await transport.stopPlayback(); } catch (_) {}
      return {'error': 'Native playback failed'};
    }
    if (response['status'] != 201) {
      // An ambiguous native result may still have allocated a grant.
      try { await transport.stopPlayback(); } catch (_) {}
      return response;
    }
    final body = response['body'];
    final mode = body is Map ? body['mode'] : null;
    final url = body is Map ? playbackLoopbackUri(body['url']) : null;
    final subtitle = body is Map ? playbackLoopbackUri(body['subtitle_url'], subtitle: true) : null;
    try {
      if (!context.mounted) return {'status': 200};
      if (mode is! String || !const {'direct_play', 'direct_stream', 'hls'}.contains(mode) ||
          url == null || (mode == 'direct_play') != (url.pathSegments.last == 'file') ||
          (requested['subtitle_stream_index'] != null && requested['subtitle_mode'] != 'burn' && subtitle == null) ||
          (requested['subtitle_mode'] == 'burn' && (mode != 'hls' || subtitle != null)) ||
          (subtitle != null && (subtitle.port != url.port ||
            subtitle.pathSegments.first != url.pathSegments.first))) {
        return {'error': 'Invalid native playback grant'};
      }
      lastMode = mode;
      // If automatic mode selected conversion rather than the original,
      // use the actual server offset to avoid waiting for all prior segments.
      if (automatic && startMs > 0 && mode != 'direct_play' &&
          requested['start_position_ms'] == null) {
        requested = Map<String, Object?>.of(options)..['start_position_ms'] = startMs;
        continue;
      }
      final offset = requested['start_position_ms'] as int? ?? 0;
      final outcome = await Navigator.of(context, rootNavigator: true).push<PlaybackOutcome>(
        MaterialPageRoute(builder: (_) => PlaybackScreen(
          url: url, subtitle: subtitle, mode: mode,
          adaptive: requested['adaptive'] == true, burnedSubtitles: requested['subtitle_mode'] == 'burn',
          title: title, language: language,
          transport: transport, itemId: itemId, session: session, unlock: unlock,
          sourceOffsetMs: offset, clientStartMs: offset > 0 ? 0 : startMs,
          sourceDurationMs: sourceDurationMs,
        )),
      );
      if (outcome == null || !outcome.failed) {
        return {'status': 200, 'body': {'mode': mode,
          if (outcome?.progressSaved != null) 'progress_saved': outcome!.progressSaved}};
      }
      if (!outcome.mediaAttempted) {
        return {'error': 'Player initialization failed', 'body': {'mode': mode}};
      }
      if (!automatic || outcome.started || mode == 'hls') {
        return {'status': 422, 'body': {'mode': mode}};
      }
      // Ask the server's capability policy to skip direct play, then use
      // explicit H.264 HLS if remux itself cannot start.
      if (mode == 'direct_play') {
        final caps = Map<String, Object?>.from(options['capabilities'] as Map);
        caps['containers'] = <String>[];
        requested = Map<String, Object?>.of(options)..['capabilities'] = caps;
      } else {
        requested = <String, Object?>{
          'mode': 'hls', 'video_codec': 'h264', 'max_height': 720,
          if (options['max_bitrate_bps'] != null) 'max_bitrate_bps': options['max_bitrate_bps'],
          if (options['audio_stream_index'] != null) 'audio_stream_index': options['audio_stream_index'],
          if (options['subtitle_stream_index'] != null) 'subtitle_stream_index': options['subtitle_stream_index'],
          if (startMs > 0) 'start_position_ms': startMs,
        };
      }
    } finally {
      try { await transport.stopPlayback(); } catch (_) {}
    }
  }
  return {'status': 422, 'body': {'mode': lastMode}};
}

class PlaybackScreen extends StatefulWidget {
  const PlaybackScreen({
    super.key, required this.url, required this.subtitle, required this.mode,
    required this.adaptive, required this.burnedSubtitles, required this.title, required this.language,
    required this.transport, required this.itemId, required this.session,
    required this.unlock, required this.sourceOffsetMs, required this.clientStartMs,
    required this.sourceDurationMs,
  });
  final Uri url;
  final Uri? subtitle;
  final String mode;
  final bool adaptive;
  final bool burnedSubtitles;
  final String title;
  final String language;
  final NativeTransport transport;
  final String itemId;
  final String session;
  final String unlock;
  final int sourceOffsetMs;
  final int clientStartMs;
  final int? sourceDurationMs;

  @override
  State<PlaybackScreen> createState() => _PlaybackScreenState();
}

class _PlaybackScreenState extends State<PlaybackScreen> {
  Player? _player;
  VideoController? _controller;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _startupTimer;
  Timer? _progressTimer;
  bool _closing = false;
  bool _opened = false;
  bool _mediaAttempted = false;
  bool _started = false;
  bool _observedProgress = false;
  bool _initialSeekReached = false;
  bool _completed = false;
  bool _failed = false;
  bool? _progressSaved;
  int _position = 0;
  int? _lastSaved;
  bool? _lastCompleted;
  Future<bool>? _saveInFlight;
  String? _notice;

  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;
  String get _mode => switch (widget.mode) {
    'direct_play' => 'Direct Play',
    'direct_stream' => 'Direct Stream',
    _ => widget.adaptive ? 'HLS · '+_t('Adaptive', 'Adaptatif') : 'HLS',
  };

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      _startupTimer = Timer(const Duration(seconds: 45), () {
        if (!_started && !_closing && mounted) _fail();
      });
      MediaKit.ensureInitialized();
      final player = Player(configuration: const PlayerConfiguration(
        title: 'Lartheca', libass: true,
        protocolWhitelist: ['http', 'tcp', 'crypto', 'data'],
        bufferSize: 32 * 1024 * 1024,
      ));
      _player = player;
      final controller = VideoController(player,
        configuration: const VideoControllerConfiguration(hwdec: 'auto-safe'));
      _controller = controller;
      final native = player.platform;
      if (native is NativePlayer) {
        // Do not load scripts, external sidecars or unsafe playlists.
        await native.setProperty('ytdl', 'no');
        await native.setProperty('load-scripts', 'no');
        await native.setProperty('autoload-files', 'no');
        await native.setProperty('sub-auto', 'no');
        await native.setProperty('audio-file-auto', 'no');
        await native.setProperty('load-unsafe-playlists', 'no');
        await native.setProperty('network-timeout', '20');
        await native.setProperty('cache-on-disk', 'no');
        await native.setProperty('save-position-on-quit', 'no');
        if (widget.mode == 'direct_play') {
          await native.setProperty('access-references', 'no');
        }
        await native.setProperty('msg-level', 'all=no');
      }
      if (!mounted || _closing) return;
      _subscriptions.add(player.stream.error.listen((_) {
        if (!_closing && mounted) _fail();
      }));
      _subscriptions.add(player.stream.position.listen((position) {
        if (_closing || !_opened) return;
        final local = position.inMilliseconds;
        if (local < 0) return;
        final absolute = widget.sourceOffsetMs + local;
        _position = widget.sourceDurationMs == null
          ? absolute : absolute.clamp(0, widget.sourceDurationMs!).toInt();
        if (!_initialSeekReached && (widget.clientStartMs == 0 ||
            (local - widget.clientStartMs).abs() < 2000)) {
          _initialSeekReached = true;
        }
        if (_initialSeekReached && (local - widget.clientStartMs).abs() >= 500) {
          _observedProgress = true;
        }
        if (_completed && widget.sourceDurationMs != null &&
            _position + 3000 < widget.sourceDurationMs!) _completed = false;
      }));
      _subscriptions.add(player.stream.completed.listen((completed) {
        if (!completed || !_opened || _closing || !_started || !_observedProgress) return;
        final duration = widget.sourceDurationMs;
        _completed = duration != null && _position >= duration - 3000;
        unawaited(_save(force: true));
      }));
      _progressTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        if (_started && !_closing) unawaited(_save());
      });
      setState(() {});
      _mediaAttempted = true;
      await player.open(Media(widget.url.toString(),
        start: widget.clientStartMs > 0 ? Duration(milliseconds: widget.clientStartMs) : null),
        play: false);
      if (!mounted || _closing || _failed) return;
      _opened = true;
      if (widget.subtitle != null) {
        await player.setSubtitleTrack(SubtitleTrack.uri(widget.subtitle.toString()));
      } else {
        await player.setSubtitleTrack(SubtitleTrack.no());
      }
      if (!mounted || _closing || _failed) return;
      await player.play();
      // The first rendered frame is a stronger signal than a successful
      // open() call. Never mark a failed startup as watched.
      unawaited(controller.waitUntilFirstFrameRendered.then((_) {
        if (mounted && !_closing && !_failed) {
          _startupTimer?.cancel();
          setState(() => _started = true);
        }
      }).catchError((Object _) {}));
    } catch (_) {
      if (mounted && !_closing) _fail();
    }
  }

  void _fail() {
    if (_failed || _closing) return;
    _failed = true;
    _startupTimer?.cancel();
    if (!_started) {
      // Allow the caller to choose the next permitted server mode.
      unawaited(_close());
    } else {
      setState(() => _notice = _t('Playback interrupted. Close and resume.',
        'Lecture interrompue. Fermez puis reprenez la lecture.'));
    }
  }

  Future<bool> _writeProgress(int position, bool completed) async {
    try {
      final result = await widget.transport.request('PUT',
        '/api/v1/media/'+Uri.encodeComponent(widget.itemId)+'/progress',
        body: jsonEncode({'position': position, 'completed': completed}),
        session: widget.session, unlock: widget.unlock);
      return result['status'] == 204;
    } catch (_) { return false; }
  }

  Future<void> _save({bool force = false}) async {
    if (!_started || !_opened || !_observedProgress) return;
    final pending = _saveInFlight;
    if (pending != null) {
      if (!force) return;
      await pending;
    }
    final position = _position;
    final completed = _completed;
    if (!force && position == _lastSaved && completed == _lastCompleted) return;
    final task = _writeProgress(position, completed);
    _saveInFlight = task;
    final saved = await task;
    if (identical(_saveInFlight, task)) _saveInFlight = null;
    _progressSaved = saved;
    if (saved) {
      _lastSaved = position;
      _lastCompleted = completed;
    }
    if (mounted && !_closing && !_failed) {
      setState(() => _notice = saved ? null :
        _t('Progress could not be saved.', 'La progression n’a pas pu être enregistrée.'));
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    setState(() => _closing = true);
    _startupTimer?.cancel();
    _progressTimer?.cancel();
    final player = _player;
    if (player != null) {
      try { await player.pause().timeout(const Duration(seconds: 5)); } catch (_) {}
    }
    if (_started && _opened && _observedProgress) await _save(force: true);
    await _release();
    if (mounted) Navigator.of(context).pop(PlaybackOutcome(
      failed: _failed, started: _started, mediaAttempted: _mediaAttempted,
      progressSaved: _progressSaved));
  }

  Future<void> _release() async {
    for (final subscription in _subscriptions) { await subscription.cancel(); }
    _subscriptions.clear();
    final player = _player;
    _player = null;
    if (player != null) {
      try { await player.dispose().timeout(const Duration(seconds: 10)); } catch (_) {}
    }
  }

  @override
  void dispose() {
    _closing = true;
    _startupTimer?.cancel();
    _progressTimer?.cancel();
    unawaited(_release());
    super.dispose();
  }

  String _trackTitle(String? title, String? language, String id) {
    final parts = [if (language != null && language.isNotEmpty) language,
      if (title != null && title.isNotEmpty) title];
    return parts.isEmpty ? '#'+id : parts.join(' · ');
  }

  Widget _trackMenus(Player player) => StreamBuilder<Tracks>(
    stream: player.stream.tracks, initialData: player.state.tracks,
    builder: (context, snapshot) {
      final tracks = snapshot.data ?? player.state.tracks;
      return Row(mainAxisSize: MainAxisSize.min, children: [
        PopupMenuButton<AudioTrack>(
          tooltip: _t('Audio', 'Audio'), icon: const Icon(Icons.audiotrack),
          onSelected: (track) { unawaited(player.setAudioTrack(track)); },
          itemBuilder: (_) => [
            PopupMenuItem(value: AudioTrack.auto(), child: Text(_t('Automatic', 'Automatique'))),
            for (final track in tracks.audio.where((t) => t.id != 'auto' && t.id != 'no'))
              PopupMenuItem(value: track, child: Text(_trackTitle(track.title, track.language, track.id))),
          ],
        ),
        if (!widget.burnedSubtitles) PopupMenuButton<SubtitleTrack>(
          tooltip: _t('Subtitles', 'Sous-titres'), icon: const Icon(Icons.subtitles_outlined),
          onSelected: (track) { unawaited(player.setSubtitleTrack(track)); },
          itemBuilder: (_) => [
            PopupMenuItem(value: SubtitleTrack.no(), child: Text(_t('Off', 'Désactivés'))),
            if (widget.subtitle != null)
              PopupMenuItem(value: SubtitleTrack.uri(widget.subtitle.toString()),
                child: Text(_t('Selected server track', 'Piste serveur sélectionnée'))),
            for (final track in tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no'))
              PopupMenuItem(value: track, child: Text(_trackTitle(track.title, track.language, track.id))),
          ],
        ),
      ]);
    },
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) { if (!didPop) unawaited(_close()); },
    child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(icon: const Icon(Icons.arrow_back),
          onPressed: _closing ? null : _close, tooltip: _t('Close', 'Fermer')),
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (_player != null && !_closing) _trackMenus(_player!),
          if (widget.burnedSubtitles)
            Center(child: Text(_t('Burned subtitles', 'Sous-titres incrustés'))),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Center(child: Text(_mode))),
        ],
      ),
      body: Column(children: [
        Expanded(child: _controller == null
          ? const Center(child: CircularProgressIndicator())
          : Video(controller: _controller!, controls: AdaptiveVideoControls)),
        if (_notice != null)
          Padding(padding: const EdgeInsets.all(12), child: Text(_notice!,
            style: const TextStyle(color: Colors.white))),
        if (_closing) const LinearProgressIndicator(),
      ]),
    ),
  );
}
