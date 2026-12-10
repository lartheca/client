import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';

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
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String kind;
  final String language;
  final ScrollController? scrollController;
  final bool showHero;

  @override
  State<DiscoveryPanel> createState() => _DiscoveryPanelState();
}

class _DiscoveryPanelState extends State<DiscoveryPanel> {
  final _search = TextEditingController();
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
  bool get _shelfMode => widget.showHero && !_browseAll && _query.isEmpty;

  @override
  void initState() {
    super.initState();
    widget.scrollController?.addListener(_maybeLoadMore);
    _load();
  }

  @override
  void dispose() {
    widget.scrollController?.removeListener(_maybeLoadMore);
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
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
            401 => 'Your session expired. Sign in again.',
            403 => 'Discovery is unavailable for this profile or the profile unlock expired.',
            429 => 'Too many requests. Please retry.',
            503 => 'TMDB unavailable. Ask your administrator to check the provider.',
            _ => 'Discovery failed (HTTP ${response['status'] ?? 'unavailable'}).',
          };
        }
      });
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _error = 'Unable to reach the server.');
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
      final wide = constraints.maxWidth >= 700;
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: wide ? (constraints.maxWidth * .42).clamp(340, 540).toDouble() : 360,
          child: Stack(fit: StackFit.expand, children: [
            _art(item['backdrop_id'], backdrop: true),
            const DecoratedBox(decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [Colors.black, Color(0xB3000000), Color(0x00000000)],
                stops: [0, .35, 1]),
            )),
            const DecoratedBox(decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Color(0xCC000000), Colors.transparent],
                stops: [0, .65]),
            )),
            Positioned(left: 30, right: 30, bottom: 52,
              child: Align(alignment: Alignment.centerLeft, child: SizedBox(
                width: wide ? constraints.maxWidth * .46 : constraints.maxWidth - 60,
                child: Column(mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('FEATURED', style: TextStyle(color: Colors.white70,
                      letterSpacing: 2, fontSize: 11, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 10),
                    Text(item['title']?.toString() ?? '', maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: (wide ? theme.textTheme.displaySmall : theme.textTheme.headlineSmall)
                        ?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    Text(_metadata(item), style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 12),
                    Text(item['overview']?.toString() ?? '', maxLines: wide ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, height: 1.4)),
                    const SizedBox(height: 18),
                    FilledButton.icon(onPressed: () => _details(item),
                      icon: const Icon(Icons.info_outline),
                      label: const Text('View details')),
                  ]),
              ))),
            if (count > 1) Positioned(right: 12, top: 12, child: Row(children: [
              IconButton(tooltip: 'Previous featured title',
                color: Colors.white, onPressed: () => setState(() {
                  _featuredIndex = (_featuredIndex + count - 1) % count;
                }), icon: const Icon(Icons.chevron_left)),
              IconButton(tooltip: 'Next featured title',
                color: Colors.white, onPressed: () => setState(() {
                  _featuredIndex = (_featuredIndex + 1) % count;
                }), icon: const Icon(Icons.chevron_right)),
            ])),
            Positioned(bottom: 14, left: 0, right: 0,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var index = 0; index < count; index++)
                  Padding(padding: const EdgeInsets.all(4), child: InkWell(
                    onTap: () => setState(() => _featuredIndex = index),
                    child: Container(width: index == _featuredIndex ? 18 : 6,
                      height: 6, decoration: BoxDecoration(
                        color: index == _featuredIndex ? Colors.white : Colors.white38,
                        borderRadius: BorderRadius.circular(4))),
                  )),
              ])),
          ]),
        ),
      );
    });
  }

  Widget _poster(Map<Object?, Object?> item) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _details(item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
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
      Text('Cast', style: theme.textTheme.headlineSmall),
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
              ClipRRect(borderRadius: BorderRadius.circular(12),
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

  Widget _enrichedDetails(Map<Object?, Object?> data) {
    final theme = Theme.of(context);
    final genres = data['genres'];
    final studios = data['studios'];
    final crew = _detailRows(data['crew']);
    final original = _detailText(data['original_title']);
    final collection = _detailText(data['collection']);
    final tagline = _detailText(data['tagline']);
    final runtime = data['runtime'];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (tagline.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(tagline, style: theme.textTheme.titleMedium?.copyWith(fontStyle: FontStyle.italic)),
      ],
      const SizedBox(height: 16),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (runtime is int && runtime > 0) Chip(label: Text(_duration(runtime))),
        if (genres is List)
          for (final genre in genres.whereType<String>()) Chip(label: Text(genre)),
      ]),
      if (original.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text('Original title: $original'),
      ],
      if (studios is List && studios.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Production: ${studios.whereType<String>().join(' · ')}'),
      ],
      if (collection.isNotEmpty) ...[
        const SizedBox(height: 24),
        Text('Collection', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(collection, style: theme.textTheme.titleMedium),
      ],
      _castShelf(_detailRows(data['cast'])),
      if (crew.isNotEmpty) ...[
        const SizedBox(height: 32),
        Text('Crew', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 12),
        Wrap(spacing: 24, runSpacing: 16, children: [
          for (final person in crew)
            SizedBox(width: 200, child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_detailText(person['name']), style: theme.textTheme.titleSmall),
                Text(_detailText(person['role']), style: theme.textTheme.bodySmall),
              ],
            )),
        ]),
      ],
      _relatedShelf('Similar titles', _detailRows(data['similar'])),
      _relatedShelf('Recommendations', _detailRows(data['recommendations'])),
    ]);
  }

  void _details(Map<Object?, Object?> item) {
    final theme = Theme.of(context);
    final details = _fetchDetails(item);
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => Theme(
        data: theme,
        child: Scaffold(
          body: CustomScrollView(
            slivers: [
              SliverAppBar(
                pinned: true,
                expandedHeight: 420,
                backgroundColor: theme.colorScheme.surface,
                foregroundColor: Colors.white,
                flexibleSpace: FlexibleSpaceBar(
                  background: Stack(fit: StackFit.expand, children: [
                    _art(item['backdrop_id'], backdrop: true),
                    DecoratedBox(decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black54, Colors.transparent,
                          theme.colorScheme.surface],
                        stops: const [0, 0.35, 1],
                      ),
                    )),
                  ]),
                ),
              ),
              SliverToBoxAdapter(child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item['title']?.toString() ?? '',
                      style: theme.textTheme.displaySmall?.copyWith(
                        fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    Text(_metadata(item), style: theme.textTheme.titleMedium),
                    const SizedBox(height: 24),
                    Text('About', style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 12),
                    Text(item['overview']?.toString() ?? '',
                      style: theme.textTheme.bodyLarge?.copyWith(height: 1.5)),
                    FutureBuilder<Map<Object?, Object?>>(
                      future: details,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Padding(padding: EdgeInsets.symmetric(vertical: 24),
                            child: LinearProgressIndicator());
                        }
                        if (snapshot.hasError || !snapshot.hasData) {
                          return const Padding(padding: EdgeInsets.symmetric(vertical: 24),
                            child: Text('Additional metadata is temporarily unavailable.'));
                        }
                        return _enrichedDetails(snapshot.data!);
                      },
                    ),
                    const SizedBox(height: 32),
                    const SizedBox(height: 24),
                  ],
                ),
              )),
            ],
          ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(child: Text(
            widget.kind == 'movie' ? 'Discover movies' : 'Discover series',
            style: theme.textTheme.titleLarge,
          )),
          IconButton(onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh), tooltip: 'Refresh discovery'),
        ]),
        const SizedBox(height: 12),
        TextField(
          controller: _search,
          maxLength: 100,
          onChanged: (_) {
            _generation++;
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 350), () {
              if (mounted) _load(search: true);
            });
          },
          textInputAction: TextInputAction.search,
          onSubmitted: (_) { _debounce?.cancel(); _load(search: true); },
          decoration: InputDecoration(
            labelText: 'Search TMDB',
            prefixIcon: const Icon(Icons.search),
            border: const OutlineInputBorder(),
            counterText: '',
            suffixIcon: IconButton(
              onPressed: () { _debounce?.cancel(); _load(search: true); },
              icon: const Icon(Icons.arrow_forward),
              tooltip: 'Search',
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) ...[
          Text(_error!),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: TextButton(
            onPressed: _busy ? null : () => _load(),
            child: const Text('Retry'),
          )),
        ],
        if (_shelfMode && _items.isNotEmpty) ...[
          _featured(_items[_featuredIndex.clamp(0, _items.length - 1).toInt()]),
          const SizedBox(height: 24),
        ],
        Row(children: [
          Expanded(child: Text(_query.isEmpty ? 'Popular now' : 'Search results',
            style: theme.textTheme.titleLarge)),
          if (widget.showHero && _query.isEmpty)
            TextButton(onPressed: () => setState(() => _browseAll = !_browseAll),
              child: Text(_browseAll ? 'Back to home' : 'View all')),
        ]),
        const SizedBox(height: 8),
        if (!_busy && _error == null && _items.isEmpty)
          const Text('No titles found.'),
        if (_shelfMode)
          SizedBox(height: 290, child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (_, index) => SizedBox(width: 148, child: _poster(_items[index])),
          ))
        else LayoutBuilder(builder: (context, constraints) {
          final columns = (constraints.maxWidth / 172).floor().clamp(2, 8).toInt();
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
            child: const Text('Load more')),
        const SizedBox(height: 12),
        const Text('This product uses the TMDB API but is not endorsed or certified by TMDB.'),
      ],
    );
  }
}
