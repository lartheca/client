import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/api/native_transport.dart';
import 'playback_controls.dart';
import 'mac_playback_system.dart';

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

/// Keep native textures alive until the route (including its exit animation)
/// has actually been removed. The route owner is the only disposer of Player.
class PlaybackResources {
  Player? player;
  Future<void>? _release;

  Future<void> dispose() => _release ??= _disposeOnce();

  Future<void> _disposeOnce() async {
    final active = player;
    player = null;
    if (active != null) {
      try { await active.dispose().timeout(const Duration(seconds: 10)); }
      catch (_) { debugPrint('Lartheca playback: native disposal did not complete'); }
    }
  }
}

/// Test the actual private HTTP stream before allocating a video texture.
/// Read only a small range (or a bounded playlist), never the complete movie.
Future<String?> checkPlaybackStream(Uri url, {required bool direct}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..autoUncompress = false
    ..findProxy = (_) => 'DIRECT';
  const timeout = Duration(seconds: 20);
  try {
    final request = await client.getUrl(url).timeout(timeout);
    request.followRedirects = false;
    if (direct) request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-4095');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != (direct ? 206 : 200)) {
      return 'HTTP '+response.statusCode.toString();
    }
    final maxBytes = direct ? 4096 : 1024 * 1024;
    if (response.contentLength > maxBytes) return 'response exceeds limit';
    if (direct && !(response.headers.value(HttpHeaders.contentRangeHeader)
        ?.startsWith('bytes 0-') ?? false)) return 'invalid byte range';
    final data = <int>[];
    await for (final chunk in response.timeout(timeout)) {
      if (data.length + chunk.length > maxBytes) return 'response exceeds limit';
      data.addAll(chunk);
    }
    if (data.isEmpty || (response.contentLength >= 0 &&
        data.length != response.contentLength)) return 'incomplete response';
    if (!direct && !utf8.decode(data, allowMalformed: true).startsWith('#EXTM3U')) {
      return 'invalid HLS playlist';
    }
    return null;
  } on TimeoutException {
    return 'timeout';
  } catch (_) {
    return 'connection or response error';
  } finally {
    client.close(force: true);
  }
}

// Never print native error text verbatim: it can contain the private URL.
String playbackErrorCategory(String message) {
  final lower = message.toLowerCase();
  final status = RegExp(r'\b(?:http(?: error)?[: ]+)([45]\d\d)\b').firstMatch(lower);
  if (status != null) return 'HTTP '+status.group(1)!;
  if (lower.contains('permission denied') || lower.contains('operation not permitted')) return 'permission denied';
  if (lower.contains('connection refused')) return 'connection refused';
  if (lower.contains('timed out') || lower.contains('timeout')) return 'timeout';
  if (lower.contains('protocol') && lower.contains('whitelist')) return 'protocol not allowed';
  if (lower.contains('unable to load playlist') || lower.contains('refusing to load') ||
      lower.contains('playlist is empty')) return 'internal playlist rejected';
  if (lower.contains('nothing to play')) return 'no playable tracks';
  if (lower.contains('video output') || lower.contains('videotoolbox')) return 'video output error';
  if (lower.contains('decoder') || lower.contains('codec')) return 'decoder error';
  if (lower.contains('format') || lower.contains('demux')) return 'media format error';
  if (lower.contains('failed to open') || lower.contains('loading failed')) return 'media open failed';
  return 'native player error';
}

/// Redact paths, URLs and opaque credentials before emitting debug logs.
/// The player never receives the upstream token; redact its loopback nonce too.
String redactPlaybackLog(String message) {
  final clean = message
    .replaceAll(RegExp(r'(?:https?|file|tcp)://[^\s\x22\x27<>]+', caseSensitive: false), '[url]')
    .replaceAll(RegExp(r'/(?:Users|private|var|tmp|Volumes|home|mnt)/[^\r\n\x22\x27]+'), '[path]')
    .replaceAll(RegExp(r'\b[0-9a-fA-F]{32,}\b'), '[id]')
    .replaceAll(RegExp(r'(?:bearer|token=)[^\r\n,;]*', caseSensitive: false), '[credential]')
    .replaceAll(RegExp(r'[\r\n\x00-\x1f]'), ' ');
  return clean.length <= 240 ? clean : clean.substring(0, 240);
}

class PlaybackOutcome {
  const PlaybackOutcome({this.failed = false, this.started = false,
    this.mediaAttempted = false, this.progressSaved, this.diagnostic});
  final bool failed;
  final bool started;
  final bool mediaAttempted;
  final bool? progressSaved;
  final String? diagnostic;
}

/// Open a grant, present the integrated video screen, and always stop the
/// grant afterwards. Automatic fallback is limited to startup incompatibility,
/// never authentication or mid-play errors.
/// An explicit request must never silently receive a different quality mode.
bool acceptsPlaybackMode(Object? requested, Object? actual) =>
    const {'direct_play', 'direct_stream', 'hls'}.contains(actual) &&
    (requested == 'auto' || requested == actual);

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
  String? sourceVideoDescription,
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
      final status = response['status'];
      debugPrint('Lartheca playback: grant rejected: '+(status is int ? 'HTTP '+status.toString() : 'native transport error'));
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
      if (!acceptsPlaybackMode(requested['mode'], mode)) {
        return {'status': 422, 'body': {'diagnostic': 'requested quality unavailable'}};
      }
      lastMode = mode;
      // If automatic mode selected conversion rather than the original,
      // use the actual server offset to avoid waiting for all prior segments.
      if (automatic && startMs > 0 && mode != 'direct_play' &&
          requested['start_position_ms'] == null) {
        requested = Map<String, Object?>.of(options)..['start_position_ms'] = startMs;
        continue;
      }
      final streamError = await checkPlaybackStream(url, direct: mode == 'direct_play');
      if (!context.mounted) return {'status': 200};
      if (streamError != null) {
        debugPrint('Lartheca playback: $mode stream check failed: $streamError');
        return {'status': 502, 'body': {'mode': mode, 'diagnostic': streamError}};
      }
      debugPrint('Lartheca playback: $mode stream check OK');
      final offset = requested['start_position_ms'] as int? ?? 0;
      final resources = PlaybackResources();
      final route = MaterialPageRoute<PlaybackOutcome>(builder: (_) => PlaybackScreen(
          resources: resources,
          url: url, subtitle: subtitle, mode: mode,
          adaptive: requested['adaptive'] == true, burnedSubtitles: requested['subtitle_mode'] == 'burn',
          title: title, language: language,
          transport: transport, itemId: itemId, session: session, unlock: unlock,
          sourceOffsetMs: offset, clientStartMs: offset > 0 ? 0 : startMs,
          sourceDurationMs: sourceDurationMs,
          sourceVideoDescription: sourceVideoDescription,
        ));
      PlaybackOutcome? outcome;
      try {
        outcome = await Navigator.of(context, rootNavigator: true).push(route);
        await route.completed;
      } finally {
        await resources.dispose();
      }
      if (outcome == null || !outcome.failed) {
        return {'status': 200, 'body': {'mode': mode,
          if (outcome?.progressSaved != null) 'progress_saved': outcome!.progressSaved}};
      }
      if (!outcome.mediaAttempted) {
        return {'error': 'Player initialization failed', 'body': {'mode': mode,
          'diagnostic': outcome.diagnostic ?? 'initialization failed'}};
      }
      // Only a positively identified decoder/format issue warrants changing
      // server modes. A transport or unknown error must not trigger a retry storm.
      if (!automatic || outcome.started || mode == 'hls' ||
          !const {'decoder error', 'media format error'}.contains(outcome.diagnostic)) {
        return {'status': 422, 'body': {'mode': mode,
          'diagnostic': outcome.diagnostic ?? 'native player error'}};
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
    super.key, required this.resources, required this.url, required this.subtitle, required this.mode,
    required this.adaptive, required this.burnedSubtitles, required this.title, required this.language,
    required this.transport, required this.itemId, required this.session,
    required this.unlock, required this.sourceOffsetMs, required this.clientStartMs,
    required this.sourceDurationMs,
    this.sourceVideoDescription,
  });
  final PlaybackResources resources;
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
  final String? sourceVideoDescription;

  @override
  State<PlaybackScreen> createState() => _PlaybackScreenState();
}

class _PlaybackScreenState extends State<PlaybackScreen> {
  Player? _player;
  VideoController? _controller;
  MacPlaybackSystem? _systemPlayback;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _startupTimer;
  Timer? _progressTimer;
  Timer? _performanceTimer;
  bool _samplingPerformance = false;
  Timer? _startupErrorTimer;
  int _nativeLogCount = 0;
  bool _buffering = false;
  bool _floating = false;
  bool _windowChanging = false;
  String _hardwareDecoder = '';
  String _videoSize = '';
  final Map<String, double> _performance = {};
  String? _lastNativeError;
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
  String? _diagnostic;
  String _stage = 'initialization';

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
        if (!_started && !_closing && mounted) _fail('startup timeout');
      });
      MediaKit.ensureInitialized();
      final player = Player(configuration: const PlayerConfiguration(
        title: 'Lartheca', libass: true, logLevel: MPVLogLevel.warn,
        protocolWhitelist: ['http', 'tcp', 'crypto', 'data'],
        bufferSize: 128 * 1024 * 1024,
      ));
      _player = player;
      widget.resources.player = player;
      final controller = VideoController(player,
        configuration: const VideoControllerConfiguration(hwdec: 'auto-safe',
          scale: 1.0, enableHardwareAcceleration: true));
      _controller = controller;
      _subscriptions.add(player.stream.log.listen((entry) {
        if (_closing || !mounted || !const {'warn', 'error', 'fatal'}.contains(entry.level)) return;
        if (kDebugMode && _nativeLogCount++ < 16) {
          debugPrint('Lartheca mpv ['+redactPlaybackLog(entry.prefix)+'] '+redactPlaybackLog(entry.text));
        }
      }));
      final native = player.platform;
      if (native is NativePlayer) {
        // Do not load scripts, external sidecars or unsafe playlists.
        final properties = <String, String>{
          'ytdl': 'no', 'load-scripts': 'no', 'autoload-files': 'no',
          'sub-auto': 'no', 'audio-file-auto': 'no',
          'load-unsafe-playlists': 'no', 'network-timeout': '20',
          'cache-on-disk': 'no', 'save-position-on-quit': 'no',
          'cache': 'yes', 'cache-secs': '30',
          'demuxer-max-bytes': '128MiB', 'demuxer-max-back-bytes': '32MiB',
          'cache-pause': 'yes', 'cache-pause-initial': 'yes', 'cache-pause-wait': '3',
          // media_kit loads its own trusted temporary playlist first.
          'access-references': 'yes',
        };
        for (final entry in properties.entries) {
          if (!mounted || _closing) return;
          _stage = 'configuration: '+entry.key;
          await native.setProperty(entry.key, entry.value);
        }
        if (widget.mode == 'direct_play') {
          // on_load runs before opening the actual media, after the trusted
          // temporary playlist has been parsed. Keep nested media references
          // disabled for the original file, without blocking loadlist itself.
          native.onLoadHooks.add(() async {
            await native.setProperty('access-references', 'no', waitForInitialization: false);
          });
        }
      }
      if (!mounted || _closing) return;
      _subscriptions.add(player.stream.error.listen((message) {
        if (_closing || !mounted) return;
        final diagnostic = playbackErrorCategory(message);
        _lastNativeError = diagnostic;
        if (kDebugMode && _nativeLogCount++ < 16) {
          debugPrint('Lartheca mpv error: '+redactPlaybackLog(message));
        }
        // media_kit also emits recoverable decoder/network log messages here.
        // Give the engine a chance to produce a frame instead of closing at
        // the first warning (including VideoToolbox software fallback).
        if (!_started) {
          _startupErrorTimer ??= Timer(const Duration(seconds: 5), () {
            if (!_closing && mounted && !_started) _fail(_lastNativeError ?? 'native player error');
          });
        } else {
          setState(() => _notice = _t('Playback warning. Close and resume if playback stops.',
            'Avertissement de lecture. Fermez puis reprenez si la lecture s’arrête.'));
        }
      }));
      _subscriptions.add(player.stream.buffering.listen((value) {
        if (!mounted || _closing || _buffering == value) return;
        setState(() => _buffering = value);
        if (kDebugMode) debugPrint('Lartheca playback: buffering '+value.toString());
      }));
      _subscriptions.add(player.stream.videoParams.listen((params) {
        final w = params.w;
        final h = params.h;
        if (!mounted || _closing || w == null || h == null || w <= 0 || h <= 0) return;
        final size = w.toString()+' × '+h.toString();
        if (size == _videoSize) return;
        setState(() => _videoSize = size);
        debugPrint('Lartheca playback: decoded video '+size);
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
      _stage = 'opening media';
      _mediaAttempted = true;
      await player.open(Media(widget.url.toString(),
        start: widget.clientStartMs > 0 ? Duration(milliseconds: widget.clientStartMs) : null),
        play: false);
      if (!mounted || _closing || _failed) return;
      _opened = true;
      _stage = 'subtitle selection';
      if (widget.subtitle != null) {
        await player.setSubtitleTrack(SubtitleTrack.uri(widget.subtitle.toString()));
      } else {
        await player.setSubtitleTrack(SubtitleTrack.no());
      }
      if (!mounted || _closing || _failed) return;
      _stage = 'starting playback';
      await player.play();
      // The first rendered frame is a stronger signal than a successful
      // open() call. Never mark a failed startup as watched.
      unawaited(controller.waitUntilFirstFrameRendered.then((_) {
        if (mounted && !_closing && !_failed) {
          _startupTimer?.cancel();
          _startupErrorTimer?.cancel();
          setState(() { _started = true; _notice = null; });
          if (Platform.isMacOS) {
            final system = _systemPlayback = MacPlaybackSystem(player,
              sourceOffsetMs: widget.sourceOffsetMs, sourceDurationMs: widget.sourceDurationMs);
            unawaited(system.start());
          }
          if (player.platform is NativePlayer) {
            unawaited(_samplePerformance(player));
            _performanceTimer ??= Timer.periodic(const Duration(seconds: 10), (_) {
              unawaited(_samplePerformance(player));
            });
          }
        }
      }).catchError((Object _) {}));
    } catch (_) {
      if (mounted && !_closing) _fail(_stage+' failed');
    }
  }

  Future<void> _samplePerformance(Player player) async {
    final native = player.platform;
    if (_closing || !mounted || _samplingPerformance || native is! NativePlayer) return;
    _samplingPerformance = true;
    try {
      final values = <String>[];
      for (final name in ['hwdec-current', 'decoder-frame-drop-count',
        'frame-drop-count', 'demuxer-cache-duration', 'container-fps']) {
        if (_closing || !mounted) return;
        try {
          final raw = await native.getProperty(name).timeout(const Duration(seconds: 2));
          if (name == 'hwdec-current') {
            if (RegExp(r'^[a-zA-Z0-9_-]{1,40}$').hasMatch(raw)) {
              if (mounted && !_closing && _hardwareDecoder != raw) {
                setState(() => _hardwareDecoder = raw);
              }
              values.add(name+'='+raw);
            }
          } else {
            final value = double.tryParse(raw);
            if (value != null && value.isFinite && value >= 0) {
              _performance[name] = value;
              values.add(name+'='+value.toStringAsFixed(2));
            }
          }
        } catch (_) {}
      }
      if (kDebugMode && !_closing && mounted && values.isNotEmpty) {
        debugPrint('Lartheca performance: '+values.join(' · '));
      }
    } finally { _samplingPerformance = false; }
  }

  void _fail(String diagnostic) {
    if (_failed || _closing) return;
    _failed = true;
    _diagnostic = diagnostic;
    _startupErrorTimer?.cancel();
    debugPrint('Lartheca playback: '+widget.mode+': '+diagnostic);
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

  Future<void> _toggleFloating() async {
    if (_closing || _windowChanging || !Platform.isMacOS) return;
    _windowChanging = true;
    try {
      final next = !_floating;
      final applied = await widget.transport.setFloatingPlayback(next);
      if (!mounted || _closing) {
        if (next && applied) await widget.transport.setFloatingPlayback(false);
        return;
      }
      if (applied) {
        setState(() => _floating = next);
      } else {
        setState(() => _notice = _t('Exit fullscreen before using the floating window.',
          'Quittez le plein écran avant d’utiliser la fenêtre flottante.'));
      }
    } catch (_) {
      if (mounted && !_closing) setState(() => _notice =
        _t('Floating window unavailable.', 'Fenêtre flottante indisponible.'));
    } finally { _windowChanging = false; }
  }

  Future<void> _restoreWindow() async {
    if (!_floating && !_windowChanging) return;
    try { await widget.transport.setFloatingPlayback(false); } catch (_) {}
    _floating = false;
  }

  Future<void> _close() async {
    if (_closing) return;
    setState(() => _closing = true);
    _startupTimer?.cancel();
    _startupErrorTimer?.cancel();
    _progressTimer?.cancel();
    _performanceTimer?.cancel();
    await _systemPlayback?.dispose();
    final player = _player;
    if (player != null && _opened) {
      try { await player.pause().timeout(const Duration(seconds: 5)); } catch (_) {}
    }
    if (_started && _opened && _observedProgress) await _save(force: true);
    await _restoreWindow();
    // The route owner waits for route.completed before disposing native
    // resources, so Video never sees a disposed controller during animation.
    if (mounted) Navigator.of(context).pop(PlaybackOutcome(
      failed: _failed, started: _started, mediaAttempted: _mediaAttempted,
      progressSaved: _progressSaved, diagnostic: _diagnostic));
  }

  @override
  void dispose() {
    _closing = true;
    _startupTimer?.cancel();
    _startupErrorTimer?.cancel();
    _progressTimer?.cancel();
    _performanceTimer?.cancel();
    for (final subscription in _subscriptions) { unawaited(subscription.cancel()); }
    _subscriptions.clear();
    final system = _systemPlayback;
    if (system != null) unawaited(system.dispose());
    if (_floating || _windowChanging) unawaited(_restoreWindow());
    _player = null;
    _controller = null;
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

  Widget _playbackTools(Player player, {bool compact = false}) => PopupMenuButton<String>(
    icon: const Icon(Icons.more_vert),
    tooltip: _t('Playback options', 'Options de lecture'),
    onSelected: (value) {
      if (value == 'audio-track' || value == 'subtitle-track') {
        showDialog<void>(context: context, builder: (context) => SimpleDialog(
          title: Text(value == 'audio-track' ? _t('Audio track', 'Piste audio') : _t('Subtitles', 'Sous-titres')),
          children: value == 'audio-track' ? [
            SimpleDialogOption(onPressed: () { Navigator.pop(context); unawaited(player.setAudioTrack(AudioTrack.auto())); },
              child: Text(_t('Automatic', 'Automatique'))),
            for (final track in player.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no'))
              SimpleDialogOption(onPressed: () { Navigator.pop(context); unawaited(player.setAudioTrack(track)); },
                child: Text(_trackTitle(track.title, track.language, track.id))),
          ] : [
            SimpleDialogOption(onPressed: () { Navigator.pop(context); unawaited(player.setSubtitleTrack(SubtitleTrack.no())); },
              child: Text(_t('Off', 'Désactivés'))),
            if (widget.subtitle != null)
              SimpleDialogOption(onPressed: () { Navigator.pop(context); unawaited(player.setSubtitleTrack(SubtitleTrack.uri(widget.subtitle.toString()))); },
                child: Text(_t('Selected server track', 'Piste serveur sélectionnée'))),
            for (final track in player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no'))
              SimpleDialogOption(onPressed: () { Navigator.pop(context); unawaited(player.setSubtitleTrack(track)); },
                child: Text(_trackTitle(track.title, track.language, track.id))),
          ],
        ));
      } else if (value == 'audio') {
        showDialog<void>(context: context, builder: (context) => SimpleDialog(
          title: Text(_t('Audio output', 'Sortie audio')),
          children: [
            for (final device in player.state.audioDevices)
              SimpleDialogOption(onPressed: () async {
                Navigator.pop(context);
                try { await player.setAudioDevice(device); }
                catch (_) {
                  if (mounted && !_closing) setState(() => _notice =
                    _t('Audio output unavailable.', 'Sortie audio indisponible.'));
                }
              }, child: Text(device.description.isEmpty ? device.name : device.description)),
          ],
        ));
      } else if (value == 'hw-auto' || value == 'hw-off') {
        final native = player.platform;
        if (native is NativePlayer) {
          unawaited(() async {
            try {
              await native.setProperty('hwdec', value == 'hw-auto' ? 'auto-safe' : 'no');
              if (mounted && !_closing) await _samplePerformance(player);
            } catch (_) {
              if (mounted && !_closing) setState(() => _notice =
                _t('Decoder setting unavailable.', 'Réglage du décodeur indisponible.'));
            }
          }());
        }
      } else if (value == 'info') {
        showDialog<void>(context: context, builder: (context) => AlertDialog(
          title: Text(_t('Playback information', 'Informations de lecture')),
          content: Text([
            _mode,
            if (widget.sourceVideoDescription != null)
              _t('Original source: ', 'Source originale : ')+widget.sourceVideoDescription!,
            if (_videoSize.isNotEmpty)
              _t('Decoded resolution: ', 'Résolution décodée : ')+_videoSize,
            if (_performance['frame-drop-count'] != null)
              _t('Dropped video output frames: ', 'Images perdues à la sortie vidéo : ')+
                _performance['frame-drop-count']!.toInt().toString(),
            if (_performance['decoder-frame-drop-count'] != null)
              _t('Dropped decoder frames: ', 'Images perdues au décodage : ')+
                _performance['decoder-frame-drop-count']!.toInt().toString(),
            if (_performance['demuxer-cache-duration'] != null)
              _t('Buffered media: ', 'Tampon vidéo : ')+
                _performance['demuxer-cache-duration']!.toStringAsFixed(1)+' s',
            _t('Hardware decoder: ', 'Décodeur matériel : ')+
              (_hardwareDecoder.isEmpty ? _t('Not measured', 'Non mesuré') :
                _hardwareDecoder == 'no' ? _t('Software', 'Logiciel') : _hardwareDecoder),
            _t('Speed: ', 'Vitesse : ')+player.state.rate.toString()+'×',
          ].join('\n')),
          actions: [TextButton(onPressed: () => Navigator.pop(context),
            child: Text(_t('Close', 'Fermer')))],
        ));
      }
    },
    itemBuilder: (_) => [
      if (compact) PopupMenuItem(value: 'audio-track', child: Text(_t('Audio track', 'Piste audio'))),
      if (compact && !widget.burnedSubtitles)
        PopupMenuItem(value: 'subtitle-track', child: Text(_t('Subtitles', 'Sous-titres'))),
      PopupMenuItem(value: 'audio', child: Text(_t('Audio output', 'Sortie audio'))),
      PopupMenuItem(value: 'info', child: Text(_t('Playback information', 'Informations de lecture'))),
      if (player.platform is NativePlayer) ...[
        PopupMenuItem(value: 'hw-auto', child: Text(_t('Hardware decoding: automatic', 'Décodage matériel : automatique'))),
        PopupMenuItem(value: 'hw-off', child: Text(_t('Hardware decoding: off', 'Décodage matériel : désactivé'))),
      ],
      PopupMenuItem<String>(enabled: false, child: Text(_t('AirPlay video — unavailable', 'AirPlay vidéo — indisponible'))),
      PopupMenuItem<String>(enabled: false, child: Text(_t('SharePlay — unavailable', 'SharePlay — indisponible'))),
    ],
  );

  Widget _playerHeader() => LayoutBuilder(builder: (context, limits) {
    final compact = _floating || limits.maxWidth < 600;
    return IconTheme(
      data: const IconThemeData(color: Colors.white),
      child: Container(
        decoration: const BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Color(0xE6000000), Colors.transparent])),
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 20),
        child: Row(children: [
          IconButton(icon: const Icon(Icons.arrow_back), color: Colors.white,
            onPressed: _closing ? null : _close, tooltip: _t('Close', 'Fermer')),
          Expanded(child: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600,
                  fontSize: compact ? 14 : 18)),
              Text([
                _mode,
                if (_videoSize.isNotEmpty) _videoSize,
                if (widget.burnedSubtitles) _t('Burned subtitles', 'Sous-titres incrustés'),
              ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ])),
          if (_player != null && !_closing && !compact) _trackMenus(_player!),
          if (Platform.isMacOS && !_closing)
            IconButton(color: Colors.white,
              icon: Icon(_floating ? Icons.open_in_full : Icons.picture_in_picture_alt),
              tooltip: _floating ? _t('Restore window', 'Agrandir la fenêtre') : _t('Floating window', 'Fenêtre flottante'),
              onPressed: _windowChanging ? null : _toggleFloating),
          if (!_closing && _player != null) _playbackTools(_player!, compact: compact),
        ]),
      ),
    );
  });

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) { if (!didPop) unawaited(_close()); },
    child: Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        if (!_closing && _controller != null)
          Video(controller: _controller!, pauseUponEnteringBackgroundMode: false,
            controls: (state) => PlaybackControls(player: _player!, language: widget.language,
              floating: _floating, sourceOffsetMs: widget.sourceOffsetMs,
              header: _playerHeader(),
              onFullscreen: Platform.isMacOS ? MacPlaybackSystem.toggleFullscreen : state.toggleFullscreen)),
        if (_closing || _controller == null)
          Align(alignment: Alignment.topCenter, child: _playerHeader()),
        if (_closing || !_started || _buffering)
          IgnorePointer(child: Center(child: DecoratedBox(
            decoration: BoxDecoration(color: Colors.black.withOpacity(0.7),
              borderRadius: BorderRadius.circular(14)),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 12),
                Flexible(child: Text(_closing ? _t('Closing…', 'Fermeture…') :
                  _started ? _t('Buffering…', 'Mise en mémoire tampon…') :
                    _t('Starting playback…', 'Démarrage de la lecture…'),
                  style: const TextStyle(color: Colors.white))),
              ])),
          ))),
        if (_notice != null && !_closing)
          Positioned(left: 12, right: 12, top: 72,
            child: IgnorePointer(child: Center(child: DecoratedBox(
              decoration: BoxDecoration(color: Colors.black.withOpacity(0.85),
                borderRadius: BorderRadius.circular(10)),
              child: Padding(padding: const EdgeInsets.all(12),
                child: Text(_notice!, style: const TextStyle(color: Colors.white))),
            )))),
      ]),
    ),
  );
}
