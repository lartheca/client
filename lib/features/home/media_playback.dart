import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';
import '../../core/design/media_design.dart';

/// Conservative AVPlayer capability set: SDR H.264 and AAC in MP4/MOV or HLS.
/// Never claim hardware-dependent HEVC/HDR support without checking it.
Map<String, Object?> playbackOptions(String selection) => switch (selection) {
  'auto' => {
    'mode': 'auto',
    'capabilities': {
      'containers': ['mov', 'mp4'],
      'video_codecs': ['h264'],
      'audio_codecs': ['aac'],
      'hls': true,
      'hdr': false,
      'max_height': 1080,
    },
  },
  'direct_play' || 'direct_stream' => {'mode': selection},
  '360' || '480' || '720' || '1080' => {
    'mode': 'hls', 'max_height': int.parse(selection), 'video_codec': 'h264',
  },
  _ => throw ArgumentError('Unknown playback selection'),
};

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
  String _selection = 'auto';
  bool _busy = false;
  String? _error;

  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;
  bool get _enabled => widget.allowed && (widget.nativeSupported ?? Platform.isMacOS);

  Future<void> _play() async {
    if (!_enabled || _busy) return;
    setState(() { _busy = true; _error = null; });
    widget.onBusyChanged?.call(true);
    try {
      final result = await widget.transport.playMedia(
        itemId: widget.itemId, options: jsonEncode(playbackOptions(_selection)),
        session: widget.session, unlock: widget.unlock,
        title: widget.title, language: widget.language,
      );
      if (!mounted) return;
      if (result['status'] != 200) {
        setState(() => _error = switch (result['status']) {
          401 || 403 => _t('Playback authorization required. Unlock your profile again.',
            'Autorisation de lecture requise. Déverrouillez à nouveau votre profil.'),
          404 => _t('Media or playback service unavailable.', 'Média ou service de lecture indisponible.'),
          400 => _t('Playback options not supported by this server.', 'Options de lecture non prises en charge par ce serveur.'),
          422 => _t('Playback is incompatible. Try a different mode or check transcoding.',
            'Lecture incompatible. Essayez un autre mode ou vérifiez le transcodage.'),
          503 => _t('Media engine unavailable.', 'Moteur multimédia indisponible.'),
          _ => _t('Unable to open the native player.', 'Impossible d’ouvrir le lecteur natif.'),
        });
      }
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
        onPressed: !_enabled || _busy ? null : _play,
        icon: const Icon(Icons.play_arrow),
        label: Text(_busy ? _t('Opening player…', 'Ouverture du lecteur…') : _t('Watch', 'Regarder')),
      ),
      if (_enabled) ...[
        const SizedBox(height: MediaDesign.space3),
        DropdownButtonFormField<String>(
          initialValue: _selection,
          decoration: InputDecoration(labelText: _t('Playback mode', 'Mode de lecture')),
          isExpanded: true,
          items: [
            DropdownMenuItem(value: 'auto', child: Text(_t('Automatic', 'Automatique'))),
            const DropdownMenuItem(value: 'direct_play', child: Text('Direct Play')),
            const DropdownMenuItem(value: 'direct_stream', child: Text('Direct Stream')),
            for (final height in ['360', '480', '720', '1080'])
              DropdownMenuItem(value: height, child: Text('HLS · ${height}p')),
          ],
          onChanged: _busy ? null : (value) {
            if (value != null) setState(() => _selection = value);
          },
        ),
      ],
      if (_busy) ...[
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
