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
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String kind;
  final String language;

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

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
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
      if (page == 1) _items = [];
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
          _items = page == 1 ? items : [..._items, ...items];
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

  void _details(Map<Object?, Object?> item) {
    final theme = Theme.of(context);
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
                    const SizedBox(height: 32),
                    Text('Metadata', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    const Text('This product uses the TMDB API but is not endorsed or certified by TMDB.'),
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
        Text(_query.isEmpty ? 'Popular now' : 'Search results',
          style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (!_busy && _error == null && _items.isEmpty)
          const Text('No titles found.'),
        LayoutBuilder(builder: (context, constraints) {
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
        if (_page < _totalPages && _items.isNotEmpty)
          TextButton(onPressed: _busy ? null : () => _load(page: _page + 1),
            child: const Text('Load more')),
        const SizedBox(height: 12),
        const Text('This product uses the TMDB API but is not endorsed or certified by TMDB.'),
      ],
    );
  }
}
