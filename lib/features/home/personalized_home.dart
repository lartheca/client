import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'home_preferences.dart';

import '../../core/api/native_transport.dart';
import 'media_playback.dart';
import 'playback_screen.dart';
import 'discovery_panel.dart';
import '../../core/design/media_design.dart';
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
    required this.onLibraries, this.preferences = const HomePreferences(),
    this.onlySection, this.onCustomize, this.motionDuration});
  final NativeTransport transport;
  final String session;
  final String unlock;
  final String language;
  final VoidCallback onLibraries;
  final HomePreferences preferences;
  final String? onlySection;
  final VoidCallback? onCustomize;
  final Duration? motionDuration;

  @override
  State<PersonalizedHomePanel> createState() => _PersonalizedHomePanelState();
}

class _PersonalizedHomePanelState extends State<PersonalizedHomePanel> {
  List<Map<String, Object?>> _resume = [];
  List<Map<String, Object?>> _recent = [];
  List<Map<String, Object?>> _favorites = [];
  List<Map<String, Object?>> _watchlist = [];
  bool? _wasCurrent;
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final returned = _wasCurrent == false && current;
    _wasCurrent = current;
    if (returned) WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_opening && !_loading) _load();
    });
  }

  @override
  void didUpdateWidget(covariant PersonalizedHomePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.transport != widget.transport || oldWidget.session != widget.session ||
        oldWidget.unlock != widget.unlock || oldWidget.language != widget.language ||
        oldWidget.onlySection != widget.onlySection) {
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
      _favorites = [];
      _watchlist = [];
    });
    try {
      final result = await widget.transport.request('GET', widget.onlySection == null ? '/api/v1/home?limit=12' : '/api/v1/home?limit=20',
        session: widget.session, unlock: widget.unlock);
      if (!mounted || generation != _generation) return;
      final data = result['body'];
      setState(() {
        if (result['status'] == 200 && data is Map &&
            data['resume'] is List && data['recent'] is List) {
          _resume = homeVideos(data['resume'], resume: true);
          _recent = homeVideos(data['recent'], resume: false);
          _favorites = homeVideos(data['favorites'], resume: false);
          _watchlist = homeVideos(data['watchlist'], resume: false);
        } else {
          _error = switch (result['status']) {
            401 || 403 => _t('Local catalogue unavailable for this profile.', 'Catalogue local indisponible pour ce profil.'),
            404 || 405 || 501 => _t('Personalized home requires a server update.', 'L’accueil personnalisé nécessite une mise à jour du serveur.'),
            _ => _t('Local catalogue unavailable.', 'Catalogue local indisponible.'),
          };
        }
      });
      if (result['status'] != 200) return;
      final saved = await widget.transport.request('GET', '/api/v1/saved-movies',
        session: widget.session, unlock: widget.unlock);
      if (!mounted || generation != _generation) return;
      final rows = saved['body'];
      if (saved['status'] == 200 && rows is List) {
        final movies = <Map<String, Object?>>[];
        for (final row in rows.whereType<Map<Object?, Object?>>()) {
          if (row['tmdb_id'] is! int || row['kind'] != 'movie' || row['title'] is! String) continue;
          movies.add({...Map<String, Object?>.from(row), 'id': "tmdb-${row['tmdb_id']}", 'remote_saved': true,
            'position': 0, 'completed': false});
        }
        List<Map<String, Object?>> merge(List<Map<String, Object?>> local, String flag) {
          final ids = movies.map((movie) => movie['tmdb_id']).toSet();
          return [
            ...movies.where((movie) => movie[flag] == true),
            ...local.where((movie) => !ids.contains(associatedTMDB(movie)?['id'])),
          ].take(widget.onlySection == null ? 12 : 20).toList();
        }
        setState(() {
          _favorites = merge(_favorites, 'favorite');
          _watchlist = merge(_watchlist, 'watchlist');
        });
      }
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
      if (item['remote_saved'] == true) {
        await openCinemaDetails(context, transport: transport, session: session,
          unlock: unlock, language: language, item: item);
        if (mounted && generation == _generation) await _load();
        return;
      }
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
      await openCinemaDetails(context, transport: transport, session: session,
        unlock: unlock, language: language, item: localCinemaItem(current)
          ..['title'] = homeVideoTitle({...current, 'series_title': item['series_title']}));
      if (mounted && generation == _generation) await _load();
    } catch (_) {
      if (mounted && generation == _generation) await _load();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _removeResume(Map<String, Object?> item) async {
    if (_opening || _loading) return;
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(_t('Remove from continue watching?', 'Retirer de « À reprendre » ?')),
      content: Text(_t('The playback position will be reset. Your file will not be deleted.',
        'La position de lecture sera remise à zéro. Le fichier ne sera pas supprimé.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_t('Cancel', 'Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(_t('Remove', 'Retirer'))),
      ],
    ));
    if (!mounted || confirmed != true || _opening || _loading) return;
    setState(() => _opening = true);
    try {
      final result = await widget.transport.request('PUT',
        '/api/v1/media/${Uri.encodeComponent(item['id'] as String)}/progress',
        session: widget.session, unlock: widget.unlock,
        body: '{"position":0,"completed":false}');
      if (!mounted) return;
      if (result['status'] == 204) {
        await _load();
      } else {
        setState(() => _error = _t('Unable to remove playback position.', 'Impossible de retirer la position de lecture.'));
      }
    } catch (_) {
      if (mounted) setState(() => _error = _t('Update not confirmed.', 'Modification non confirmée.'));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _resumeNow(Map<String, Object?> item) async {
    if (!Platform.isMacOS || _opening || _loading) return;
    setState(() { _opening = true; _error = null; });
    final generation = _generation;
    final id = item['id'] as String;
    final transport = widget.transport;
    final session = widget.session;
    final unlock = widget.unlock;
    try {
      final current = await transport.request('GET', '/api/v1/media/${Uri.encodeComponent(id)}/progress',
        session: session, unlock: unlock);
      if (!mounted || generation != _generation) return;
      final data = current['body'];
      if (current['status'] != 200 || data is! Map ||
          data['position'] is! int || (data['position'] as int) <= 0 ||
          data['completed'] != false) {
        await _load();
        return;
      }
      final result = await presentMediaPlayback(context: context, transport: transport,
        itemId: id, options: playbackOptions('direct_play'), session: session,
        unlock: unlock, title: homeVideoTitle(item), language: widget.language,
        startMs: data['position'] as int);
      if (!mounted || generation != _generation) return;
      if (result['status'] == 200) {
        await _load();
      } else {
        setState(() => _error = _t('Original playback unavailable. Open the title for playback settings.',
          'Lecture originale indisponible. Ouvrez la fiche pour régler la lecture.'));
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = _t('Unable to resume playback.', 'Impossible de reprendre la lecture.'));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _quickAction(Map<String, Object?> item, String action) async {
    if (_opening || _loading) return;
    if (action == 'resume') {
      await _resumeNow(item);
      return;
    }
    if (action == 'clear_resume') {
      await _removeResume(item);
      return;
    }
    setState(() { _opening = true; _error = null; });
    final generation = _generation;
    final path = '/api/v1/media/${Uri.encodeComponent(item['id'] as String)}';
    final transport = widget.transport;
    final session = widget.session;
    final unlock = widget.unlock;
    try {
      final flags = action == 'favorite' || action == 'watchlist';
      final tmdb = item['remote_saved'] == true ? item['tmdb_id'] : associatedTMDB(item)?['id'];
      final endpoint = flags && item['kind'] == 'movie' && tmdb is int
        ? Uri(path: '/api/v1/discovery/movie/$tmdb/flags', queryParameters: {'language': widget.language}).toString()
        : '$path/${flags ? "flags" : "progress"}';
      final current = await transport.request('GET', endpoint, session: session, unlock: unlock);
      if (!mounted || generation != _generation) return;
      final data = current['body'];
      if (current['status'] != 200 || data is! Map ||
          (flags && (data['favorite'] is! bool || data['watchlist'] is! bool)) ||
          (!flags && data['completed'] is! bool)) {
        throw StateError('Personal state unavailable');
      }
      final body = flags ? {
        'favorite': action == 'favorite' ? data['favorite'] != true : data['favorite'],
        'watchlist': action == 'watchlist' ? data['watchlist'] != true : data['watchlist'],
      } : {'position': 0, 'completed': data['completed'] != true};
      final result = await transport.request('PUT', endpoint,
        session: session, unlock: unlock, body: jsonEncode(body));
      if (!mounted || generation != _generation) return;
      if (result['status'] != 204) throw StateError('Not saved');
      await _load();
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = _t('Personal action not confirmed.', 'Action personnelle non confirmée.'));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _tile(Map<String, Object?> item, double width, {required bool resume}) {
    final theme = Theme.of(context);
    final id = item['id'];
    final remote = item['remote_saved'] == true;
    final tmdb = remote ? item['tmdb_id'] : associatedTMDB(item)?['id'];
    bool matches(Map<String, Object?> row) => row['id'] == id ||
      (tmdb is int && item['kind'] == 'movie' && row['kind'] == 'movie' &&
       (row['remote_saved'] == true ? row['tmdb_id'] : associatedTMDB(row)?['id']) == tmdb);
    final favorite = _favorites.any(matches);
    final listed = _watchlist.any(matches);
    return InkWell(
      borderRadius: MediaDesign.panelCorners(theme),
      onTap: _opening || _loading ? null : () => _open(item),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: width, height: width * 1.5, child: MediaPosterHover(
          duration: widget.motionDuration,
          overlay: Row(mainAxisSize: MainAxisSize.min, children: [
            if (resume) IconButton.filledTonal(
              tooltip: _t('Remove from continue watching', 'Retirer de « À reprendre »'),
              onPressed: _opening || _loading ? null : () => _removeResume(item),
              icon: const Icon(Icons.close, size: 18)),
            PopupMenuButton<String>(
              enabled: !_opening && !_loading,
              tooltip: _t('Quick actions', 'Actions rapides'),
              icon: const Icon(Icons.more_vert, color: Colors.white, shadows: [Shadow(blurRadius: 6, color: Colors.black)]),
              onSelected: (action) => _quickAction(item, action),
              itemBuilder: (_) => [
                if (Platform.isMacOS && item['completed'] == false && (item['position'] as int) > 0)
                  PopupMenuItem(value: 'resume', child: Text(_t('Resume playback', 'Reprendre la lecture'))),
                PopupMenuItem(value: 'watchlist', child: Text(listed
                  ? _t('Remove from my list', 'Retirer de Ma liste') : _t('Toggle my list', 'Ajouter / retirer de Ma liste'))),
                PopupMenuItem(value: 'favorite', child: Text(favorite
                  ? _t('Remove from favorites', 'Retirer des favoris') : _t('Toggle favorite', 'Ajouter / retirer des favoris'))),
                if (!remote) PopupMenuItem(value: 'watched', child: Text(item['completed'] == true
                  ? _t('Mark unwatched', 'Marquer comme non regardé') : _t('Mark watched', 'Marquer comme regardé'))),
                if (resume) PopupMenuItem(value: 'clear_resume', child: Text(_t('Remove resume', 'Retirer de « À reprendre »'))),
              ],
            ),
          ]),
          child: TMDBPoster(transport: widget.transport, session: widget.session,
            unlock: widget.unlock, artworkId: remote ? item['poster_id'] : associatedTMDB(item)?['poster_id'],
            width: width, height: width * 1.5),
        )),
        const SizedBox(height: 8),
        Text(remote ? item['title'] as String : homeVideoTitle(item), maxLines: 2, overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall),
        const SizedBox(height: 3),
        Text(resume ? _t('Resume at', 'Reprendre à')+' '+formatPlaybackPosition(item['position'] as int)
          : remote ? _t('Saved film', 'Film enregistré')
          : item['completed'] == true ? _t('Watched', 'Regardé')
          : item['kind'] == 'movie' ? _t('Film', 'Film') : _t('Episode', 'Épisode'),
          maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
      ]),
    );
  }

  Widget _shelf(String title, List<Map<String, Object?>> rows, {required bool resume}) {
    return LayoutBuilder(builder: (context, constraints) {
      final adaptive = MediaDesign.adaptivePosterWidth(constraints.maxWidth);
      final width = widget.onlySection == null && rows.length == 1
        ? adaptive.clamp(112.0, 156.0).toDouble() : adaptive;
      final scale = MediaQuery.textScalerOf(context);
      final height = width * 1.5 + scale.scale(58) + 10;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        if (widget.onlySection != null)
          Wrap(spacing: 14, runSpacing: 16, children: [
            for (final item in rows) SizedBox(width: width, child: _tile(item, width, resume: resume)),
          ])
        else
          SizedBox(height: height, child: ListView.separated(
            scrollDirection: Axis.horizontal, itemCount: rows.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (_, index) => SizedBox(width: width,
              child: _tile(rows[index], width, resume: resume)),
          )),
        const SizedBox(height: 12),
      ]);
    });
  }

  Widget _visibleShelves(List<String> keys, Map<String, List<Map<String, Object?>>> sections) {
    return LayoutBuilder(builder: (context, constraints) {
      Widget shelf(String key) => _shelf(
        widget.onlySection == null ? homeSectionLabel(key, widget.language)
          : _t('Saved titles', 'Titres enregistrés'),
        sections[key]!, resume: key == 'resume');
      final children = <Widget>[];
      for (var i = 0; i < keys.length; i++) {
        final key = keys[i];
        if (widget.onlySection == null && constraints.maxWidth >= 980 &&
            i + 1 < keys.length && sections[key]!.length <= 2 &&
            sections[keys[i + 1]]!.length <= 2) {
          children.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: shelf(key)),
            const SizedBox(width: 24),
            Expanded(child: shelf(keys[++i])),
          ]));
        } else {
          children.add(shelf(key));
        }
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    });
  }

  @override
  Widget build(BuildContext context) {
    final sections = {'resume': _resume, 'watchlist': _watchlist, 'favorites': _favorites, 'recent': _recent};
    final keys = widget.onlySection == null
      ? widget.preferences.sections.where((key) => !widget.preferences.hidden.contains(key))
      : [widget.onlySection!];
    final visible = keys.where((key) => sections[key]?.isNotEmpty == true).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(widget.onlySection == null ? _t('Your library', 'Votre bibliothèque')
          : homeSectionLabel(widget.onlySection!, widget.language),
          style: Theme.of(context).textTheme.headlineSmall)),
        if (widget.onlySection == null) ...[
          if (widget.onCustomize != null) IconButton(tooltip: _t('Customize home', 'Personnaliser l’accueil'),
            onPressed: widget.onCustomize, icon: const Icon(Icons.tune)),
          TextButton(onPressed: _opening ? null : widget.onLibraries, child: Text(_t('Libraries', 'Bibliothèques'))),
        ],
        IconButton(onPressed: _loading || _opening ? null : _load, icon: const Icon(Icons.refresh),
          tooltip: _t('Refresh library', 'Actualiser la bibliothèque')),
      ]),
      if (_loading || _opening) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (!_loading && _error == null && visible.isEmpty)
        Text(widget.onlySection == null ? _t('No playable videos in visible sections.', 'Aucune vidéo dans les sections visibles.')
          : _t('This list is empty.', 'Cette liste est vide.')),
      if (visible.isNotEmpty) _visibleShelves(visible, sections),
      const SizedBox(height: 8),
    ]);
  }
}
