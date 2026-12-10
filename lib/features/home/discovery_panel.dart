import 'dart:async';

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

  void _details(Map<Object?, Object?> item) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item['title']?.toString() ?? 'Media'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_metadata(item)),
              const SizedBox(height: 16),
              Text(item['overview']?.toString() ?? ''),
              const SizedBox(height: 16),
              const Text('Library availability and requests are not connected yet.'),
            ],
          )),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context),
            child: const Text('Close')),
        ],
      ),
    );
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
        for (final item in _items)
          Card(child: ListTile(
            leading: Icon(widget.kind == 'movie' ? Icons.movie_outlined : Icons.tv),
            title: Text(item['title']?.toString() ?? ''),
            subtitle: Text(_metadata(item)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _details(item),
          )),
        if (_page < _totalPages && _items.isNotEmpty)
          TextButton(onPressed: _busy ? null : () => _load(page: _page + 1),
            child: const Text('Load more')),
        const SizedBox(height: 12),
        const Text('This product uses the TMDB API but is not endorsed or certified by TMDB.'),
      ],
    );
  }
}
