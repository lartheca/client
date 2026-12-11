import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';
import '../../core/design/media_design.dart';
import 'media_playback.dart';
import 'playback_screen.dart';
import 'media_probe.dart';
import 'tmdb_metadata.dart';

// A single full-page cinema destination for discovery and the local catalogue.
Future<void> openCinemaDetails(BuildContext context, {
  required NativeTransport transport, required String session,
  required String unlock, required String language,
  required Map<Object?, Object?> item,
}) {
  final theme = Theme.of(context);
  return Navigator.of(context, rootNavigator: true).push<void>(MaterialPageRoute<void>(
  builder: (_) => Theme(data: theme, child: DiscoveryPanel(transport: transport, session: session,
    unlock: unlock, kind: item['kind'] == 'series' ? 'series' : 'movie',
    language: language, detailItem: item)),
  ));
}

Map<Object?, Object?> localCinemaItem(Map<String, Object?> item) {
  final metadata = associatedTMDB(item);
  return <Object?, Object?>{
    'kind': item['kind'], 'local_id': item['id'],
    'title': catalogueTitle(item), 'overview': metadata?['overview'] ?? item['overview'],
    'date': metadata?['date'], 'poster_id': metadata?['poster_id'],
    if (metadata != null) 'tmdb_id': metadata['id'],
  };
}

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
    this.heroHeight = 'medium',
    this.autoplayHero = false,
    this.motionDuration,
    this.searchController,
    this.sectionTitle,
    this.groupedSearch = false,
    this.homeShelf = false,
    this.onViewAll,
    this.detailItem,
    this.afterHero,
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String kind;
  final String language;
  final ScrollController? scrollController;
  final bool showHero;
  final String heroHeight;
  final bool autoplayHero;
  final Duration? motionDuration;
  final TextEditingController? searchController;
  final String? sectionTitle;
  final bool groupedSearch;
  final bool homeShelf;
  final VoidCallback? onViewAll;
  final Map<Object?, Object?>? detailItem;
  final Widget? afterHero;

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
  Timer? _featuredTimer;
  bool _heroHovered = false, _heroFocused = false;
  Duration get _motion => MediaQuery.disableAnimationsOf(context) ? Duration.zero
    : widget.motionDuration ?? MediaDesign.motion(context);
  bool _browseAll = false;
  Future<Map<Object?, Object?>>? _cinemaDetails;
  Future<Map<String, Object?>?>? _cinemaLocal;
  bool _cinemaBusy = false;
  bool _personalBusy = false;
  Map<String, Object?>? _movieFlags;
  String? _personalError;
  String? _cinemaError;
  String? _acquisitionMessage;
  bool _acquisitionBusy = false;
  bool _acquisitionSubmitted = false;
  Timer? _acquisitionTimer;
  Map<Object?, Object?>? _tracking;
  bool _trackingStale = false;
  bool _trackingEnabled = false;
  bool _indexingAcquisition = false;
  String? _indexingMessage;
  bool get _shelfMode => !_browseAll && (
    ((widget.showHero || widget.homeShelf) && _query.isEmpty) ||
    (widget.groupedSearch && _query.isNotEmpty));

  @override
  void initState() {
    super.initState();
    if (widget.detailItem != null) {
      final item = widget.detailItem!;
      _cinemaDetails = item['tmdb_id'] is int ? _fetchDetails(item) : Future.value(<Object?, Object?>{});
      _cinemaLocal = _resolveLocalMovie(item);
      if (_isSavedMovie(item)) unawaited(_loadMovieFlags(item));
      unawaited(_cinemaDetails!.then((details) {
        if (!mounted || details['can_request'] != true) return;
        _trackingEnabled = true;
        unawaited(_refreshAcquisition(item, automatic: true));
        var trackingTicks = 0;
        _acquisitionTimer = Timer.periodic(const Duration(seconds: 3), (_) {
          trackingTicks++;
          final active = _tracking?['stage'] == 'downloading' && !_trackingStale;
          if (!active && trackingTicks % 5 != 0) return;
          if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
          final lifecycle = WidgetsBinding.instance.lifecycleState;
          if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
          if (!_indexingAcquisition && _tracking?['status'] != 'already_available' &&
              _tracking?['status'] != 'not_managed') {
            unawaited(_refreshAcquisition(item, automatic: true));
          }
        });
      }).catchError((Object _) {}));
      return;
    }
    widget.scrollController?.addListener(_maybeLoadMore);
    _search.addListener(_searchChanged);
    _query = _search.text.trim();
    _load();
    _configureFeaturedTimer();
  }

  @override
  void didUpdateWidget(covariant DiscoveryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.autoplayHero != widget.autoplayHero || oldWidget.showHero != widget.showHero) {
      _configureFeaturedTimer();
    }
  }

  void _configureFeaturedTimer() {
    _featuredTimer?.cancel();
    _featuredTimer = null;
    if (!widget.showHero || !widget.autoplayHero || widget.detailItem != null) return;
    _featuredTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted || _heroHovered || _heroFocused || _motion == Duration.zero ||
          !_shelfMode || _query.isNotEmpty || _items.length < 2 ||
          ModalRoute.of(context)?.isCurrent == false) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
      setState(() => _featuredIndex = (_featuredIndex + 1) % _items.length.clamp(1, 5).toInt());
    });
  }

  @override
  void dispose() {
    _acquisitionTimer?.cancel();
    _featuredTimer?.cancel();
    if (widget.detailItem == null) {
      widget.scrollController?.removeListener(_maybeLoadMore);
      _debounce?.cancel();
      _search.removeListener(_searchChanged);
      if (widget.searchController == null) _search.dispose();
    }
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
    return MouseRegion(onEnter: (_) => _heroHovered = true, onExit: (_) => _heroHovered = false,
      child: Focus(onFocusChange: (focused) => _heroFocused = focused,
        child: LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= MediaDesign.desktop;
      final inset = wide ? MediaDesign.space7 : MediaDesign.space5;
      final minHeight = MediaDesign.homeHero(
        constraints.maxWidth, MediaQuery.sizeOf(context).height, size: widget.heroHeight);
      return ClipRRect(
        borderRadius: MediaDesign.panelCorners(theme),
        child: Stack(children: [
          Positioned.fill(child: AnimatedSwitcher(duration: _motion,
            switchInCurve: Curves.easeOutCubic,
            layoutBuilder: (current, previous) => Stack(fit: StackFit.expand,
              children: [...previous, if (current != null) current]),
            child: SizedBox.expand(key: ValueKey(item['tmdb_id']), child: _art(item['backdrop_id'], backdrop: true)))),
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
              child: AnimatedSwitcher(duration: _motion,
                child: Column(key: ValueKey(item['tmdb_id']), mainAxisSize: MainAxisSize.min,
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
                ])),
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
                        child: Center(child: AnimatedContainer(duration: _motion, curve: Curves.easeOutCubic,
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
    })));
  }

  Widget _poster(Map<Object?, Object?> item) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: MediaDesign.panelCorners(theme),
      onTap: () => _details(item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: MediaPosterHover(duration: _motion,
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

  Future<void> _details(Map<Object?, Object?> item) => openCinemaDetails(context,
    transport: widget.transport, session: widget.session, unlock: widget.unlock,
    language: widget.language, item: item);

  int _detailTab = 0;

  Future<Map<String, Object?>?> _resolveLocalMovie(Map<Object?, Object?> item) async {
    if (item['kind'] != 'movie' && item['kind'] != 'episode') return null;
    final id = item['local_id'];
    final tmdb = item['tmdb_id'];
    if (id is! String && (tmdb is! int || tmdb <= 0)) return null;
    final path = id is String ? '/api/v1/media/'+Uri.encodeComponent(id)
      : '/api/v1/catalog/tmdb/movie/'+tmdb.toString();
    try {
      final result = await widget.transport.request('GET', path,
        session: widget.session, unlock: widget.unlock);
      final body = result['body'];
      if (result['status'] != 200 || body is! Map ||
          body['id'] is! String || body['kind'] != item['kind'] ||
          body['available'] != true || body['can_play'] != true ||
          (id is String && body['id'] != id)) return null;
      final local = Map<String, Object?>.from(body);
      if (tmdb is int && associatedTMDB(local)?['id'] != tmdb) return null;
      final base = '/api/v1/media/'+Uri.encodeComponent(local['id'] as String);
      try {
        final progress = await widget.transport.request('GET', '$base/progress',
          session: widget.session, unlock: widget.unlock);
        final data = progress['body'];
        if (progress['status'] == 200 && data is Map<Object?, Object?> &&
            data['position'] is int && data['completed'] is bool) {
          local['watched'] = data['completed'];
          if ((data['position'] as int) > 0 && data['completed'] == false) {
            local['resume_ms'] = data['position'];
          }
        }
      } catch (_) {
        // Progress failure must not make an otherwise playable movie unavailable.
      }
      try {
        final flags = await widget.transport.request('GET', '$base/flags',
          session: widget.session, unlock: widget.unlock);
        final values = flags['body'];
        if (flags['status'] == 200 && values is Map<Object?, Object?> &&
            values['favorite'] is bool && values['watchlist'] is bool) {
          local['favorite'] = values['favorite'];
          local['watchlist'] = values['watchlist'];
        }
      } catch (_) {
        // Older servers still support playback.
      }
      return local;
    } catch (_) { return null; }
  }

  bool _isSavedMovie(Map<Object?, Object?> item) =>
    item['kind'] == 'movie' && item['tmdb_id'] is int && (item['tmdb_id'] as int) > 0;

  String _movieFlagsPath(Map<Object?, Object?> item) => Uri(
    path: '/api/v1/discovery/movie/${item['tmdb_id']}/flags',
    queryParameters: {'language': widget.language}).toString();

  Future<void> _loadMovieFlags(Map<Object?, Object?> item) async {
    try {
      final result = await widget.transport.request('GET', _movieFlagsPath(item),
        session: widget.session, unlock: widget.unlock);
      final data = result['body'];
      if (!mounted) return;
      if (result['status'] != 200 || data is! Map ||
          data['favorite'] is! bool || data['watchlist'] is! bool) {
        throw StateError('Movie flags unavailable');
      }
      setState(() => _movieFlags = Map<String, Object?>.from(data));
    } catch (_) {
      if (mounted) setState(() => _personalError = _label('Movie lists unavailable.', 'Listes personnelles indisponibles.'));
    }
  }

  Future<void> _toggleMovieFlag(Map<Object?, Object?> item, String action) async {
    final current = _movieFlags;
    if (_personalBusy || current == null) return;
    final next = <String, Object?>{
      'favorite': action == 'favorite' ? current['favorite'] != true : current['favorite'],
      'watchlist': action == 'watchlist' ? current['watchlist'] != true : current['watchlist'],
    };
    setState(() { _personalBusy = true; _personalError = null; });
    try {
      final result = await widget.transport.request('PUT', _movieFlagsPath(item),
        session: widget.session, unlock: widget.unlock, body: jsonEncode(next));
      if (!mounted) return;
      if (result['status'] != 204) throw StateError('Not saved');
      setState(() => _movieFlags = next);
    } catch (_) {
      if (mounted) setState(() => _personalError = _label('Unable to save movie lists.', 'Impossible d’enregistrer les listes.'));
    } finally {
      if (mounted) setState(() => _personalBusy = false);
    }
  }

  Future<void> _showCollection(Map<Object?, Object?> details) async {
    final id = details['collection_id'];
    if (id is! int || id <= 0) return;
    final path = Uri(path: '/api/v1/discovery/collections/$id',
      queryParameters: {'language': widget.language}).toString();
    final future = widget.transport.request('GET', path, session: widget.session, unlock: widget.unlock);
    await showDialog<void>(context: context, builder: (context) => Dialog(
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1000, maxHeight: 700),
        child: Padding(padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(_detailText(details['collection']), style: Theme.of(context).textTheme.headlineSmall)),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
            const SizedBox(height: 16),
            Expanded(child: FutureBuilder<Map<String, Object?>>(future: future, builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
              final result = snapshot.data;
              final body = result?['body'];
              if (result?['status'] != 200 || body is! Map) {
                return Center(child: Text(_label('Collection unavailable.', 'Collection indisponible.')));
              }
              final items = _detailRows(body['items']);
              if (items.isEmpty) return Center(child: Text(_label('No visible films.', 'Aucun film visible.')));
              return GridView.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 180,
                  childAspectRatio: .55, crossAxisSpacing: 14, mainAxisSpacing: 16),
                itemCount: items.length, itemBuilder: (_, i) => _poster(items[i]));
            })),
          ]),
        ),
      ),
    ));
  }

  Future<void> _updateCinemaPersonal(Map<String, Object?> local, String action) async {
    if (_personalBusy || _cinemaBusy) return;
    if (action == 'clear_resume') {
      final confirm = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(_label('Remove from continue watching?', 'Retirer de « À reprendre » ?')),
        content: Text(_label('This resets the playback position without deleting the media.',
          'La position de lecture sera remise à zéro, sans supprimer le fichier.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_label('Cancel', 'Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(_label('Remove', 'Retirer'))),
        ],
      ));
      if (!mounted || confirm != true || _personalBusy || _cinemaBusy) return;
    }
    final flags = action == 'favorite' || action == 'watchlist';
    final body = flags ? <String, Object?>{
      'favorite': action == 'favorite' ? local['favorite'] != true : local['favorite'],
      'watchlist': action == 'watchlist' ? local['watchlist'] != true : local['watchlist'],
    } : <String, Object?>{
      'position': 0, 'completed': action == 'watched' && local['watched'] != true,
    };
    setState(() { _personalBusy = true; _personalError = null; });
    try {
      final result = await widget.transport.request('PUT',
        '/api/v1/media/${Uri.encodeComponent(local['id'] as String)}/${flags ? "flags" : "progress"}',
        session: widget.session, unlock: widget.unlock, body: jsonEncode(body));
      if (!mounted) return;
      if (result['status'] != 204) {
        setState(() => _personalError = _label('Unable to save personal state.', 'Impossible d’enregistrer ce réglage personnel.'));
        return;
      }
      final updated = Map<String, Object?>.of(local);
      if (flags) {
        updated.addAll(body);
      } else {
        updated['watched'] = body['completed'];
        updated.remove('resume_ms');
      }
      setState(() => _cinemaLocal = Future.value(updated));
    } catch (_) {
      if (mounted) setState(() => _personalError = _label('Update not confirmed. Reopen this page to refresh.', 'Modification non confirmée. Rouvrez la fiche pour actualiser.'));
    } finally {
      if (mounted) setState(() => _personalBusy = false);
    }
  }

  Future<void> _playCinema(Map<String, Object?> local, {int startMs = 0}) async {
    if (_cinemaBusy || !Platform.isMacOS) return;
    setState(() { _cinemaBusy = true; _cinemaError = null; });
    try {
      final result = await presentMediaPlayback(context: context, transport: widget.transport,
        itemId: local['id'] as String, options: playbackOptions('direct_play'),
        session: widget.session, unlock: widget.unlock, title: catalogueTitle(local),
        language: widget.language, startMs: startMs);
      if (!mounted) return;
      if (result['status'] != 200) {
        setState(() => _cinemaError = _label('Original playback unavailable. Check playback settings or access rights.',
          'Lecture originale indisponible. Vérifiez les réglages de lecture ou les droits d’accès.'));
      }
    } catch (_) {
      if (mounted) setState(() => _cinemaError = _label('Unable to open player.', 'Impossible d’ouvrir le lecteur.'));
    } finally {
      if (mounted) setState(() {
        _cinemaBusy = false;
        _cinemaLocal = _resolveLocalMovie(widget.detailItem!);
      });
    }
  }

  Future<void> _cinemaSettings(Map<String, Object?> local) async {
    if (_cinemaBusy) return;
    setState(() => _cinemaBusy = true);
    var playing = false;
    try {
      await showDialog<void>(context: context, barrierDismissible: false,
        builder: (context) => StatefulBuilder(builder: (context, update) => PopScope(
          canPop: !playing, child: AlertDialog(
            title: Text(_label('Playback settings', 'Réglages de lecture')),
            content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min, children: [
                MediaPlayback(transport: widget.transport, session: widget.session,
                  unlock: widget.unlock, itemId: local['id'] as String, title: catalogueTitle(local),
                  language: widget.language, allowed: true,
                  onBusyChanged: (value) => update(() => playing = value)),
                MediaProbe(transport: widget.transport, session: widget.session,
                  unlock: widget.unlock, itemId: local['id'] as String, language: widget.language),
              ],
            ))),
            actions: [TextButton(onPressed: playing ? null : () => Navigator.pop(context),
              child: Text(_label('Close', 'Fermer')))],
          ))));
    } finally {
      if (mounted) setState(() {
        _cinemaBusy = false;
        _cinemaLocal = _resolveLocalMovie(widget.detailItem!);
      });
    }
  }

  Future<void> _requestAcquisition(Map<Object?, Object?> item) async {
    if (_acquisitionBusy || _acquisitionSubmitted) return;
    final id = item['tmdb_id'];
    final kind = item['kind'] ?? widget.kind;
    if (id is! int || id <= 0 || !const ['movie', 'series'].contains(kind)) return;
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(_label('Request content', 'Demander le contenu')),
      content: Text(_label(
        'Send this title to your configured acquisition service and start a search from authorized sources? Only continue if you have the right to obtain this content.',
        'Envoyer ce titre au service d’acquisition configuré et lancer une recherche auprès de sources autorisées ? Continuez uniquement si vous avez le droit d’obtenir ce contenu.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_label('Cancel', 'Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(_label('Confirm request', 'Confirmer la demande'))),
      ],
    ));
    if (confirmed != true || !mounted || _acquisitionBusy) return;
    setState(() { _acquisitionBusy = true; _cinemaError = null; });
    try {
      final result = await widget.transport.request('POST',
        '/api/v1/acquisition/'+kind.toString()+'/'+id.toString(),
        session: widget.session, unlock: widget.unlock,
        body: jsonEncode({'authorized': true}));
      if (!mounted) return;
      final data = result['body'];
      final status = result['status'];
      if ((status == 200 || status == 201) && data is Map) {
        final message = switch (data['status']) {
          'submitted' => _label('Request accepted by the acquisition service. Download completion is not yet confirmed.',
            'Demande acceptée par le service d’acquisition. Le téléchargement n’est pas encore confirmé.'),
          'already_managed' => _label('This title is already managed by the acquisition service.',
            'Ce titre est déjà géré par le service d’acquisition.'),
          'already_available' => _label('This title is already available in your library.',
            'Ce titre est déjà disponible dans votre bibliothèque.'),
          _ => null,
        };
        setState(() {
          _acquisitionMessage = message;
          _acquisitionSubmitted = message != null;
          if (message == null) _cinemaError = _label('Unconfirmed request result.', 'Résultat de la demande non confirmé.');
          if (data['status'] == 'already_available') _cinemaLocal = _resolveLocalMovie(item);
        });
      } else {
        final problem = data is Map<Object?, Object?> ? data['title'] : null;
        setState(() => _cinemaError = switch (problem) {
          'Acquisition root mismatch' => _label('No service root matches an enabled library. Check the storage mapping.', 'Aucun dossier racine du service ne correspond à une bibliothèque active. Vérifiez les montages de stockage.'),
          'Acquisition profile unavailable' => _label('No compatible quality and language profile is available.', 'Aucun profil qualité et langue compatible n’est disponible.'),
          'Acquisition profile creation unconfirmed' => _label('Dedicated language profile creation was not confirmed. Check the integration before retrying.', 'La création du profil de langue dédié n’a pas été confirmée. Vérifiez l’intégration avant de réessayer.'),
          _ => status == 409
            ? _label('No matching library folder or compatible quality/language profile. Check Downloads settings.', 'Aucun dossier de bibliothèque correspondant ou profil qualité/langue compatible. Vérifiez les réglages Téléchargements.')
            : _label('Request not confirmed. Check the service and its existing titles before retrying.', 'Demande non confirmée. Vérifiez le service et ses titres existants avant de réessayer.'),
        });
      }
    } catch (_) {
      if (mounted) setState(() => _cinemaError = _label('Request outcome unknown.', 'Résultat de la demande inconnu.'));
    } finally {
      if (mounted) {
        setState(() => _acquisitionBusy = false);
        if (_acquisitionSubmitted) unawaited(_refreshAcquisition(item));
      }
    }
  }

  Future<void> _refreshAcquisition(Map<Object?, Object?> item, {bool automatic = false}) async {
    if (!mounted || _acquisitionBusy || _indexingAcquisition || (automatic && !_trackingEnabled)) return;
    final id = item['tmdb_id'];
    final kind = item['kind'] ?? widget.kind;
    if (id is! int || id <= 0 || !const ['movie', 'series'].contains(kind)) return;
    setState(() {
      _acquisitionBusy = true;
      if (!automatic) _cinemaError = null;
    });
    try {
      final result = await widget.transport.request('GET',
        '/api/v1/acquisition/$kind/$id',
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final data = result['body'];
      if (result['status'] != 200 || data is! Map) {
        setState(() {
          _trackingStale = true;
          if (result['status'] == 401 || result['status'] == 403) {
            _acquisitionTimer?.cancel();
            _trackingEnabled = false;
            _tracking = null;
            _acquisitionMessage = null;
          }
        });
        return;
      }
      final status = data['status'];
      final stage = data['stage'];
      final message = switch (stage) {
        'searching' => _label('Search in progress', 'Recherche en cours'),
        'waiting' => _label('Waiting for a compatible release or a search', 'En attente d’une version compatible ou d’une recherche'),
        'queued' => _label('Queued for download', 'En file d’attente'),
        'downloading' => _label('Downloading', 'Téléchargement en cours'),
        'paused' => _label('Download paused', 'Téléchargement en pause'),
        'importing' => _label('Waiting for import or importing', 'Importation en attente ou en cours'),
        'import_blocked' => _label('Import blocked by the service', 'Importation bloquée par le service'),
        'failed' => _label('Download failed', 'Échec du téléchargement'),
        'attention' => _label('The download service reports a warning', 'Le service de téléchargement signale un avertissement'),
        'queue_unknown' => _label('Transfer registered; state unknown', 'Transfert enregistré ; état inconnu'),
        'tracking_unavailable' => _label('Title managed; transfer status unavailable', 'Titre géré ; suivi du transfert indisponible'),
        _ => switch (status) {
          'not_managed' => null,
          'already_managed' => _label('Managed by the acquisition service', 'Titre géré par le service d’acquisition'),
          'file_present' => _label('Media files reported by the service; library indexing required', 'Fichiers signalés par le service ; indexation de la bibliothèque nécessaire'),
          'already_available' => _label('Available in your library', 'Disponible dans votre bibliothèque'),
          _ => _label('Unknown acquisition status', 'État d’acquisition inconnu'),
        },
      };
      setState(() {
        _tracking = Map<Object?, Object?>.from(data);
        _trackingStale = false;
        _acquisitionMessage = message;
        if (const ['already_managed', 'file_present', 'already_available'].contains(status)) {
          _acquisitionSubmitted = true;
        } else if (status == 'not_managed') {
          _acquisitionSubmitted = false;
        }
        if (status == 'already_available') _cinemaLocal = _resolveLocalMovie(item);
      });
    } catch (_) {
      if (mounted) setState(() => _trackingStale = true);
    } finally {
      if (mounted) setState(() => _acquisitionBusy = false);
    }
  }

  String _transferBytes(num bytes) {
    if (bytes >= 1073741824) return '${(bytes / 1073741824).toStringAsFixed(1)} Gio';
    return '${(bytes / 1048576).toStringAsFixed(1)} Mio';
  }

  Future<void> _indexAcquisition() async {
    if (_indexingAcquisition || _acquisitionBusy) return;
    final item = widget.detailItem;
    if (item == null || _tracking?['status'] != 'file_present') return;
    setState(() { _indexingAcquisition = true; _indexingMessage = null; });
    try {
      final result = await widget.transport.request('GET', '/api/v1/admin/libraries',
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final data = result['body'];
      final type = item['kind'] == 'series' ? 'series' : 'movies';
      final libraries = result['status'] == 200 && data is List
        ? data.whereType<Map<Object?, Object?>>().where((row) =>
            row['enabled'] == true && row['is_restricted'] != true &&
            row['media_type'] == type && row['id'] is String).toList()
        : <Map<Object?, Object?>>[];
      if (libraries.isEmpty) {
        setState(() => _indexingMessage = _label('No accessible matching library to index.', 'Aucune bibliothèque correspondante accessible à indexer.'));
        return;
      }
      String? id;
      if (libraries.length == 1) {
        id = libraries.single['id'] as String;
      } else {
        id = await showDialog<String>(context: context, builder: (context) => SimpleDialog(
          title: Text(_label('Choose a library to index', 'Choisir une bibliothèque à indexer')),
          children: [for (final row in libraries) SimpleDialogOption(
            onPressed: () => Navigator.pop(context, row['id'] as String),
            child: Text(row['name']?.toString() ?? ''))],
        ));
      }
      if (!mounted || id == null) return;
      final tmdb = item['tmdb_id'];
      final scanPath = Uri(path: '/api/v1/admin/libraries/${Uri.encodeComponent(id)}/scan',
        queryParameters: {'language': widget.language,
          if (type == 'movies' && tmdb is int && tmdb > 0) 'acquisition_tmdb_id': '$tmdb'}).toString();
      final scan = await widget.transport.request('POST', scanPath,
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final report = scan['body'];
      final local = await _resolveLocalMovie(item);
      if (!mounted) return;
      setState(() {
        _cinemaLocal = Future.value(local);
        if (scan['status'] != 200 || report is! Map<Object?, Object?>) {
          _indexingMessage = _label('Indexing not confirmed. Try again from Libraries.', 'Indexation non confirmée. Réessayez depuis Bibliothèques.');
        } else if (local != null) {
          _indexingMessage = _label('Movie available in your library.', 'Film disponible dans votre bibliothèque.');
        } else {
          final errors = report['errors'] is int ? report['errors'] as int : 0;
          final reason = switch (report['acquisition_reconciliation']) {
            'path_not_indexed' => _label('Radarr’s file path does not match an indexed file. Check the library folder and shared storage mounts.', 'Le chemin du fichier Radarr ne correspond à aucun fichier indexé. Vérifiez le dossier de la bibliothèque et les montages de stockage.'),
            'existing_association' || 'association_not_changed' => _label('Existing or manually excluded TMDB association preserved. Check metadata in Libraries.', 'Association TMDB existante ou exclue manuellement conservée. Vérifiez les métadonnées dans Bibliothèques.'),
            'ambiguous' => _label('Multiple matching items; check the library.', 'Plusieurs éléments correspondent ; vérifiez la bibliothèque.'),
            'file_unconfirmed' => _label('Radarr no longer confirms an imported file.', 'Radarr ne confirme plus la présence du fichier importé.'),
            _ => _label('No playable local movie confirmed after indexing.', 'Aucun film local lisible confirmé après indexation.'),
          };
          _indexingMessage = errors > 0
            ? '$reason ${_label("Scan errors", "Erreurs d’indexation")} : $errors.'
            : reason;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _indexingMessage = _label('Indexing unavailable.', 'Indexation indisponible.'));
    } finally {
      if (mounted) {
        setState(() => _indexingAcquisition = false);
        unawaited(_refreshAcquisition(item));
      }
    }
  }

  Widget _trackingPanel() {
    final row = _tracking;
    final progress = row?['progress'];
    final size = row?['size_bytes'];
    final remaining = row?['remaining_bytes'];
    final eta = row?['eta_seconds'];
    final speed = row?['estimated_speed_bytes'];
    final episodes = row?['episodes_with_files'];
    final warning = switch (row?['warning_code']) {
      'client_unavailable' => _label('Download client unavailable.', 'Client de téléchargement indisponible.'),
      'storage_full' => _label('Insufficient free storage space reported.', 'Espace disque insuffisant signalé.'),
      'storage_permission' => _label('Storage access denied.', 'Accès au stockage refusé.'),
      'storage_or_import_path' => _label('Storage path inaccessible or no eligible file to import.', 'Chemin de stockage inaccessible ou aucun fichier importable.'),
      'transfer_stalled' => _label('Transfer stalled or no peers reported.', 'Transfert bloqué ou absence de pairs signalée.'),
      'unknown' => _label('The service did not provide a recognized cause.', 'Le service ne fournit pas de cause identifiable.'),
      _ => null,
    };
    final facts = <String>[];
    if (size is num && remaining is num && size >= remaining && remaining >= 0) {
      facts.add('${_transferBytes(size - remaining)} / ${_transferBytes(size)}');
    }
    if (speed is num && speed.isFinite && speed > 0) {
      final rate = speed < 1048576
        ? '${(speed / 1024).toStringAsFixed(1)} ${_label("KiB", "Kio")}/s'
        : '${_transferBytes(speed)}/s';
      facts.add('≈ $rate');
    }
    if (eta is num && eta.isFinite && eta > 0 && eta <= 7 * 86400) {
      final minutes = (eta / 60).ceil();
      if (minutes >= 60) {
        final hours = minutes ~/ 60;
        final remainder = minutes % 60;
        facts.add(_label('${hours}h ${remainder}m remaining', '${hours} h ${remainder} min restantes'));
      } else {
        facts.add(_label('$minutes min remaining', '$minutes min restantes'));
      }
    } else if (row?['stage'] == 'downloading') {
      facts.add(_label('Remaining time unknown', 'Temps restant indéterminé'));
    }
    if (episodes is int && episodes > 0) {
      facts.add(_label('$episodes episodes with files', '$episodes épisodes avec fichiers'));
    }
    return Card(child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(row?['status'] == 'already_available' ? Icons.check_circle_outline : Icons.download_outlined),
          const SizedBox(width: 8),
          Flexible(child: Text(_acquisitionMessage ?? _label('Tracking unavailable', 'Suivi indisponible'),
            style: Theme.of(context).textTheme.titleSmall)),
        ]),
        if (progress is num && progress >= 0 && progress <= 1) ...[
          const SizedBox(height: 10),
          LinearProgressIndicator(value: progress.toDouble()),
          const SizedBox(height: 4),
          Text('${(progress * 100).toStringAsFixed(progress > 0 && progress < 0.01 ? 2 : 0)} %'),
        ],
        if (warning != null)
          Text(warning, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        if (facts.isNotEmpty) Text(facts.join(' · ')),
        if (row?['status'] == 'file_present' && row?['stage'] == 'file_present')
          OutlinedButton.icon(
            onPressed: _indexingAcquisition || _acquisitionBusy || _trackingStale ? null : _indexAcquisition,
            icon: const Icon(Icons.video_library_outlined),
            label: Text(_label('Index library', 'Indexer la bibliothèque'))),
        if (_indexingAcquisition) const LinearProgressIndicator(),
        if (_indexingMessage != null) Text(_indexingMessage!),
        if (_trackingStale)
          Text(_label('Last update unavailable; displayed values may be stale.', 'Dernière actualisation indisponible ; les valeurs affichées peuvent être anciennes.')),
        if (_trackingEnabled && row?['status'] != 'already_available')
          Text(row?['stage'] == 'downloading' && !_trackingStale
            ? _label('Automatic refresh every 3 seconds.', 'Actualisation automatique toutes les 3 secondes.')
            : _label('Automatic refresh every 15 seconds while this page is open.', 'Actualisation automatique toutes les 15 secondes sur cette fiche.'),
            style: Theme.of(context).textTheme.bodySmall),
      ]),
    ));
  }

  Widget _cinemaActions(Map<Object?, Object?> item, Map<Object?, Object?> details) => FutureBuilder<Map<String, Object?>?>(
    future: _cinemaLocal, builder: (context, snapshot) {
      final local = snapshot.data;
      final ready = snapshot.connectionState == ConnectionState.done;
      final canPlay = local != null && ready && Platform.isMacOS && !_cinemaBusy && !_personalBusy;
      final externalFlags = _isSavedMovie(item);
      final personal = externalFlags ? _movieFlags : local;
      final flagsReady = personal != null && personal['favorite'] is bool && personal['watchlist'] is bool;
      final progressReady = local != null && local['watched'] is bool;
      final canChange = ready && !_personalBusy && !_cinemaBusy;
      final resume = local?['resume_ms'];
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: MediaDesign.space3, runSpacing: MediaDesign.space3, children: [
          MediaAction(label: _label('Watch', 'Regarder'), icon: Icons.play_arrow, primary: true,
            state: canPlay ? MediaActionState.available : MediaActionState.notImplemented,
            onPressed: canPlay ? () => _playCinema(local) : null),
          MediaAction(label: _label('Resume', 'Reprendre'), icon: Icons.play_circle_outline,
            state: canPlay && resume is int ? MediaActionState.available : MediaActionState.notImplemented,
            onPressed: canPlay && resume is int ? () => _playCinema(local, startMs: resume) : null),
          if (local != null) OutlinedButton.icon(
            onPressed: canPlay ? () => _cinemaSettings(local) : null,
            icon: const Icon(Icons.tune), label: Text(_label('Playback settings', 'Réglages de lecture'))),
          MediaAction(label: details['trailer_language'] is String &&
              (details['trailer_language'] as String).isNotEmpty &&
              details['trailer_language'] != widget.language
                ? "${_label('Trailer', 'Bande-annonce')} (${(details['trailer_language'] as String).toUpperCase()})"
                : _label('Trailer', 'Bande-annonce'), icon: Icons.movie_outlined,
            state: Platform.isMacOS && details['trailer_key'] is String &&
              RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(details['trailer_key'] as String)
              ? MediaActionState.available : MediaActionState.notImplemented,
            onPressed: () async {
              try {
                if (await widget.transport.openTrailer(details['trailer_key'] as String, language: widget.language)) return;
              } catch (_) {}
              if (mounted) setState(() => _cinemaError = _label('Unable to open the in-app trailer player.', 'Impossible d’ouvrir le lecteur de bande-annonce intégré.'));
            }),
          MediaAction(label: _label('Request title', 'Demander le contenu'), icon: Icons.playlist_add,
            state: snapshot.connectionState == ConnectionState.done && local == null &&
              details['can_request'] == true && !_acquisitionBusy && !_acquisitionSubmitted
                ? MediaActionState.available : MediaActionState.notImplemented,
            onPressed: () => _requestAcquisition(item)),
          if (local == null && details['can_request'] == true) OutlinedButton.icon(
            onPressed: _acquisitionBusy ? null : () => _refreshAcquisition(item),
            icon: const Icon(Icons.refresh), label: Text(_label('Request status', 'Suivi de la demande'))),
          MediaAction(label: personal?['watchlist'] == true ? _label('In my list', 'Dans ma liste') : _label('My list', 'Ma liste'),
            icon: personal?['watchlist'] == true ? Icons.bookmark : Icons.bookmark_border,
            state: flagsReady && canChange ? MediaActionState.available : MediaActionState.unavailable,
            onPressed: flagsReady && canChange ? () => externalFlags ? _toggleMovieFlag(item, 'watchlist') : _updateCinemaPersonal(local!, 'watchlist') : null),
          MediaAction(label: personal?['favorite'] == true ? _label('Favorited', 'En favoris') : _label('Favorites', 'Favoris'),
            icon: personal?['favorite'] == true ? Icons.favorite : Icons.favorite_border,
            state: flagsReady && canChange ? MediaActionState.available : MediaActionState.unavailable,
            onPressed: flagsReady && canChange ? () => externalFlags ? _toggleMovieFlag(item, 'favorite') : _updateCinemaPersonal(local!, 'favorite') : null),
          MediaAction(label: local?['watched'] == true ? _label('Mark unwatched', 'Marquer comme non regardé') : _label('Mark watched', 'Marquer comme regardé'),
            icon: local?['watched'] == true ? Icons.check_circle : Icons.check,
            state: progressReady && canChange ? MediaActionState.available : MediaActionState.unavailable,
            onPressed: progressReady && canChange ? () => _updateCinemaPersonal(local, 'watched') : null),
          if (local != null && resume is int)
            MediaAction(label: _label('Remove from continue watching', 'Retirer de « À reprendre »'),
              icon: Icons.remove_circle_outline, state: canChange ? MediaActionState.available : MediaActionState.unavailable,
              onPressed: canChange ? () => _updateCinemaPersonal(local, 'clear_resume') : null),
          MediaAction(label: _label('Download', 'Télécharger'), icon: Icons.download_outlined, state: MediaActionState.notImplemented),
          MediaAction(label: 'Collection', icon: Icons.collections_bookmark_outlined,
            state: details['collection_id'] is int && (details['collection_id'] as int) > 0 ? MediaActionState.available : MediaActionState.unavailable,
            onPressed: () => _showCollection(details)),
        ]),
        const SizedBox(height: MediaDesign.space3),
        if (snapshot.connectionState != ConnectionState.done || _cinemaBusy)
          const LinearProgressIndicator()
        else if (local != null)
          Text(_label('Available in your library · Original quality', 'Disponible dans votre bibliothèque · Qualité originale'))
        else
          Text(_label('No playable local copy available.', 'Aucune copie locale accessible à la lecture.')),
        if (_personalBusy || _acquisitionBusy) const LinearProgressIndicator(),
        if (_personalError != null) Text(_personalError!),
        if (local != null) MediaProbe(key: ValueKey(local['id']), transport: widget.transport,
          session: widget.session, unlock: widget.unlock, itemId: local['id'] as String,
          language: widget.language, autoLoad: true, compact: true),
        if (_acquisitionMessage != null || _trackingStale) _trackingPanel(),
        if (_cinemaError != null) Text(_cinemaError!),
      ]);
    });

  Widget _detailPage(Map<Object?, Object?> item) {
    final theme = Theme.of(context);
    return Scaffold(
          body: FutureBuilder<Map<Object?, Object?>>(
            future: _cinemaDetails,
            builder: (context, snapshot) {
              final data = snapshot.data ?? <Object?, Object?>{};
              final runtime = data['runtime'];
              final genres = data['genres'];
              return CustomScrollView(slivers: [
                SliverToBoxAdapter(child: LayoutBuilder(builder: (context, constraints) {
                  final wide = constraints.maxWidth >= MediaDesign.desktop;
                  final inset = wide ? MediaDesign.space7 : MediaDesign.space6;
                  final windowHeight = MediaQuery.sizeOf(context).height;
                  final minHeight = wide ? (windowHeight * .48).clamp(320.0, 620.0).toDouble()
                    : MediaDesign.homeHero(constraints.maxWidth, windowHeight);
                  final overview = _detailText(data['overview']).isNotEmpty
                    ? _detailText(data['overview']) : _detailText(item['overview']);
                  return Stack(children: [
                    Positioned.fill(child: _art(data['backdrop_id'] ?? item['backdrop_id'], backdrop: true)),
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
                          ? (constraints.maxWidth * .66).clamp(360.0, 1200.0).toDouble()
                          : double.infinity),
                        child: Column(mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(item['title']?.toString() ?? '',
                              maxLines: 3, overflow: TextOverflow.ellipsis,
                              style: (wide ? theme.textTheme.displayMedium : theme.textTheme.headlineMedium)
                                ?.copyWith(fontWeight: FontWeight.w800)),
                            const SizedBox(height: MediaDesign.space4),
                            Wrap(spacing: MediaDesign.space4, runSpacing: MediaDesign.space2, children: [
                              Text(_metadata({...item, if (data['rating'] is num) 'rating': data['rating']})),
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
                    _cinemaActions(item, data),
                    const SizedBox(height: MediaDesign.space6),
                    SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(
                      children: [
                        for (final tab in [(0, _label('About', 'À propos')), (1, _label('Cast', 'Distribution')), (2, _label('Crew', 'Équipe technique')), (3, _label('Similar titles', 'Contenus similaires'))])
                          InkWell(onTap: () => setState(() => _detailTab = tab.$1),
                            child: AnimatedContainer(
                              duration: MediaDesign.motion(context), curve: Curves.easeOutCubic,
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                              decoration: BoxDecoration(border: Border(bottom: BorderSide(
                                color: _detailTab == tab.$1 ? theme.colorScheme.primary : Colors.transparent,
                                width: 3))),
                              child: Text(tab.$2, style: theme.textTheme.titleSmall),
                            )),
                      ],
                    )),
                    const Divider(height: 1),
                    const SizedBox(height: MediaDesign.space5),
                    AnimatedSwitcher(
                      duration: MediaDesign.motion(context),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.topLeft,
                        children: [...previous, if (current != null) current],
                      ),
                      child: SizedBox(key: ValueKey(_detailTab), width: double.infinity,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          if (_detailTab == 0) ...[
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
                          else if (_detailTab == 0) _aboutDetails(data, item)
                          else if (_detailTab == 1) _castShelf(_detailRows(data['cast']))
                          else if (_detailTab == 2) _crewDetails(data)
                          else ...[
                            _relatedShelf(_label('Similar titles', 'Contenus similaires'), _detailRows(data['similar'])),
                            _relatedShelf(_label('Recommendations', 'Recommandations'), _detailRows(data['recommendations'])),
                            if (_detailRows(data['similar']).isEmpty && _detailRows(data['recommendations']).isEmpty)
                              Text(_label('No related titles available.', 'Aucun contenu similaire disponible.')),
                          ],
                        ]),
                      ),
                    ),
                  ]),
                )),
              ]);
            },
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.detailItem != null) return _detailPage(widget.detailItem!);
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
        if (widget.afterHero != null) widget.afterHero!,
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
          LayoutBuilder(builder: (context, constraints) {
            final width = MediaDesign.adaptivePosterWidth(constraints.maxWidth);
            final height = width * 1.5 + MediaQuery.textScalerOf(context).scale(64);
            return SizedBox(height: height, child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 14),
              itemBuilder: (_, index) => SizedBox(width: width, child: _poster(_items[index])),
            ));
          })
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
      ],
    );
  }
}
