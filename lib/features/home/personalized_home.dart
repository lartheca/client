import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';
import 'media_playback.dart';
import 'tmdb_metadata.dart';

List<Map<String, Object?>> homeVideos(Object? raw, {required bool resume}) {
  if (raw is! List) return [];
  final seen = <String>{};
  final out = <Map<String, Object?>>[];
  for (final row in raw.whereType<Map<Object?, Object?>>()) {
    final id = row['id'];
    final position = row['position'];
    if (id is! String || id.isEmpty || row['title'] is! String ||
        !const ['movie', 'episode'].contains(row['kind']) ||
        row['available'] != true || row['can_play'] != true ||
        position is! int || position < 0 || row['completed'] is! bool ||
        (resume && (position == 0 || row['completed'] == true)) ||
        !seen.add(id)) {
      continue;
    }
    out.add(Map<String, Object?>.from(row));
    if (out.length == 20) break;
  }
  return out;
}

String homeVideoTitle(Map<String, Object?> item) {
  final series = item['series_title'];
  final title = catalogueTitle(item);
  if (item['kind'] != 'episode' || series is! String || series.isEmpty) return title;
  final season = item['parent_index'];
  final episode = item['index_number'];
  final number = season is int && episode is int
    ? ' · S'+season.toString().padLeft(2, '0')+'E'+episode.toString().padLeft(2, '0')
    : '';
  return '$series$number · $title';
}

class PersonalizedHomePanel extends StatefulWidget {
  const PersonalizedHomePanel({super.key, required this.transport,
    required this.session, required this.unlock, required this.language,
    required this.onLibraries});
  final NativeTransport transport;
  final String session;
  final String unlock;
  final String language;
  final VoidCallback onLibraries;

  @override
  State<PersonalizedHomePanel> createState() => _PersonalizedHomePanelState();
}

class _PersonalizedHomePanelState extends State<PersonalizedHomePanel> {
  List<Map<String, Object?>> _resume = [];
  List<Map<String, Object?>> _recent = [];
  int _generation = 0;
  bool _loading = true;
  bool _opening = false;
  String? _error;
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant PersonalizedHomePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.transport != widget.transport || oldWidget.session != widget.session ||
        oldWidget.unlock != widget.unlock || oldWidget.language != widget.language) {
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _resume = [];
      _recent = [];
    });
    try {
      final result = await widget.transport.request('GET', '/api/v1/home?limit=12',
        session: widget.session, unlock: widget.unlock);
      if (!mounted || generation != _generation) return;
      final data = result['body'];
      setState(() {
        if (result['status'] == 200 && data is Map &&
            data['resume'] is List && data['recent'] is List) {
          _resume = homeVideos(data['resume'], resume: true);
          _recent = homeVideos(data['recent'], resume: false);
        } else {
          _error = switch (result['status']) {
            401 || 403 => _t('Local catalogue unavailable for this profile.', 'Catalogue local indisponible pour ce profil.'),
            404 || 405 || 501 => _t('Personalized home requires a server update.', 'L’accueil personnalisé nécessite une mise à jour du serveur.'),
            _ => _t('Local catalogue unavailable.', 'Catalogue local indisponible.'),
          };
        }
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = _t('Local catalogue unavailable.', 'Catalogue local indisponible.'));
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _open(Map<String, Object?> item) async {
    if (_opening || _loading) return;
    setState(() => _opening = true);
    final generation = _generation;
    final id = item['id'] as String;
    final transport = widget.transport;
    final session = widget.session;
    final unlock = widget.unlock;
    final language = widget.language;
    try {
      final response = await transport.request('GET',
        '/api/v1/media/'+Uri.encodeComponent(id), session: session, unlock: unlock);
      if (!mounted || generation != _generation) return;
      final body = response['body'];
      if (response['status'] != 200 || body is! Map ||
          body['id'] != id || body['available'] != true || body['can_play'] != true ||
          !const ['movie', 'episode'].contains(body['kind'])) {
        await _load();
        return;
      }
      final current = Map<String, Object?>.from(body);
      final title = homeVideoTitle({...current, 'series_title': item['series_title']});
      var playing = false;
      await showDialog<void>(
        context: context, barrierDismissible: false,
        builder: (context) => StatefulBuilder(builder: (context, update) =>
          PopScope(canPop: !playing, child: AlertDialog(
            title: Text(title),
            content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (associatedTMDB(current) != null)
                  TMDBMetadataSummary(item: current, transport: transport,
                    session: session, unlock: unlock, language: language),
                if (associatedTMDB(current) == null && current['overview'] is String)
                  Text(current['overview'] as String),
                MediaPlayback(transport: transport, session: session, unlock: unlock,
                  itemId: id, title: title, language: language, allowed: true,
                  onBusyChanged: (value) => update(() => playing = value)),
              ],
            ))),
            actions: [TextButton(onPressed: playing ? null : () => Navigator.pop(context),
              child: Text(language == 'fr' ? 'Fermer' : 'Close'))],
          ))),
      );
      if (mounted && generation == _generation) await _load();
    } catch (_) {
      if (mounted && generation == _generation) await _load();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _shelf(String title, List<Map<String, Object?>> rows, {required bool resume}) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: theme.textTheme.titleLarge),
      const SizedBox(height: 8),
      SizedBox(height: 248, child: ListView.separated(
        scrollDirection: Axis.horizontal, itemCount: rows.length,
        separatorBuilder: (context, index) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final item = rows[index];
          return SizedBox(width: 164, child: Card(
            margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias,
            child: InkWell(onTap: _opening ? null : () => _open(item), child: Padding(
              padding: const EdgeInsets.all(10), child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Center(child: TMDBPoster(transport: widget.transport,
                    session: widget.session, unlock: widget.unlock,
                    artworkId: associatedTMDB(item)?['poster_id'])),
                  const SizedBox(height: 8),
                  Text(homeVideoTitle(item), maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall),
                  const Spacer(),
                  Text(resume
                    ? _t('Resume at', 'Reprendre à')+' '+formatPlaybackPosition(item['position'] as int)
                    : item['kind'] == 'movie' ? _t('Film', 'Film') : _t('Episode', 'Épisode'),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                ],
              ),
            )),
          ));
        },
      )),
      const SizedBox(height: 20),
    ]);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(_t('Your library', 'Votre bibliothèque'),
          style: Theme.of(context).textTheme.headlineSmall)),
        TextButton(onPressed: _opening ? null : widget.onLibraries, child: Text(_t('Libraries', 'Bibliothèques'))),
        IconButton(onPressed: _loading || _opening ? null : _load, icon: const Icon(Icons.refresh),
          tooltip: _t('Refresh library', 'Actualiser la bibliothèque')),
      ]),
      if (_loading || _opening) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (!_loading && _error == null && _resume.isEmpty && _recent.isEmpty)
        Text(_t('No playable local videos yet.', 'Aucune vidéo locale disponible pour le moment.')),
      if (_resume.isNotEmpty) _shelf(_t('Continue watching', 'Reprendre la lecture'), _resume, resume: true),
      if (_recent.isNotEmpty) _shelf(_t('Recently added', 'Derniers ajouts'), _recent, resume: false),
      const SizedBox(height: 16),
    ],
  );
}
