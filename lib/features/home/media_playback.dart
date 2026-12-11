import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';
import '../../core/design/media_design.dart';
import 'playback_screen.dart';

const textSubtitleCodecs = {'subrip', 'ass', 'ssa', 'webvtt', 'mov_text', 'text'};
const bitmapSubtitleCodecs = {'hdmv_pgs_subtitle', 'dvd_subtitle'};
bool _allowsBitmapBurn(String selection) => const {'360','480','720','1080',
  'hevc360','hevc480','hevc720','hevc1080'}.contains(selection);

Map<String, Object?> playbackOptions(String selection, {
  int? audioIndex, int? subtitleIndex, int startMs = 0, int? bitrate,
  bool burnSubtitle = false,
}) {
  final base = switch (selection) {
    'auto' => <String, Object?>{
      'mode': 'auto',
      'capabilities': {
        'containers': ['matroska', 'webm', 'mov', 'mp4', 'avi', 'mpegts', 'mpeg', 'ogg'],
        'video_codecs': ['h264', 'hevc', 'av1', 'vp9', 'vp8', 'mpeg2video', 'mpeg4', 'vc1'],
        'audio_codecs': ['aac', 'ac3', 'eac3', 'dts', 'truehd', 'flac', 'opus', 'vorbis', 'mp3', 'mp2', 'pcm_s16le', 'pcm_s24le'],
        'hls': true,
        'hls_fmp4': true,
        'hdr': false,
        'max_height': 4320,
      },
    },
    'direct_play' || 'direct_stream' => <String, Object?>{'mode': selection},
    '360' || '480' || '720' || '1080' => <String, Object?>{
      'mode': 'hls', 'max_height': int.parse(selection), 'video_codec': 'h264',
    },
    'adaptive480' || 'adaptive720' || 'adaptive1080' => <String, Object?>{
      'mode': 'hls', 'max_height': int.parse(selection.substring(8)),
      'video_codec': 'h264', 'adaptive': true,
    },
    'adaptivehevc480' || 'adaptivehevc720' || 'adaptivehevc1080' => <String, Object?>{
      'mode': 'hls', 'max_height': int.parse(selection.substring(12)),
      'video_codec': 'hevc', 'adaptive': true,
    },
    'hevc360' || 'hevc480' || 'hevc720' || 'hevc1080' => <String, Object?>{
      'mode': 'hls', 'max_height': int.parse(selection.substring(4)), 'video_codec': 'hevc',
    },
    _ => throw ArgumentError('Unknown playback selection'),
  };
  if (startMs < 0 || (selection == 'direct_stream' && startMs != 0) ||
      (burnSubtitle && (subtitleIndex == null || startMs != 0 || !_allowsBitmapBurn(selection))) ||
      (bitrate != null && (bitrate < 500000 || bitrate > 12000000 ||
        (base['mode'] != 'auto' && base['mode'] != 'hls'))) ||
      (selection == 'direct_play' && (audioIndex != null || subtitleIndex != null)) ||
      (base['adaptive'] == true && bitrate != null && bitrate < 1500000) ||
      (audioIndex != null && (audioIndex < 0 || audioIndex > 2147483646)) ||
      (subtitleIndex != null && (subtitleIndex < 0 || subtitleIndex > 2147483646))) {
    throw ArgumentError('Incompatible playback options');
  }
  if (bitrate != null) base['max_bitrate_bps'] = bitrate;
  if (audioIndex != null) base['audio_stream_index'] = audioIndex;
  if (subtitleIndex != null) base['subtitle_stream_index'] = subtitleIndex;
  if (burnSubtitle) base['subtitle_mode'] = 'burn';
  if (startMs > 0 && (base['mode'] == 'auto' || base['mode'] == 'hls')) {
    base['start_position_ms'] = startMs;
  }
  return base;
}

String formatPlaybackPosition(int ms) {
  final seconds = ms ~/ 1000;
  return [seconds ~/ 3600, (seconds ~/ 60) % 60, seconds % 60]
      .map((v) => v.toString().padLeft(2, '0')).join(':');
}

int? parsePlaybackPosition(String value) {
  final text = value.trim();
  if (text.isEmpty) return 0;
  if (!RegExp(r'^\d{1,5}:\d{2}:\d{2}$').hasMatch(text)) return null;
  final parts = text.split(':').map(int.parse).toList();
  if (parts[1] >= 60 || parts[2] >= 60) return null;
  return (parts[0] * 3600 + parts[1] * 60 + parts[2]) * 1000;
}

class MediaPlayback extends StatefulWidget {
  const MediaPlayback({
    super.key,
    required this.transport,
    required this.session,
    required this.unlock,
    required this.itemId,
    required this.title,
    required this.language,
    required this.allowed,
    this.nativeSupported,
    this.onBusyChanged,
  });
  final NativeTransport transport;
  final String session;
  final String unlock;
  final String itemId;
  final String title;
  final String language;
  final bool allowed;
  final bool? nativeSupported;
  final ValueChanged<bool>? onBusyChanged;
  @override
  State<MediaPlayback> createState() => _MediaPlaybackState();
}

class _MediaPlaybackState extends State<MediaPlayback> {
  // Original file is the default. Conversion is a deliberate user choice.
  String _selection = 'direct_play';
  bool _busy = false;
  bool _loadingTracks = false;
  bool _tracksLoaded = false;
  bool _loadingProgress = false;
  bool _progressAvailable = false;
  bool _completed = false;
  int _savedPosition = 0;
  int? _duration;
  int? _audio;
  int? _subtitle;
  int? _bitrate;
  List<Map<String, Object?>> _tracks = [];
  final _position = TextEditingController();
  String? _error;
  String? _trackError;
  String? _progressError;
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;
  bool get _enabled => widget.allowed && (widget.nativeSupported ?? Platform.isMacOS);
  String get _mediaPath => '/api/v1/media/'+Uri.encodeComponent(widget.itemId);

  @override
  void initState() {
    super.initState();
    if (_enabled) _loadProgress();
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  Future<void> _loadProgress() async {
    if (_loadingProgress || !_enabled) return;
    setState(() { _loadingProgress = true; _progressError = null; });
    try {
      final result = await widget.transport.request('GET', '$_mediaPath/progress',
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final data = result['body'];
      setState(() {
        _progressAvailable = result['status'] == 200 && data is Map &&
          data['position'] is int && (data['position'] as int) >= 0 && data['completed'] is bool;
        if (_progressAvailable && data is Map) {
          _savedPosition = data['position'] as int;
          _completed = data['completed'] as bool;
        } else {
          _progressError = _t('Saved progress unavailable.', 'Progression enregistrée indisponible.');
        }
      });
    } catch (_) {
      if (mounted) setState(() { _progressAvailable = false;
        _progressError = _t('Saved progress unavailable.', 'Progression enregistrée indisponible.'); });
    } finally {
      if (mounted) setState(() => _loadingProgress = false);
    }
  }

  Future<void> _loadTracks({bool forPlayback = false}) async {
    if (_loadingTracks || !_enabled || (_busy && !forPlayback)) return;
    setState(() { _loadingTracks = true; _trackError = null; });
    try {
      final result = await widget.transport.request('GET', '$_mediaPath/probe',
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final data = result['body'];
      if (result['status'] != 200 || data is! Map || data['streams'] is! List) {
        setState(() => _trackError = _t('Track information unavailable.', 'Informations des pistes indisponibles.'));
        return;
      }
      final seen = <int>{};
      final tracks = <Map<String, Object?>>[];
      for (final stream in (data['streams'] as List).whereType<Map<Object?, Object?>>()) {
        final index = stream['index'];
        if (index is int && index >= 0 && index < 2147483647 && seen.add(index)) {
          tracks.add(Map<String, Object?>.from(stream));
        }
      }
      setState(() {
        _tracksLoaded = true;
        _tracks = tracks;
        _duration = data['duration_ms'] is int && (data['duration_ms'] as int) > 0
          ? data['duration_ms'] as int : null;
      });
    } catch (_) {
      if (mounted) setState(() => _trackError = _t('Unable to inspect tracks.', 'Impossible d’analyser les pistes.'));
    } finally {
      if (mounted) setState(() => _loadingTracks = false);
    }
  }

  Iterable<Map<String, Object?>> get _audioTracks =>
    _tracks.where((s) => s['kind'] == 'STREAM_KIND_AUDIO');
  bool get _sourceIsSdr => _tracks.any((s) =>
    s['kind'] == 'STREAM_KIND_VIDEO' && s['hdr'] == false);
  Iterable<Map<String, Object?>> get _subtitleTracks =>
    _tracks.where((s) => s['kind'] == 'STREAM_KIND_SUBTITLE' &&
      (textSubtitleCodecs.contains(s['codec']) ||
        (_allowsBitmapBurn(_selection) && _sourceIsSdr && bitmapSubtitleCodecs.contains(s['codec']))));
  bool get _burnSubtitle => _subtitle != null && _tracks.any((s) =>
    s['index'] == _subtitle && s['kind'] == 'STREAM_KIND_SUBTITLE' && bitmapSubtitleCodecs.contains(s['codec']));

  String _trackLabel(Map<String, Object?> s) => [
    '#'+s['index'].toString(),
    if (s['language'] is String && (s['language'] as String).isNotEmpty) s['language'],
    if (s['title'] is String && (s['title'] as String).isNotEmpty) s['title'],
    if (s['codec'] is String) (s['codec'] as String).toUpperCase(),
    if (s['channels'] is int && (s['channels'] as int) > 0) s['channels'].toString()+' ch',
  ].join(' · ');

  Future<void> _play({int? resumeMs}) async {
    if (!_enabled || _busy || _loadingTracks || _loadingProgress) return;
    final start = resumeMs ?? parsePlaybackPosition(_position.text);
    if (start == null || (_duration != null && start > 0 && start >= _duration!)) {
      setState(() => _error = _t('Enter a valid position within the video (HH:MM:SS).',
        'Saisissez une position valide dans la vidéo (HH:MM:SS).'));
      return;
    }
    if (_burnSubtitle && (!_sourceIsSdr || start > 0)) {
      setState(() => _error = _t('Burned bitmap subtitles require SDR playback from the beginning. Use Direct Play for local bitmap subtitles and resume.',
        'L’incrustation des sous-titres image nécessite une source SDR et un départ à zéro. Utilisez Direct Play pour les sous-titres image et la reprise locale.'));
      return;
    }
    if (_selection == 'direct_stream' && start > 0) {
      setState(() => _error = _t('Use automatic or transcoded HLS to start Direct Stream at an offset.',
        'Choisissez le mode automatique ou HLS transcodé pour démarrer à une position choisie.'));
      return;
    }
    setState(() { _busy = true; _error = null; });
    widget.onBusyChanged?.call(true);
    try {
      if (!_tracksLoaded) await _loadTracks(forPlayback: true);
      if (!mounted) return;
      if (_duration != null && start > 0 && start >= _duration!) {
        setState(() => _error = _t('Start position is outside this video.', 'La position de départ dépasse la durée de la vidéo.'));
        return;
      }
      if (_selection.startsWith('adaptive') && _tracksLoaded &&
          !_tracks.any((s) => s['kind'] == 'STREAM_KIND_VIDEO' && s['height'] is int && (s['height'] as int) >= 480)) {
        setState(() => _error = _t('Adaptive HLS requires a source of at least 480p.', 'Le HLS adaptatif nécessite une source d’au moins 480p.'));
        return;
      }
      String? sourceVideoDescription;
      for (final track in _tracks.where((s) => s['kind'] == 'STREAM_KIND_VIDEO').take(1)) {
        final width = track['width'];
        final height = track['height'];
        if (width is int && height is int && width > 0 && height > 0) {
          final codec = track['codec'];
          sourceVideoDescription = [
            '$width × $height',
            if (codec is String && RegExp(r'^[a-zA-Z0-9_]{1,40}$').hasMatch(codec)) codec.toUpperCase(),
          ].join(' · ');
          debugPrint('Lartheca playback: source video '+sourceVideoDescription);
        }
      }
      final options = playbackOptions(_selection, audioIndex: _audio, subtitleIndex: _subtitle, startMs: start, bitrate: _bitrate, burnSubtitle: _burnSubtitle);
      final result = await presentMediaPlayback(
        context: context, transport: widget.transport,
        itemId: widget.itemId, options: options,
        session: widget.session, unlock: widget.unlock,
        title: widget.title, language: widget.language,
        startMs: start, sourceDurationMs: _duration,
        sourceVideoDescription: sourceVideoDescription,
      );
      if (!mounted) return;
      if (result['status'] != 200) {
        setState(() => _error = switch (result['status']) {
          401 || 403 => _t('Playback authorization required. Unlock your profile again.',
            'Autorisation de lecture requise. Déverrouillez à nouveau votre profil.'),
          404 => _t('Media or playback service unavailable.', 'Média ou service de lecture indisponible.'),
          400 => _t('Playback options not supported by this server.', 'Options de lecture non prises en charge par ce serveur.'),
          422 when result['body'] is Map && (result['body'] as Map)['diagnostic'] == 'requested quality unavailable' =>
            _t('The requested quality is unavailable. No quality change was applied.',
              'La qualité demandée est indisponible. Aucun changement de qualité n’a été appliqué.'),
          422 => _t('Playback is incompatible. Try a different mode or check transcoding.',
            'Lecture incompatible. Essayez un autre mode ou vérifiez le transcodage.'),
          429 => _t('Too many playback requests. Wait before trying again.',
            'Trop de demandes de lecture. Réessayez dans quelques instants.'),
          502 => _t('The media stream could not be read. Check the playback diagnostic in the terminal.',
            'Impossible de lire le flux vidéo. Consultez le diagnostic de lecture dans le terminal.'),
          503 => _t('Media engine unavailable.', 'Moteur multimédia indisponible.'),
          _ => _t('Unable to open the native player.', 'Impossible d’ouvrir le lecteur natif.'),
        });
      }
      final body = result['body'];
      if (mounted && result['status'] == 200 && body is Map && body['progress_saved'] == false) {
        setState(() => _error = _t('Playback progress could not be saved.', 'La progression n’a pas pu être enregistrée.'));
      }
      await _loadProgress();
    } catch (_) {
      if (mounted) setState(() => _error = _t('Unable to open the native player.', 'Impossible d’ouvrir le lecteur natif.'));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusyChanged?.call(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: MediaDesign.space5),
      FilledButton.icon(
        onPressed: !_enabled || _busy || _loadingTracks || _loadingProgress ? null : () => _play(),
        icon: const Icon(Icons.play_arrow),
        label: Text(_busy ? _t('Opening player…', 'Ouverture du lecteur…') : _t('Watch', 'Regarder')),
      ),
      if (_enabled) ...[
        if (_progressAvailable && !_completed && _savedPosition > 0)
          OutlinedButton.icon(
            onPressed: _busy || _loadingTracks || _loadingProgress ? null : () => _play(resumeMs: _savedPosition),
            icon: const Icon(Icons.play_circle_outline),
            label: Text(_t('Resume at', 'Reprendre à')+' '+formatPlaybackPosition(_savedPosition))),
        if (_progressAvailable && _completed)
          Text(_t('Previously completed', 'Déjà terminé')),
        if (_progressError != null)
          Text(_progressError!, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: MediaDesign.space3),
        DropdownButtonFormField<String>(
          initialValue: _selection,
          decoration: InputDecoration(labelText: _t('Playback mode', 'Mode de lecture')),
          isExpanded: true,
          items: [
            DropdownMenuItem(value: 'direct_play', child: Text(_t('Original quality · Direct Play', 'Qualité originale · Direct Play'))),
            DropdownMenuItem(value: 'auto', child: Text(_t('Automatic · conversion allowed', 'Automatique · conversion autorisée'))),
            const DropdownMenuItem(value: 'direct_stream', child: Text('Direct Stream')),
            for (final height in ['360', '480', '720', '1080'])
              DropdownMenuItem(value: height, child: Text('HLS · H.264 · '+height+'p')),
            for (final height in ['360', '480', '720', '1080'])
              DropdownMenuItem(value: 'hevc'+height, child: Text('HLS · HEVC · '+height+'p')),
            for (final height in ['480', '720', '1080'])
              DropdownMenuItem(value: 'adaptive'+height, child: Text(_t('Adaptive', 'Adaptatif')+' · H.264 · 360–'+height+'p')),
            for (final height in ['480', '720', '1080'])
              DropdownMenuItem(value: 'adaptivehevc'+height, child: Text(_t('Adaptive', 'Adaptatif')+' · HEVC · 360–'+height+'p')),

          ],
          onChanged: _busy ? null : (value) {
            if (value != null) setState(() {
              _selection = value;
              if (value == 'direct_play') { _audio = null; _subtitle = null; }
              if (!_allowsBitmapBurn(value) && _burnSubtitle) _subtitle = null;
              if (value == 'direct_play' || value == 'direct_stream' ||
                  (value.startsWith('adaptive') && (_bitrate ?? 1500000) < 1500000)) _bitrate = null;
            });
          },
        ),
        if (_selection == 'direct_play') Text(_t('Original video, audio and embedded subtitles. No server transcoding. Choose another mode only if needed.',
          'Vidéo, audio et sous-titres intégrés d’origine. Aucun transcodage serveur. Choisissez un autre mode uniquement si nécessaire.'), style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: MediaDesign.space3),
        if (_selection != 'direct_play' && _selection != 'direct_stream') ...[
          DropdownButtonFormField<int>(
            key: ValueKey('bitrate-$_selection-$_bitrate'),
            initialValue: _bitrate ?? 0, isExpanded: true,
            decoration: InputDecoration(labelText: _t('Maximum bitrate', 'Débit maximal')),
            items: [
              DropdownMenuItem(value: 0, child: Text(_t('Server default', 'Par défaut serveur'))),
              for (final rate in [500000, 800000, 1500000, 3000000, 6000000, 8000000, 12000000]
                  .where((rate) => !_selection.startsWith('adaptive') || rate >= 1500000))
                DropdownMenuItem(value: rate, child: Text('${rate / 1000000} Mbit/s')),
            ],
            onChanged: _busy ? null : (v) => setState(() => _bitrate = v == 0 ? null : v),
          ),
          const SizedBox(height: MediaDesign.space3),
        ],
        TextField(controller: _position, enabled: !_busy,
          keyboardType: TextInputType.datetime,
          decoration: InputDecoration(labelText: _t('Start position (HH:MM:SS)', 'Position de départ (HH:MM:SS)'),
            hintText: '00:00:00')),
        if (!_tracksLoaded)
          TextButton.icon(onPressed: _busy || _loadingTracks ? null : _loadTracks,
            icon: const Icon(Icons.tune), label: Text(_t('Load audio and subtitles', 'Charger les pistes audio et sous-titres'))),
        if (_loadingTracks) const LinearProgressIndicator(),
        if (_trackError != null) Text(_trackError!),
        if (_tracksLoaded && _selection == 'direct_play')
          Text(_t('Choose embedded audio and subtitles in the player without conversion.',
            'Choisissez les pistes audio et sous-titres intégrés dans le lecteur, sans conversion.')),
        if (_tracksLoaded && _selection != 'direct_play') ...[
          const SizedBox(height: MediaDesign.space3),
          DropdownButtonFormField<int>(
            key: ValueKey('audio-$_audio'),
            initialValue: _audio ?? -1, isExpanded: true,
            decoration: InputDecoration(labelText: _t('Audio track', 'Piste audio')),
            items: [
              DropdownMenuItem(value: -1, child: Text(_t('Default', 'Par défaut'))),
              for (final track in _audioTracks)
                DropdownMenuItem(value: track['index'] as int, child: Text(_trackLabel(track), overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _busy ? null : (v) => setState(() => _audio = v == -1 ? null : v),
          ),
          const SizedBox(height: MediaDesign.space3),
          DropdownButtonFormField<int>(
            key: ValueKey('subtitle-$_subtitle'),
            initialValue: _subtitle ?? -1, isExpanded: true,
            decoration: InputDecoration(labelText: _t('Server subtitles', 'Sous-titres serveur')),
            items: [
              DropdownMenuItem(value: -1, child: Text(_t('Off', 'Désactivés'))),
              for (final track in _subtitleTracks)
                DropdownMenuItem(value: track['index'] as int, child: Text(_trackLabel(track)+
                  (bitmapSubtitleCodecs.contains(track['codec']) ? _t(' · burned', ' · incrustés') : ''), overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _busy ? null : (v) => setState(() => _subtitle = v == -1 ? null : v),
          ),
          if (_selection == 'auto') Text(_t('Selecting a server track can require conversion. For original audio and subtitles, choose tracks in the player.',
            'Sélectionner une piste ici peut nécessiter une conversion. Pour les pistes originales, choisissez-les dans le lecteur.'), style: Theme.of(context).textTheme.bodySmall),
          if (_burnSubtitle) Text(_t('Bitmap subtitles are permanently rendered into the transcoded video. SDR, start from zero; no adaptive mode.',
            'Les sous-titres image sont incrustés dans la vidéo transcodée. SDR, départ à zéro, sans mode adaptatif.'), style: Theme.of(context).textTheme.bodySmall),
          if (_subtitle != null && !_burnSubtitle) Text(_t('Extracted server text subtitles do not preserve image tracks or styling.',
            'Les sous-titres textuels extraits par le serveur ne préservent pas les pistes image ni leur style.'), style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
      if (_busy || _loadingProgress) ...[
        const SizedBox(height: MediaDesign.space3),
        const LinearProgressIndicator(),
      ],
      if (_error != null) Padding(
        padding: const EdgeInsets.only(top: MediaDesign.space3),
        child: Semantics(liveRegion: true, child: Text(_error!)),
      ),
    ],
  );
}
