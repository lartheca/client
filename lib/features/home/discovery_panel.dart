import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';
import '../../core/design/media_design.dart';

class DiscoveryPanel extends StatefulWidget {
  const DiscoveryPanel({
    super.key,
    required this.transport,
    required this.session,
    required this.unlock,
    required this.kind,
    required this.language,
    this.scrollController,
    this.showHero = false,
    this.searchController,
    this.sectionTitle,
    this.groupedSearch = false,
    this.homeShelf = false,
    this.onViewAll,
    this.showAttribution = true,
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String kind;
  final String language;
  final ScrollController? scrollController;
  final bool showHero;
  final TextEditingController? searchController;
  final String? sectionTitle;
  final bool groupedSearch;
  final bool homeShelf;
  final VoidCallback? onViewAll;
  final bool showAttribution;

  @override
  State<DiscoveryPanel> createState() => _DiscoveryPanelState();
}

class _DiscoveryPanelState extends State<DiscoveryPanel> {
  late final _search = widget.searchController ?? TextEditingController();
  List<Map<Object?, Object?>> _items = [];
  String _query = '';
  Timer? _debounce;
  int _generation = 0;
  bool _queued = false;
  final Map<String, Future<Uint8List?>> _artwork = {};
  Future<void> _artworkTail = Future<void>.value();
  String? _error;
  bool _busy = false;
  int _page = 1;
  int _totalPages = 1;
  int _featuredIndex = 0;
  bool _browseAll = false;
  bool get _shelfMode => !_browseAll && (
    ((widget.showHero || widget.homeShelf) && _query.isEmpty) ||
    (widget.groupedSearch && _query.isNotEmpty));

  @override
  void initState() {
    super.initState();
    widget.scrollController?.addListener(_maybeLoadMore);
    _search.addListener(_searchChanged);
    _query = _search.text.trim();
    _load();
  }

  @override
  void dispose() {
    widget.scrollController?.removeListener(_maybeLoadMore);
    _debounce?.cancel();
    _search.removeListener(_searchChanged);
    if (widget.searchController == null) _search.dispose();
    super.dispose();
  }

  void _searchChanged() {
    _generation++;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) _load(search: true);
    });
  }

  void _maybeLoadMore() {
    final scroll = widget.scrollController;
    if (_shelfMode || !mounted || scroll == null || !scroll.hasClients || _busy ||
        _error != null || _debounce?.isActive == true || _queued ||
        _items.isEmpty || _page >= _totalPages) return;
    if (scroll.position.extentAfter < 700) {
      unawaited(_load(page: _page + 1));
    }
  }

  Future<void> _load({int page = 1, bool search = false}) async {
    if (search) {
      _query = _search.text.trim();
      _generation++;
      if (_busy) {
        _queued = true;
        return;
      }
    }
    if (_busy) return;
    final generation = _generation;
    setState(() {
      _busy = true;
      _error = null;
      if (page == 1) {
        _items = [];
        _page = 1;
        _totalPages = 1;
        _featuredIndex = 0;
      }
    });
    try {
      final path = Uri(path: '/api/v1/discovery', queryParameters: {
        'kind': widget.kind,
        'language': widget.language,
        'page': page.toString(),
        if (_query.isNotEmpty) 'q': _query,
      }).toString();
      final response = await widget.transport.request(
        'GET', path, session: widget.session, unlock: widget.unlock,
      );
      if (!mounted || generation != _generation) return;
      final data = response['body'];
      setState(() {
        if (response['status'] == 200 && data is Map<Object?, Object?> &&
            data['items'] is List) {
          final items = (data['items'] as List)
              .whereType<Map<Object?, Object?>>().toList();
          if (page == 1) {
            _items = items;
          } else {
            final seen = _items.map((item) => item['tmdb_id']).toSet();
            _items = [..._items, ...items.where((item) => seen.add(item['tmdb_id']))];
          }
          _page = page;
          _totalPages = data['total_pages'] is int
              ? data['total_pages'] as int : 1;
        } else {
          _error = switch (response['status']) {
            401 => _label('Your session expired. Sign in again.', 'Votre session a expiré. Reconnectez-vous.'),
            403 => _label('Discovery is unavailable for this profile or the profile unlock expired.', 'La découverte est indisponible pour ce profil ou le déverrouillage a expiré.'),
            429 => _label('Too many requests. Please retry.', 'Trop de requêtes. Veuillez réessayer.'),
            503 => _label('Discovery provider unavailable. Contact your administrator.', 'Le service de découverte est indisponible. Contactez votre administrateur.'),
            _ => 'Discovery failed (HTTP ${response['status'] ?? 'unavailable'}).',
          };
        }
      });
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _error = _label('Unable to reach the server.', 'Impossible de joindre le serveur.'));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_queued) {
          _queued = false;
          unawaited(_load());
        }
      }
    }
  }

  String _label(String en, String fr) => widget.language == 'fr' ? fr : en;

  String _metadata(Map<Object?, Object?> item) {
    final date = DateTime.tryParse(item['date']?.toString() ?? '');
    final locale = Locale(widget.language);
    final formatted = date == null ? '' :
        MaterialLocalizations.of(context).formatCompactDate(date);
    // Material localization follows the active app locale, not the device date.
    final localized = date == null ? '' : switch (locale.languageCode) {
      'fr' || 'en' || 'de' || 'es' || 'it' || 'pt' || 'nl' || 'ja' =>
        _formatDate(date, locale.languageCode),
      _ => formatted,
    };
    final rating = item['rating'];
    return [if (localized.isNotEmpty) localized,
      if (rating is num && rating > 0) 'TMDB ${rating.toStringAsFixed(1)}/10']
      .join(' · ');
  }

  String _formatDate(DateTime date, String language) {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    return switch (language) {
      'en' => '$m/$d/${date.year}',
      'de' => '$d.$m.${date.year}',
      'ja' => '${date.year}/$m/$d',
      _ => '$d/$m/${date.year}',
    };
  }

  Future<Uint8List?> _image(Object? id) {
    if (id is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      return Future.value(null);
    }
    final existing = _artwork[id];
    if (existing != null) return existing;
    if (_artwork.length >= 64) _artwork.remove(_artwork.keys.first);
    final future = _artworkTail.then<Uint8List?>((_) async {
      if (!mounted) return null;
      try {
        final response = await widget.transport.request(
          'GET', '/api/v1/discovery/artwork/$id',
          session: widget.session, unlock: widget.unlock,
        );
        final body = response['body'];
        if (response['status'] != 200 || body is! Map<Object?, Object?> ||
            !['image/jpeg', 'image/png'].contains(body['media_type'])) return null;
        final data = body['data'];
        if (data is! String || data.length > 699052) return null;
        final bytes = base64Decode(data);
        return bytes.isNotEmpty && bytes.length <= 512 * 1024 ? bytes : null;
      } catch (_) {
        return null;
      }
    });
    _artworkTail = future.then<void>((_) {});
    _artwork[id] = future;
    return future;
  }

  Widget _art(Object? id, {bool backdrop = false}) {
    final colors = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List?>(
      future: _image(id),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        return ColoredBox(
          color: colors.surfaceContainerHigh,
          child: bytes == null
            ? Center(child: Icon(widget.kind == 'movie'
                ? Icons.movie_outlined : Icons.tv,
              size: 36, color: colors.onSurfaceVariant))
            : Image.memory(bytes, fit: BoxFit.cover,
                width: double.infinity, height: double.infinity,
                cacheWidth: backdrop ? 780 : 342,
                errorBuilder: (_, __, ___) => const Center(
                  child: Icon(Icons.image_not_supported_outlined))),
        );
      },
    );
  }

  Widget _featured(Map<Object?, Object?> item) {
    final theme = Theme.of(context);
    final count = _items.length.clamp(1, 5).toInt();
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= MediaDesign.desktop;
      final inset = wide ? MediaDesign.space7 : MediaDesign.space5;
      final minHeight = MediaDesign.homeHero(
        constraints.maxWidth, MediaQuery.sizeOf(context).height);
      return ClipRRect(
        borderRadius: MediaDesign.panelCorners(theme),
        child: Stack(children: [
          Positioned.fill(child: _art(item['backdrop_id'], backdrop: true)),
          const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [Colors.black, Color(0xB3000000), Color(0x00000000)],
              stops: [0, .35, 1]),
          ))),
          const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xCC000000), Colors.transparent],
              stops: [0, .65]),
          ))),
          Container(
            width: double.infinity,
            constraints: BoxConstraints(minHeight: minHeight),
            alignment: Alignment.bottomLeft,
            padding: EdgeInsets.fromLTRB(inset, count > 1 ? 60 : inset,
              inset, count > 1 ? 38 : inset),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide
                ? constraints.maxWidth * .50 : double.infinity),
              child: Column(mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_label('FEATURED', 'À LA UNE'),
                    style: const TextStyle(color: Colors.white70,
                      letterSpacing: 2, fontSize: 11, fontWeight: FontWeight.w600)),
                  const SizedBox(height: MediaDesign.space3),
                  Text(item['title']?.toString() ?? '', maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineSmall
                      ?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                  const SizedBox(height: MediaDesign.space3),
                  Text(_metadata(item), style: const TextStyle(color: Colors.white70)),
                  const SizedBox(height: MediaDesign.space3),
                  Text(item['overview']?.toString() ?? '', maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, height: 1.4)),
                  const SizedBox(height: MediaDesign.space3),
                  FilledButton.icon(onPressed: () => _details(item),
                    icon: const Icon(Icons.info_outline),
                    label: Text(_label('View details', 'Plus d’informations'))),
                ]),
            ),
          ),
          if (count > 1) Positioned(right: MediaDesign.space3, top: MediaDesign.space3,
            child: Row(children: [
              IconButton(tooltip: _label('Previous featured title', 'Contenu précédent'),
                color: Colors.white, onPressed: () => setState(() {
                  _featuredIndex = (_featuredIndex + count - 1) % count;
                }), icon: const Icon(Icons.chevron_left)),
              IconButton(tooltip: _label('Next featured title', 'Contenu suivant'),
                color: Colors.white, onPressed: () => setState(() {
                  _featuredIndex = (_featuredIndex + 1) % count;
                }), icon: const Icon(Icons.chevron_right)),
            ])),
          if (count > 1) Positioned(bottom: MediaDesign.space2, left: 0, right: 0,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var index = 0; index < count; index++)
                Semantics(
                  selected: index == _featuredIndex,
                  label: '${_label('Featured title', 'Contenu à la une')} ${index + 1}',
                  child: InkWell(
                      onTap: () => setState(() => _featuredIndex = index),
                      child: SizedBox(width: 32, height: 28,
                        child: Center(child: Container(
                          width: index == _featuredIndex ? 18 : 6,
                          height: 6, decoration: BoxDecoration(
                            color: index == _featuredIndex ? Colors.white : Colors.white38,
                            borderRadius: BorderRadius.circular(4)),
                        ))),
                  ),
                ),
            ])),
        ]),
      );
    });
  }

  Widget _poster(Map<Object?, Object?> item) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: MediaDesign.panelCorners(theme),
      onTap: () => _details(item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: ClipRRect(
            borderRadius: MediaDesign.panelCorners(theme),
            child: Stack(fit: StackFit.expand, children: [
              _art(item['poster_id']),
              if (item['rating'] is num && (item['rating'] as num) > 0)
                Positioned(top: 8, right: 8, child: DecoratedBox(
                  decoration: BoxDecoration(color: Colors.black87,
                    borderRadius: BorderRadius.circular(8)),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text('★ ${(item['rating'] as num).toStringAsFixed(1)}',
                      style: const TextStyle(color: Colors.white, fontSize: 12))),
                )),
            ]),
          )),
          const SizedBox(height: 8),
          Text(item['title']?.toString() ?? '', maxLines: 2,
            overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
          const SizedBox(height: 3),
          Text(_metadata(item), maxLines: 1, overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  Future<Map<Object?, Object?>> _fetchDetails(Map<Object?, Object?> item) async {
    final id = item['tmdb_id'];
    final kind = item['kind'] ?? widget.kind;
    if (id is! int || id <= 0 || !['movie', 'series'].contains(kind)) {
      throw StateError('Invalid media identifier');
    }
    final path = Uri(path: '/api/v1/discovery/$kind/$id',
      queryParameters: {'language': widget.language}).toString();
    final response = await widget.transport.request('GET', path,
      session: widget.session, unlock: widget.unlock);
    final data = response['body'];
    if (response['status'] != 200 || data is! Map<Object?, Object?>) {
      throw StateError('Details unavailable');
    }
    return data;
  }

  List<Map<Object?, Object?>> _detailRows(Object? value) =>
      value is List ? value.whereType<Map<Object?, Object?>>().toList() : [];

  String _duration(int minutes) {
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return hours == 0 ? '$rest min' :
        rest == 0 ? '${hours}h' : '${hours}h${rest.toString().padLeft(2, '0')} min';
  }

  String _detailText(Object? value) =>
      value is String ? value : '';

  Widget _relatedShelf(String title, List<Map<Object?, Object?>> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 32),
      Text(title, style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 16),
      SizedBox(height: 286, child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 16),
        itemBuilder: (_, i) => SizedBox(width: 144, child: _poster(items[i])),
      )),
    ]);
  }

  Widget _castShelf(List<Map<Object?, Object?>> people) {
    if (people.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 32),
      Text(_label('Cast', 'Distribution'), style: theme.textTheme.headlineSmall),
      const SizedBox(height: 16),
      SizedBox(height: 208, child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: people.length,
        separatorBuilder: (_, __) => const SizedBox(width: 16),
        itemBuilder: (_, i) {
          final person = people[i];
          return SizedBox(width: 112, child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(borderRadius: MediaDesign.panelCorners(theme),
                child: SizedBox(width: 112, height: 142,
                  child: _art(person['portrait_id']))),
              const SizedBox(height: 8),
              Text(_detailText(person['name']), maxLines: 1,
                overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
              Text(_detailText(person['role']), maxLines: 2,
                overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
            ],
          ));
        },
      )),
    ]);
  }

  Widget _aboutDetails(Map<Object?, Object?> data, Map<Object?, Object?> item) {
    final theme = Theme.of(context);
    final genres = data['genres'];
    final studios = data['studios'];
    final crew = _detailRows(data['crew']);
    final directors = crew.where((p) => p['role'] == 'Director')
        .map((p) => _detailText(p['name'])).where((v) => v.isNotEmpty).join(', ');
    final runtime = data['runtime'];
    final rows = <(String, String)>[
      (_label('Original title', 'Titre original'), _detailText(data['original_title'])),
      (_label('Release date', 'Date de sortie'), DateTime.tryParse(_detailText(item['date'])) == null ? '' :
        _formatDate(DateTime.parse(_detailText(item['date'])), widget.language)),
      (_label('Director', 'Réalisation'), directors),
      (_label('Genres', 'Genres'), genres is List ? genres.whereType<String>().join(' · ') : ''),
      (_label('Duration', 'Durée'), runtime is int && runtime > 0 ? _duration(runtime) : ''),
      (_label('Production', 'Production'), studios is List ? studios.whereType<String>().join(' · ') : ''),
      (_label('Collection', 'Collection'), _detailText(data['collection'])),
    ];
    return LayoutBuilder(builder: (context, constraints) {
      final information = Wrap(spacing: 32, runSpacing: 22, children: [
        for (final row in rows.where((r) => r.$2.isNotEmpty))
          SizedBox(width: constraints.maxWidth > 700 ? 220 : 160,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(row.$1, style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: 5),
              Text(row.$2, style: theme.textTheme.titleSmall),
            ])),
      ]);
      if (constraints.maxWidth < 500) return information;
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(borderRadius: MediaDesign.panelCorners(theme),
          child: SizedBox(width: 132, height: 198, child: _art(item['poster_id']))),
        const SizedBox(width: 28),
        Expanded(child: information),
      ]);
    });
  }

  Widget _crewDetails(Map<Object?, Object?> data) {
    final crew = _detailRows(data['crew']);
    if (crew.isEmpty) return Text(_label('No crew information available.', 'Aucune information sur l’équipe technique.'));
    final theme = Theme.of(context);
    return Wrap(spacing: 24, runSpacing: 18, children: [
      for (final person in crew)
        SizedBox(width: 210, child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(8),
            child: SizedBox(width: 48, height: 64, child: _art(person['portrait_id']))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_detailText(person['name']), style: theme.textTheme.titleSmall),
            Text(_detailText(person['role']), style: theme.textTheme.bodySmall),
          ])),
        ])),
    ]);
  }

  void _details(Map<Object?, Object?> item) {
    final theme = Theme.of(context);
    final details = _fetchDetails(item);
    var selected = 0;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => Theme(
        data: theme,
        child: StatefulBuilder(builder: (context, setPageState) => Scaffold(
          body: FutureBuilder<Map<Object?, Object?>>(
            future: details,
            builder: (context, snapshot) {
              final data = snapshot.data ?? <Object?, Object?>{};
              final runtime = data['runtime'];
              final genres = data['genres'];
              return CustomScrollView(slivers: [
                SliverToBoxAdapter(child: LayoutBuilder(builder: (context, constraints) {
                  final wide = constraints.maxWidth >= MediaDesign.desktop;
                  final inset = wide ? MediaDesign.space7 : MediaDesign.space6;
                  final minHeight = MediaDesign.homeHero(
                    constraints.maxWidth, MediaQuery.sizeOf(context).height);
                  final overview = _detailText(data['overview']).isNotEmpty
                    ? _detailText(data['overview']) : _detailText(item['overview']);
                  return Stack(children: [
                    Positioned.fill(child: _art(item['backdrop_id'], backdrop: true)),
                    Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft, end: Alignment.centerRight,
                        colors: [theme.scaffoldBackgroundColor,
                          theme.scaffoldBackgroundColor.withValues(alpha: .82),
                          theme.scaffoldBackgroundColor.withValues(alpha: .08)],
                        stops: const [0, .35, 1],
                      )))),
                    Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter, end: Alignment.topCenter,
                        colors: [theme.scaffoldBackgroundColor, Colors.transparent],
                        stops: const [0, .42],
                      )))),
                    Container(
                      width: double.infinity,
                      constraints: BoxConstraints(minHeight: minHeight),
                      alignment: Alignment.bottomLeft,
                      padding: EdgeInsets.fromLTRB(inset, 68, inset, MediaDesign.space6),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: wide
                          ? (constraints.maxWidth * .56).clamp(360.0, 760.0).toDouble()
                          : double.infinity),
                        child: Column(mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(item['title']?.toString() ?? '',
                              maxLines: 3, overflow: TextOverflow.ellipsis,
                              style: (wide ? theme.textTheme.displayMedium : theme.textTheme.headlineMedium)
                                ?.copyWith(fontWeight: FontWeight.w800)),
                            const SizedBox(height: MediaDesign.space4),
                            Wrap(spacing: MediaDesign.space4, runSpacing: MediaDesign.space2, children: [
                              Text(_metadata(item)),
                              if (runtime is int && runtime > 0) Text(_duration(runtime)),
                              if (genres is List) Text(genres.whereType<String>().take(3).join(' · ')),
                            ]),
                            if (overview.isNotEmpty) ...[
                              const SizedBox(height: MediaDesign.space5),
                              Text(overview, maxLines: wide ? 3 : 4,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyLarge?.copyWith(height: 1.5)),
                              TextButton(
                                onPressed: () => showDialog<void>(
                                  context: context,
                                  builder: (context) => AlertDialog(
                                    title: Text(_label('Synopsis', 'Synopsis')),
                                    content: SingleChildScrollView(child: Text(overview)),
                                    actions: [TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: Text(_label('Close', 'Fermer')),
                                    )],
                                  ),
                                ),
                                child: Text(_label('Read full synopsis', 'Lire le synopsis complet')),
                              ),
                            ],
                          ]),
                      ),
                    ),
                    Positioned(top: MediaDesign.space4, left: MediaDesign.space5,
                      child: IconButton(
                        tooltip: _label('Back', 'Retour'),
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back))),
                  ]);
                })),
                SliverToBoxAdapter(child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 28, 32),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    // Discovery metadata does not grant playback or account capabilities.
                    // Keep the planned public actions visible but disabled until the
                    // server and client provide a verified capability and handler.
                    Wrap(spacing: MediaDesign.space3, runSpacing: MediaDesign.space3, children: [
                        for (final action in [
                          (_label('Watch', 'Regarder'), Icons.play_arrow, true),
                          (_label('Resume', 'Reprendre'), Icons.play_circle_outline, false),
                          (widget.language == 'fr' ? 'Bande-annonce' : 'Trailer', Icons.movie_outlined, false),
                          (widget.language == 'fr' ? 'Ma liste' : 'My list', Icons.add, false),
                          (widget.language == 'fr' ? 'Favoris' : 'Favorites', Icons.favorite_border, false),
                          (widget.language == 'fr' ? 'Télécharger' : 'Download', Icons.download_outlined, false),
                          (widget.language == 'fr' ? 'Collection' : 'Collection', Icons.collections_bookmark_outlined, false),
                          (_label('Request title', 'Demander le contenu'), Icons.playlist_add, false),
                          (widget.language == 'fr' ? 'Marquer comme regardé' : 'Mark watched', Icons.check, false),
                        ])
                          MediaAction(label: action.$1, icon: action.$2, primary: action.$3,
                            state: MediaActionState.notImplemented,
                            reason: _label('Not available yet', 'Pas encore disponible')),
                      ]),
                    const SizedBox(height: MediaDesign.space3),
                    Text(_label(
                      'Playback and personal actions are not available yet.',
                      'La lecture et les actions personnelles ne sont pas encore disponibles.'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant)),
                    const SizedBox(height: MediaDesign.space6),
                    SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(
                      children: [
                        for (final tab in [(0, _label('About', 'À propos')), (1, _label('Cast', 'Distribution')), (2, _label('Crew', 'Équipe technique')), (3, _label('Similar titles', 'Contenus similaires'))])
                          InkWell(onTap: () => setPageState(() => selected = tab.$1),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                              decoration: BoxDecoration(border: Border(bottom: BorderSide(
                                color: selected == tab.$1 ? theme.colorScheme.primary : Colors.transparent,
                                width: 3))),
                              child: Text(tab.$2, style: theme.textTheme.titleSmall),
                            )),
                      ],
                    )),
                    const Divider(height: 1),
                    const SizedBox(height: MediaDesign.space5),
                    if (selected == 0) ...[
                      const SizedBox(height: MediaDesign.space6),
                      Text('Synopsis',
                        style: theme.textTheme.titleMedium),
                      const SizedBox(height: MediaDesign.space3),
                      Text(_detailText(data['overview']).isNotEmpty
                        ? _detailText(data['overview']) : _detailText(item['overview']),
                        style: theme.textTheme.bodyLarge?.copyWith(height: 1.5)),
                      const SizedBox(height: MediaDesign.space6),
                    ],
                    if (snapshot.connectionState != ConnectionState.done)
                      const LinearProgressIndicator()
                    else if (snapshot.hasError)
                      Text(_label('Additional metadata is temporarily unavailable.', 'Les informations complémentaires sont temporairement indisponibles.'))
                    else if (selected == 0) _aboutDetails(data, item)
                    else if (selected == 1) _castShelf(_detailRows(data['cast']))
                    else if (selected == 2) _crewDetails(data)
                    else ...[
                      _relatedShelf(_label('Similar titles', 'Contenus similaires'), _detailRows(data['similar'])),
                      _relatedShelf(_label('Recommendations', 'Recommandations'), _detailRows(data['recommendations'])),
                      if (_detailRows(data['similar']).isEmpty && _detailRows(data['recommendations']).isEmpty)
                        Text(_label('No related titles available.', 'Aucun contenu similaire disponible.')),
                    ],
                  ]),
                )),
              ]);
            },
          ),
        )),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.searchController == null) ...[
          TextField(controller: _search, maxLength: 100,
            decoration: InputDecoration(
              hintText: widget.language == 'fr' ? 'Rechercher un titre' : 'Search titles',
              prefixIcon: const Icon(Icons.search), counterText: '',
            )),
          const SizedBox(height: MediaDesign.space5),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) ...[
          Text(_error!),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: TextButton(
            onPressed: _busy ? null : () => _load(),
            child: Text(_label('Retry', 'Réessayer')),
          )),
        ],
        if (_shelfMode && widget.showHero && _query.isEmpty && _items.isNotEmpty) ...[
          _featured(_items[_featuredIndex.clamp(0, _items.length - 1).toInt()]),
          const SizedBox(height: MediaDesign.space5),
        ],
        Row(children: [
          Expanded(child: Text(widget.sectionTitle ?? (_query.isEmpty ? _label('Popular now', 'Populaires en ce moment') : _label('Search results', 'Résultats de recherche')),
            style: theme.textTheme.titleLarge)),
          if (_items.isNotEmpty && (((widget.showHero || widget.homeShelf) && _query.isEmpty) ||
              (widget.groupedSearch && _query.isNotEmpty)))
            TextButton(onPressed: _query.isEmpty && widget.onViewAll != null
                ? widget.onViewAll : () => setState(() => _browseAll = !_browseAll),
              child: Text(_browseAll
                ? widget.groupedSearch ? _label('Show less', 'Réduire') : _label('Back to home', 'Retour à l’accueil')
                : _label('View all', 'Tout afficher'))),
        ]),
        const SizedBox(height: 8),
        if (!_busy && _error == null && _items.isEmpty)
          Text(_label('No titles found.', 'Aucun titre trouvé.')),
        if (_shelfMode && _items.isNotEmpty)
          SizedBox(height: 250, child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (_, index) => SizedBox(width: MediaDesign.posterWidth, child: _poster(_items[index])),
          ))
        else if (_items.isNotEmpty) LayoutBuilder(builder: (context, constraints) {
          final columns = (constraints.maxWidth / 172).floor().clamp(1, 8).toInt();
          final tileWidth = (constraints.maxWidth - (columns - 1) * 16) / columns;
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _items.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 16,
              mainAxisSpacing: 20,
              mainAxisExtent: tileWidth * 1.5 + 72,
            ),
            itemBuilder: (context, index) => _poster(_items[index]),
          );
        }),
        if (!_shelfMode && _page < _totalPages && _items.isNotEmpty)
          TextButton(onPressed: _busy ? null : () => _load(page: _page + 1),
            child: Text(_label('Load more', 'Charger plus'))),
        if (widget.showAttribution) ...[
          const SizedBox(height: MediaDesign.space4),
          Text(_label('This product uses the TMDB API but is not endorsed or certified by TMDB.', 'Ce produit utilise l’API TMDB, mais n’est ni approuvé ni certifié par TMDB.'), style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }
}
