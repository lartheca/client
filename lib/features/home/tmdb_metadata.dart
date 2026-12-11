import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../core/api/native_transport.dart';

Map<String, Object?>? associatedTMDB(Map<String, Object?> item) {
  final raw = item['tmdb'];
  if (raw is! Map || raw['id'] is! int || (raw['id'] as int) <= 0 ||
      raw['title'] is! String || (raw['title'] as String).isEmpty) return null;
  return Map<String, Object?>.from(raw);
}

String catalogueTitle(Map<String, Object?> item) =>
  associatedTMDB(item)?['title'] as String? ?? item['title']?.toString() ?? '';

/// Only use the existing server artwork proxy, never remote URLs or API keys.
class TMDBPoster extends StatefulWidget {
  const TMDBPoster({super.key, required this.transport, required this.session,
    required this.unlock, required this.artworkId, this.width = 92, this.height = 138});
  final NativeTransport transport;
  final String session;
  final String unlock;
  final Object? artworkId;
  final double width;
  final double height;
  @override
  State<TMDBPoster> createState() => _TMDBPosterState();
}

class _TMDBPosterState extends State<TMDBPoster> {
  late Future<Uint8List?> _image = _load();

  @override
  void didUpdateWidget(covariant TMDBPoster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artworkId != widget.artworkId || oldWidget.session != widget.session ||
        oldWidget.unlock != widget.unlock || oldWidget.transport != widget.transport) {
      _image = _load();
    }
  }

  Future<Uint8List?> _load() async {
    final id = widget.artworkId;
    if (id is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) return null;
    try {
      final result = await widget.transport.request('GET', '/api/v1/discovery/artwork/$id',
        session: widget.session, unlock: widget.unlock);
      final body = result['body'];
      if (result['status'] != 200 || body is! Map ||
          !const ['image/jpeg', 'image/png'].contains(body['media_type']) ||
          body['data'] is! String || (body['data'] as String).length > 699052) return null;
      final data = base64Decode(body['data'] as String);
      return data.isNotEmpty && data.length <= 512 * 1024 ? data : null;
    } catch (_) { return null; }
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: SizedBox(width: widget.width, height: widget.height, child: ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: FutureBuilder<Uint8List?>(future: _image, builder: (context, snapshot) =>
        snapshot.connectionState == ConnectionState.done && snapshot.data != null
          ? Image.memory(snapshot.data!, fit: BoxFit.cover, errorBuilder: (context, error, stackTrace) => const Icon(Icons.movie_outlined))
          : const Icon(Icons.movie_outlined)),
    )),
  );
}

class TMDBMetadataSummary extends StatelessWidget {
  const TMDBMetadataSummary({super.key, required this.item, required this.transport,
    required this.session, required this.unlock, required this.language});
  final Map<String, Object?> item;
  final NativeTransport transport;
  final String session;
  final String unlock;
  final String language;
  @override
  Widget build(BuildContext context) {
    final metadata = associatedTMDB(item);
    if (metadata == null) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TMDBPoster(transport: transport, session: session, unlock: unlock, artworkId: metadata['poster_id']),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(metadata['title'] as String, style: Theme.of(context).textTheme.titleMedium),
          Text([if (metadata['date'] is String && (metadata['date'] as String).isNotEmpty) metadata['date'],
            'TMDB #'+metadata['id'].toString()].join(' · ')),
          if (metadata['original_title'] is String && metadata['original_title'] != metadata['title'])
            Text(metadata['original_title'] as String),
          if (metadata['overview'] is String && (metadata['overview'] as String).isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(metadata['overview'] as String)),
          const SizedBox(height: 8),
          Text((language == 'fr' ? 'Titre local : ' : 'Local title: ')+(item['title']?.toString() ?? ''),
            style: Theme.of(context).textTheme.bodySmall),
        ])),
      ]));
  }
}

class TMDBAssociationDialog extends StatefulWidget {
  const TMDBAssociationDialog({super.key, required this.item, required this.transport,
    required this.session, required this.unlock, required this.language});
  final Map<String, Object?> item;
  final NativeTransport transport;
  final String session;
  final String unlock;
  final String language;
  @override
  State<TMDBAssociationDialog> createState() => _TMDBAssociationDialogState();
}

class _TMDBAssociationDialogState extends State<TMDBAssociationDialog> {
  late final _query = TextEditingController(text: (widget.item['title']?.toString() ?? '').characters.take(100).join());
  List<Map<String,Object?>> _results = [];
  Map<String,Object?>? _selection;
  bool _busy = false;
  bool _searched = false;
  String? _error;
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;
  String get _language => const ['fr','en','de','es','it','pt','nl','ja'].contains(widget.language)
    ? widget.language : 'en';
  String get _endpoint => '/api/v1/admin/media/'+Uri.encodeComponent(widget.item['id'] as String)+'/metadata/tmdb';
  @override
  void dispose() { _query.dispose(); super.dispose(); }

  String _failure(Object? status) => switch(status) {
    401 || 403 => _t('An authorized administrator profile is required.', 'Un profil administrateur autorisé est nécessaire.'),
    404 || 405 || 501 => _t('This association API is unavailable on the current server.', 'Cette API d’association est indisponible sur le serveur actuel.'),
    422 => _t('This TMDB result cannot be associated.', 'Ce résultat TMDB ne peut pas être associé.'),
    429 => _t('Provider busy. Retry later.', 'Fournisseur occupé. Réessayez ultérieurement.'),
    503 => _t('Check the TMDB provider configuration.', 'Vérifiez la configuration du fournisseur TMDB.'),
    _ => _t('Operation failed.', 'L’opération a échoué.'),
  };

  Future<void> _search() async {
    final query = _query.text.trim();
    if (_busy || query.isEmpty || query.characters.length > 100) return;
    setState(() { _busy = true; _searched = false; _results = []; _selection = null; _error = null; });
    try {
      final kind = widget.item['kind'] == 'series' ? 'series' : 'movie';
      final response = await widget.transport.request('GET',
        '/api/v1/discovery?kind=$kind&q='+Uri.encodeQueryComponent(query)+'&language='+_language,
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final body = response['body'];
      setState(() {
        if (response['status'] == 200 && body is Map && body['items'] is List) {
          _searched = true;
          _results = (body['items'] as List).whereType<Map<Object?, Object?>>().where((x) =>
            x['tmdb_id'] is int && (x['tmdb_id'] as int)>0 && x['kind']==kind && x['title'] is String)
            .take(20).map((x) => Map<String,Object?>.from(x)).toList();
        } else { _error = _failure(response['status']); }
      });
    } catch (_) {
      if (mounted) setState(() => _error = _failure(null));
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _save({int? id, bool remove = false}) async {
    if (_busy || (!remove && (id == null || id <= 0))) return;
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.transport.request(remove ? 'DELETE' : 'PUT', _endpoint,
        body: remove ? '' : jsonEncode({'tmdb_id':id,'language':_language}),
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      if (response['status'] == 204) {
        setState(() => _busy = false);
        Navigator.pop(context, true);
        return;
      }
      setState(() => _error = _failure(response['status']));
    } catch (_) {
      if (mounted) setState(() => _error = _failure(null));
    } finally { if (mounted && _busy) setState(() => _busy = false); }
  }

  Future<void> _remove() async {
    final confirm = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(_t('Remove TMDB association?', 'Dissocier de TMDB ?')),
      content: Text(_t('Files, local title and watch history are kept.', 'Les fichiers, le titre local et l’historique sont conservés.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context,false), child: Text(_t('Cancel','Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(context,true), child: Text(_t('Remove','Dissocier'))),
      ],
    ));
    if (mounted && confirm == true) await _save(remove:true);
  }

  @override
  Widget build(BuildContext context) {
    final current = associatedTMDB(widget.item);
    final selected = _selection;
    return PopScope(canPop: !_busy, child: AlertDialog(
      title: Text(_t('Identify media with TMDB','Identifier avec TMDB')),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text((_t('Local title: ','Titre local : '))+(widget.item['title']?.toString() ?? '')),
          if (current != null) ...[
            Text(_t('Current association: ','Association actuelle : ')+current['title'].toString()+' (#'+current['id'].toString()+')'),
            Wrap(spacing:8, children:[
              TextButton.icon(onPressed: _busy ? null : () => _save(id:current['id'] as int),
                icon: const Icon(Icons.refresh), label: Text(_t('Refresh metadata','Actualiser les métadonnées'))),
              TextButton.icon(onPressed: _busy ? null : _remove,
                icon: const Icon(Icons.link_off), label: Text(_t('Remove association','Dissocier'))),
            ]),
          ],
          const SizedBox(height: 12),
          TextField(controller:_query, maxLength:100, enabled:!_busy,
            onSubmitted: (_) => _search(), decoration:InputDecoration(labelText:_t('Search title','Rechercher un titre'))),
          OutlinedButton.icon(onPressed:_busy ? null : _search, icon:const Icon(Icons.search),
            label:Text(_t('Search TMDB','Rechercher dans TMDB'))),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Padding(padding:const EdgeInsets.all(8), child:Text(_error!)),
          if (_searched && _results.isEmpty) Text(_t('No matching result.','Aucun résultat correspondant.')),
          for (final item in _results)
            ListTile(enabled:!_busy, contentPadding:EdgeInsets.zero,
              leading:Icon(identical(selected,item) ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title:Text(item['title'].toString()),
              subtitle:Text([if (item['date'] is String) item['date'],'TMDB #'+item['tmdb_id'].toString()].join(' · ')),
              onTap:() => setState(() => _selection=item)),
          if (selected != null) ...[
            const Divider(),
            Row(crossAxisAlignment:CrossAxisAlignment.start, children:[
              TMDBPoster(transport:widget.transport,session:widget.session,unlock:widget.unlock,artworkId:selected['poster_id']),
              const SizedBox(width:12),
              Expanded(child:Text(selected['overview']?.toString() ?? '')),
            ]),
          ],
          const SizedBox(height: 12),
          Text(_t('Only the association changes; the original file and local title are preserved.',
            'Seule l’association change ; le fichier et le titre local sont conservés.')),
        ],
      ))),
      actions:[
        TextButton(onPressed:_busy ? null : () => Navigator.pop(context,false), child:Text(_t('Close','Fermer'))),
        FilledButton(onPressed:_busy || selected==null ? null : () => _save(id:selected['tmdb_id'] as int),
          child:Text(_t('Associate','Associer'))),
      ],
    ));
  }
}
