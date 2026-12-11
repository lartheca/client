import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';
import '../../core/design/media_design.dart';

/// On-demand technical inspection of a local, authorized video.
/// Never creates a playback session until a native player is available.
class MediaProbe extends StatefulWidget {
  const MediaProbe({
    super.key,
    required this.transport,
    required this.session,
    required this.unlock,
    required this.itemId,
    required this.language,
    this.autoLoad = false,
    this.compact = false,
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String itemId;
  final String language;
  final bool autoLoad, compact;

  @override
  State<MediaProbe> createState() => _MediaProbeState();
}

class _MediaProbeState extends State<MediaProbe> {
  bool _loading = false;
  bool _expanded = false;
  int _generation = 0;
  Map<String, Object?>? _probe;
  String? _error;

  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;

  @override
  void initState() {
    super.initState();
    if (widget.autoLoad) _load();
  }

  @override
  void didUpdateWidget(covariant MediaProbe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemId != widget.itemId || oldWidget.unlock != widget.unlock ||
        oldWidget.session != widget.session || oldWidget.transport != widget.transport) {
      _generation++;
      _loading = false;
      _probe = null;
      _error = null;
      _expanded = false;
      if (widget.autoLoad) _load();
    }
  }

  Future<void> _load() async {
    if (_loading) return;
    final generation = ++_generation;
    setState(() { _loading = true; _error = null; _probe = null; });
    try {
      final result = await widget.transport.request(
        'GET', '/api/v1/media/${Uri.encodeComponent(widget.itemId)}/probe',
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted || generation != _generation) return;
      final body = result['body'];
      setState(() {
        if (result['status'] == 200 && body is Map && body['streams'] is List) {
          _probe = Map<String, Object?>.from(body);
        } else {
          _error = switch (result['status']) {
            401 || 403 => _t('Playback authorization required.', 'Autorisation de lecture requise.'),
            404 || 405 || 501 => _t('Media or probe endpoint unavailable.', 'Média ou service d’analyse indisponible.'),
            503 => _t('Media engine unavailable.', 'Moteur multimédia indisponible.'),
            _ => _t('Unable to inspect this file.', 'Impossible d’analyser ce fichier.'),
          };
        }
      });
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _error = _t('Unable to reach the server.', 'Impossible de joindre le serveur.'));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  String _duration(int ms) {
    final total = ms ~/ 1000;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    return '${hours}h ${minutes.toString().padLeft(2, '0')}min ${seconds.toString().padLeft(2, '0')}s';
  }

  String _kind(Object? kind) => switch (kind) {
    'STREAM_KIND_VIDEO' => _t('Video', 'Vidéo'),
    'STREAM_KIND_AUDIO' => 'Audio',
    'STREAM_KIND_SUBTITLE' => _t('Subtitles', 'Sous-titres'),
    _ => _t('Track', 'Piste'),
  };

  String _language(Object? raw) {
    final code = raw?.toString().toLowerCase().trim() ?? '';
    return switch (code) {
      'fr' || 'fre' || 'fra' => _t('French', 'Français'),
      'en' || 'eng' => _t('English', 'Anglais'),
      'de' || 'deu' || 'ger' => _t('German', 'Allemand'),
      'es' || 'spa' => _t('Spanish', 'Espagnol'),
      'it' || 'ita' => _t('Italian', 'Italien'),
      'pt' || 'por' => _t('Portuguese', 'Portugais'),
      'ja' || 'jpn' => _t('Japanese', 'Japonais'),
      'nl' || 'nld' || 'dut' => _t('Dutch', 'Néerlandais'),
      '' || 'und' => _t('Unknown language', 'Langue inconnue'),
      _ => code,
    };
  }

  List<String> _badges(Map<String, Object?> probe, List<Map<Object?, Object?>> streams) {
    final badges = <String>{};
    final languages = <String>{};
    for (final stream in streams) {
      final kind = stream['kind'];
      if (kind == 'STREAM_KIND_VIDEO') {
        final width = stream['width'];
        final height = stream['height'];
        if (width is int && height is int && width > 0 && height > 0) {
          if (width >= 3800 || height >= 2100) {
            badges.add(width >= 7600 || height >= 4200 ? '8K' : '4K UHD');
          } else if (width >= 1900 || height >= 1080) {
            badges.add('Full HD');
          } else if (width >= 1250 || height >= 720) {
            badges.add('HD');
          }
          badges.add('$width × $height');
        }
        if (stream['hdr'] == true) badges.add('HDR');
        final codec = stream['codec'];
        if (codec is String && codec.isNotEmpty) badges.add(codec.toUpperCase());
      } else if (kind == 'STREAM_KIND_AUDIO') {
        final lang = _language(stream['language']);
        if (lang != _t('Unknown language', 'Langue inconnue')) languages.add(lang);
      }
    }
    if (languages.length > 1) badges.add('MULTI');
    badges.addAll(languages);
    final container = probe['container'];
    if (container is String && container.isNotEmpty) {
      badges.add(container == 'matroska' ? 'MKV' : container.toUpperCase());
    }
    final size = probe['size_bytes'];
    final duration = probe['duration_ms'];
    if (size is int && size > 0) {
      badges.add('${(size / 1000000000).toStringAsFixed(1)} ${_t("GB", "Go")}');
      if (duration is int && duration > 0) {
        badges.add('${(size * 8 / duration / 1000).toStringAsFixed(1)} ${_t("Mbps avg.", "Mbit/s moy.")}');
      }
    }
    return badges.toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final probe = _probe;
    final streams = (probe?['streams'] as List?)?.whereType<Map<Object?, Object?>>().toList() ?? [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: MediaDesign.space5),
        Text(_t('Technical information', 'Informations techniques'),
          style: theme.textTheme.titleMedium),
        if (probe == null && !_loading)
          Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
            onPressed: _load, icon: const Icon(Icons.info_outline),
            label: Text(_error == null ? _t('Inspect file', 'Analyser le fichier')
              : _t('Retry', 'Réessayer')),
          )),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null) Text(_error!, style: theme.textTheme.bodySmall),
        if (probe != null && widget.compact) ...[
          const SizedBox(height: MediaDesign.space3),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final badge in _badges(probe, streams))
              DecoratedBox(decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Text(badge, style: theme.textTheme.labelLarge))),
          ]),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(
            onPressed: () => setState(() => _expanded = !_expanded),
            icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            label: Text(_expanded ? _t('Hide tracks', 'Masquer les pistes') : _t('Show tracks', 'Afficher les pistes')))),
        ],
        if (probe != null && (!widget.compact || _expanded)) ...[
          const SizedBox(height: MediaDesign.space3),
          Wrap(spacing: MediaDesign.space4, runSpacing: MediaDesign.space2, children: [
            if (probe['container'] is String) Text(probe['container'] as String),
            if (probe['duration_ms'] is int && (probe['duration_ms'] as int) > 0)
              Text(_duration(probe['duration_ms'] as int)),
            if (probe['size_bytes'] is int && (probe['size_bytes'] as int) > 0)
              Text('${((probe['size_bytes'] as int) / (1024 * 1024 * 1024)).toStringAsFixed(2)} Gio'),
          ]),
          const SizedBox(height: MediaDesign.space3),
          for (final stream in streams)
            Padding(
              padding: const EdgeInsets.only(bottom: MediaDesign.space3),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([
                  _kind(stream['kind']),
                  if (stream['codec'] is String && (stream['codec'] as String).isNotEmpty)
                    (stream['codec'] as String).toUpperCase(),
                  if (stream['width'] is int && stream['height'] is int &&
                      (stream['width'] as int) > 0 && (stream['height'] as int) > 0)
                    '${stream['width']} × ${stream['height']}',
                  if (stream['hdr'] == true) 'HDR',
                  if (stream['channels'] is int && (stream['channels'] as int) > 0)
                    '${stream['channels']} ${_t('channels', 'canaux')}',
                  if (stream['language'] is String && (stream['language'] as String).isNotEmpty)
                    _language(stream['language']),
                ].join(' · '), style: theme.textTheme.bodyMedium),
                if (stream['title'] is String && (stream['title'] as String).isNotEmpty)
                  Text(stream['title'] as String, style: theme.textTheme.bodySmall),
                if (stream['is_default'] == true || stream['is_forced'] == true)
                  Text([
                    if (stream['is_default'] == true) _t('Default', 'Par défaut'),
                    if (stream['is_forced'] == true) _t('Forced', 'Forcé'),
                  ].join(' · '), style: theme.textTheme.bodySmall),
              ]),
            ),
          if (streams.isEmpty) Text(_t('No track information returned.', 'Aucune information de piste reçue.')),
        ],
      ],
    );
  }
}
