import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';
import '../../core/design/media_design.dart';
import 'media_upload_dialog.dart';
import 'media_probe.dart';
import 'media_playback.dart';
import 'tmdb_metadata.dart';
import 'discovery_panel.dart';

/// The library configuration is separate from the profile's visible catalogue.
class LibrariesPanel extends StatefulWidget {
  const LibrariesPanel({
    super.key,
    required this.transport,
    required this.session,
    required this.unlock,
    required this.language,
    this.admin = false,
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String language;
  final bool admin;

  @override
  State<LibrariesPanel> createState() => _LibrariesPanelState();
}

class _LibrariesPanelState extends State<LibrariesPanel> {
  static const _adminPath = '/api/v1/admin/libraries';
  static const _catalogPath = '/api/v1/libraries';
  List<Map<String, Object?>> _libraries = [];
  List<Map<String, Object?>> _items = [];
  final List<Map<String, Object?>> _parents = [];
  Map<String, Object?>? _selected;
  String? _cursor;
  String? _error;
  String? _catalogError;
  String? _message;
  Map<String, Object?>? _report;
  bool _loading = true;
  bool _reading = false;
  bool _mutating = false;
  bool _supported = false;
  int _catalogGeneration = 0;

  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;

  Future<Map<String, Object?>> _request(String method, String path,
      [Map<String, Object?>? body]) => widget.transport.request(
        method, path, session: widget.session, unlock: widget.unlock,
        body: body == null ? '' : jsonEncode(body),
      );

  List<Map<String, Object?>> _rows(Object? value) => value is List
      ? value.whereType<Map<Object?, Object?>>()
          .map((row) => Map<String, Object?>.from(row)).toList()
      : [];

  String _type(Object? type) => switch (type) {
    'private' => _t('Private', 'Privée'),
    'movies' || 'movie' => _t('Movies', 'Films'),
    'series' => _t('Series', 'Séries'),
    'season' => _t('Season', 'Saison'),
    'episode' => _t('Episode', 'Épisode'),
    'music' || 'artist' || 'album' || 'track' => _t('Music', 'Musique'),
    'books' || 'book' => _t('Books', 'Livres'),
    'comics' || 'comic' || 'comic_issue' => _t('Comics', 'BD et comics'),
    'manga' => 'Mangas',
    'audiobooks' || 'audiobook' || 'audiobook_chapter' => _t('Audiobooks', 'Livres audio'),
    _ => _t('Other', 'Autre'),
  };

  IconData _icon(Object? type) => switch (type) {
    'private' => Icons.lock_outline,
    'movies' || 'movie' => Icons.movie_outlined,
    'series' || 'season' || 'episode' => Icons.tv,
    'music' || 'artist' || 'album' || 'track' => Icons.music_note,
    'books' || 'book' => Icons.menu_book,
    'comics' || 'comic' || 'comic_issue' || 'manga' => Icons.auto_stories,
    'audiobooks' || 'audiobook' || 'audiobook_chapter' => Icons.headphones,
    _ => Icons.folder_outlined,
  };

  String _failure(Object? status) => switch (status) {
    400 => _t('Invalid configuration. Check the server paths and values.',
      'Configuration invalide. Vérifiez les chemins du serveur et les valeurs.'),
    401 || 403 => _t('Access denied. Unlock the authorized profile again.',
      'Accès refusé. Déverrouillez à nouveau le profil autorisé.'),
    404 || 405 || 501 => _t('This feature is unavailable on the current server.',
      'Cette fonctionnalité est indisponible sur le serveur actuel.'),
    409 => _t('Operation conflicts with another library, an ongoing task or existing content.',
      'Conflit avec une bibliothèque, une opération en cours ou du contenu existant.'),
    503 => _t('Server unavailable or scan interrupted. Some changes may already be saved.',
      'Serveur indisponible ou analyse interrompue. Certaines modifications peuvent être enregistrées.'),
    _ => _t('Operation failed. Refresh before retrying.', 'Opération échouée. Actualisez avant de réessayer.'),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LibrariesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session || oldWidget.unlock != widget.unlock ||
        oldWidget.admin != widget.admin) {
      _catalogGeneration++;
      _libraries = [];
      _selected = null;
      _items = [];
      _parents.clear();
      _cursor = null;
      _supported = false;
      _report = null;
      _message = null;
      _load();
    }
  }

  int _listGeneration = 0;

  Future<void> _load() async {
    final generation = ++_listGeneration;
    setState(() { _loading = true; _error = null; });
    try {
      final result = await _request('GET', widget.admin ? _adminPath : _catalogPath);
      if (!mounted || generation != _listGeneration) return;
      setState(() {
        _supported = result['status'] == 200 && result['body'] is List;
        if (_supported) {
          _libraries = _rows(result['body']);
          final id = _selected?['id'];
          _selected = id == null ? null : _libraries.where((l) => l['id'] == id).firstOrNull;
        } else {
          _libraries = [];
          _selected = null;
          _items = [];
          _parents.clear();
          _cursor = null;
          _catalogGeneration++;
          _reading = false;
          _error = _failure(result['status']);
        }
      });
    } catch (_) {
      if (mounted && generation == _listGeneration) setState(() {
        _supported = false;
        _libraries = [];
        _selected = null;
        _items = [];
        _parents.clear();
        _cursor = null;
        _catalogGeneration++;
        _reading = false;
        _error = _failure(null);
      });
    } finally {
      if (mounted && generation == _listGeneration) setState(() => _loading = false);
    }
  }

  void _open(Map<String, Object?> library) {
    if (library['id'] is! String) return;
    _catalogGeneration++;
    setState(() {
      _selected = library;
      _items = [];
      _parents.clear();
      _cursor = null;
      _catalogError = null;
      _message = null;
      _report = null;
      _reading = false;
    });
    _read();
  }

  void _back() {
    _catalogGeneration++;
    setState(() {
      _selected = null;
      _items = [];
      _parents.clear();
      _cursor = null;
      _report = null;
      _message = null;
      _catalogError = null;
      _reading = false;
    });
  }

  Future<void> _read({bool more = false}) async {
    final id = _selected?['id'];
    if (id is! String || _reading || (more && _cursor == null)) return;
    if (widget.admin && _selected?['enabled'] != true) {
      setState(() {
        _items = [];
        _cursor = null;
        _catalogError = _selected?['is_restricted'] == true
          ? _t('Private reservation: catalogue access is not available.', 'Bibliothèque réservée : le catalogue privé n’est pas disponible.')
          : _t('Enable the library to browse its catalogue.', 'Activez la bibliothèque pour consulter son catalogue.');
      });
      return;
    }
    final parent = _parents.lastOrNull?['id'];
    final endpoint = parent is String
        ? '/api/v1/media/${Uri.encodeComponent(parent)}/children'
        : '$_catalogPath/${Uri.encodeComponent(id)}/items';
    final cursor = more ? '&cursor=${Uri.encodeQueryComponent(_cursor!)}' : '';
    final generation = ++_catalogGeneration;
    setState(() {
      _reading = true;
      _catalogError = null;
      if (!more) { _items = []; _cursor = null; }
    });
    try {
      final result = await _request('GET', '$endpoint?limit=50$cursor');
      if (!mounted || generation != _catalogGeneration) return;
      final body = result['body'];
      setState(() {
        if (result['status'] == 200 && body is Map && body['items'] is List) {
          final page = _rows(body['items']);
          _items = more ? [..._items, ...page] : page;
          _cursor = body['next_cursor'] is String && (body['next_cursor'] as String).isNotEmpty
              ? body['next_cursor'] as String : null;
        } else {
          _items = [];
          _cursor = null;
          _catalogError = _failure(result['status']);
        }
      });
    } catch (_) {
      if (mounted && generation == _catalogGeneration) setState(() {
        _items = [];
        _cursor = null;
        _catalogError = _failure(null);
      });
    } finally {
      if (mounted && generation == _catalogGeneration) setState(() => _reading = false);
    }
  }

  bool _container(Map<String, Object?> item) =>
      const ['series', 'season', 'artist', 'album', 'comic', 'audiobook'].contains(item['kind']);

  bool _canIdentify(Map<String, Object?> item) => widget.admin &&
    _selected?['enabled'] == true && _selected?['is_restricted'] != true &&
    const ['movie', 'series'].contains(item['kind']) &&
    item['parent_id'] == null && item['id'] is String;

  Future<void> _identify(Map<String, Object?> item) async {
    if (!_canIdentify(item) || _reading || _mutating) return;
    final generation = _catalogGeneration;
    final changed = await showDialog<bool>(
      context: context, barrierDismissible: false,
      builder: (_) => TMDBAssociationDialog(item: item, transport: widget.transport,
        session: widget.session, unlock: widget.unlock, language: widget.language),
    );
    if (!mounted || changed != true || generation != _catalogGeneration) return;
    await _read();
  }

  void _openItem(Map<String, Object?> item) {
    if (item['id'] is! String) return;
    if (_container(item)) {
      _catalogGeneration++;
      setState(() { _parents.add(item); _reading = false; });
      _read();
    } else if (!widget.admin && const ['movie', 'episode'].contains(item['kind'])) {
      unawaited(openCinemaDetails(context, transport: widget.transport,
        session: widget.session, unlock: widget.unlock, language: widget.language,
        item: localCinemaItem(item)));
    } else {
      var playing = false;
      showDialog<void>(
        context: context, barrierDismissible: false,
        builder: (context) => StatefulBuilder(builder: (context, update) => PopScope(
          canPop: !playing,
          child: AlertDialog(
          title: Text(catalogueTitle(item)),
          content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text([_type(item['kind']), if (item['year'] is int) '${item['year']}'].join(' · ')),
              const SizedBox(height: MediaDesign.space4),
              Text(item['available'] == true ? _t('File indexed', 'Fichier indexé')
                : _t('File unavailable', 'Fichier indisponible')),
              if (associatedTMDB(item) != null)
                TMDBMetadataSummary(item: item, transport: widget.transport,
                  session: widget.session, unlock: widget.unlock, language: widget.language),
              if (associatedTMDB(item) == null && item['overview'] is String && (item['overview'] as String).isNotEmpty) ...[
                const SizedBox(height: MediaDesign.space4),
                Text(item['overview'] as String),
              ],
              if (const ['movie', 'episode'].contains(item['kind']))
                MediaPlayback(transport: widget.transport, session: widget.session,
                  unlock: widget.unlock, itemId: item['id'] as String,
                  title: catalogueTitle(item), language: widget.language,
                  allowed: item['available'] == true && item['can_play'] == true,
                  onBusyChanged: (value) => update(() => playing = value)),
              if (const ['movie', 'episode'].contains(item['kind']) &&
                  item['available'] == true && item['can_play'] == true)
                MediaProbe(transport: widget.transport, session: widget.session,
                  unlock: widget.unlock, itemId: item['id'] as String,
                  language: widget.language),
            ],
          ))),
          actions: [
            TextButton(onPressed: playing ? null : () => Navigator.pop(context),
              child: Text(_t('Close', 'Fermer'))),
          ],
        ))),
      );
    }
  }

  Future<void> _createOrEdit({bool edit = false}) async {
    if (!widget.admin || !_supported || _mutating) return;
    final library = edit ? _selected : null;
    final id = library?['id'];
    if (edit && (id is! String || library?['is_restricted'] == true)) return;
    final draft = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => _LibraryEditor(language: widget.language, library: library),
    );
    if (!mounted || draft == null) return;
    await _mutate(edit ? 'PUT' : 'POST',
      edit ? '$_adminPath/${Uri.encodeComponent(id as String)}' : _adminPath,
      draft, edit ? 204 : 201,
      edit ? _t('Configuration saved.', 'Configuration enregistrée.')
        : _t('Library created. Add files to its server folders, then scan.',
          'Bibliothèque créée. Ajoutez vos fichiers dans ses dossiers serveur, puis lancez une analyse.'));
  }

  Future<void> _setEnabled(bool enabled) async {
    final id = _selected?['id'];
    if (!widget.admin || id is! String || _mutating || _selected?['is_restricted'] == true) return;
    if (!enabled) {
      final confirmed = await _confirm(
        _t('Disable library?', 'Désactiver la bibliothèque ?'),
        _t('It will no longer be visible to users. Files and catalogue history are kept.',
          'Elle ne sera plus visible pour les utilisateurs. Les fichiers et l’historique du catalogue sont conservés.'));
      if (!mounted || !confirmed) return;
    }
    await _mutate('PUT', '$_adminPath/${Uri.encodeComponent(id)}/enabled',
      {'enabled': enabled}, 204, _t('Library status updated.', 'État de la bibliothèque mis à jour.'));
  }

  Future<bool> _confirm(String title, String detail) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title), content: Text(detail),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_t('Cancel', 'Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(_t('Confirm', 'Confirmer'))),
          ],
        ),
      ) == true;

  Future<void> _delete() async {
    final id = _selected?['id'];
    if (!widget.admin || id is! String || _mutating || _selected?['enabled'] == true) return;
    final confirmed = await _confirm(
      _t('Remove empty library?', 'Supprimer la bibliothèque vide ?'),
      _selected?['is_restricted'] == true
        ? _t('Only an empty reserved folder can be released. No files are deleted.', 'Seul un dossier réservé vide peut être libéré. Aucun fichier ne sera effacé.')
        : _t('Only an empty, disabled library can be removed. No files are deleted. For a populated library, keep it disabled to preserve progress and metadata.',
        'Seule une bibliothèque vide et désactivée peut être supprimée. Aucun fichier ne sera effacé. Pour une bibliothèque contenant des médias, conservez-la désactivée afin de préserver les métadonnées et la progression.'));
    if (!mounted || !confirmed) return;
    await _mutate('DELETE', '$_adminPath/${Uri.encodeComponent(id)}', null, 204,
      _t('Library removed.', 'Bibliothèque supprimée.'), remove: true);
  }

  Future<void> _mutate(String method, String path, Map<String, Object?>? body,
      int expected, String success, {bool remove = false}) async {
    if (_mutating || !widget.admin) return;
    setState(() { _mutating = true; _message = null; });
    try {
      final result = await _request(method, path, body);
      if (!mounted) return;
      if (result['status'] != expected) {
        final problem = result['body'];
        setState(() => _message = problem is Map && problem['title'] == 'Invalid library folders'
          ? _t('Use an existing folder inside the server media root (for example movies), without symbolic links.',
              'Utilisez un dossier existant dans la racine média du serveur (par exemple movies), sans lien symbolique.')
          : problem is Map && problem['title'] == 'Reserved folder is not empty'
            ? _t('The reserved folder must be empty before removal.', 'Le dossier réservé doit être vide avant sa suppression.')
            : _failure(result['status']));
        return;
      }
      if (remove) _back();
      await _load();
      if (!mounted) return;
      setState(() => _message = success);
      if (_selected != null) {
        _catalogGeneration++;
        setState(() { _parents.clear(); _reading = false; });
        await _read();
      }
    } catch (_) {
      if (mounted) setState(() => _message = _failure(null));
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _scan({bool afterImport = false}) async {
    final id = _selected?['id'];
    if (!widget.admin || id is! String || (_mutating && !afterImport) || !_canScan) return;
    setState(() { _mutating = true; _report = null; _message = afterImport ? _t('File imported. Indexing library…', 'Fichier importé. Indexation de la bibliothèque…') : null; });
    try {
      final language = Uri.encodeQueryComponent(widget.language);
      final result = await _request('POST', '$_adminPath/${Uri.encodeComponent(id)}/scan?language=$language');
      if (!mounted) return;
      final body = result['body'];
      if (result['status'] == 200 && body is Map) {
        setState(() {
          _report = Map<String, Object?>.from(body);
          final indexed = afterImport ? _t('File imported and library indexed.', 'Fichier importé et bibliothèque indexée.') : _t('Scan completed.', 'Analyse terminée.');
          if (!body.containsKey('tmdb_matched')) {
            _message = indexed+' '+_t('This server does not yet support automatic TMDB association. Update the server.', 'Ce serveur ne prend pas encore en charge l’association TMDB automatique. Mettez le serveur à jour.');
          } else {
            _message = indexed+' '+_t('TMDB associations: ', 'Associations TMDB : ')+(body['tmdb_matched']?.toString() ?? '0')+'.';
          }
        });
      } else {
        setState(() => _message = (afterImport ? _t('File saved, but indexing failed. ', 'Fichier enregistré, mais indexation échouée. ') : '')+_failure(result['status']));
      }
      _catalogGeneration++;
      setState(() { _parents.clear(); _reading = false; });
      await _read();
    } catch (_) {
      if (mounted) setState(() => _message = _failure(null));
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _importMedia() async {
    final library = _selected;
    final id = library?['id'];
    final paths = library?['paths'];
    if (!widget.admin || !_canScan || _mutating || !Platform.isMacOS ||
        id is! String || paths is! List || paths.isEmpty ||
        paths.any((p) => p is! String)) return;
    setState(() { _mutating = true; _message = null; });
    try {
      final completed = await showDialog<bool>(
        context: context, barrierDismissible: false,
        builder: (context) => MediaUploadDialog(
          transport: widget.transport, session: widget.session, unlock: widget.unlock,
          libraryId: id, paths: paths.cast<String>(), language: widget.language,
        ),
      );
      if (!mounted) return;
      if (completed == true && _selected?['id'] == id) {
        await _scan(afterImport: true);
      }
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  bool get _canScan => _selected?['enabled'] == true &&
      _selected?['is_restricted'] != true &&
      const ['movies', 'series'].contains(_selected?['media_type']);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _selected;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(_t('Libraries', 'Bibliothèques'), style: theme.textTheme.headlineSmall)),
        if (selected == null)
          IconButton(onPressed: _loading || _mutating ? null : _load,
            icon: const Icon(Icons.refresh), tooltip: _t('Refresh', 'Actualiser')),
      ]),
      const SizedBox(height: MediaDesign.space4),
      if (_loading || _mutating || _reading) const LinearProgressIndicator(),
      if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: MediaDesign.space4),
        child: Text(_error!)),
      if (selected == null) ...[
        if (widget.admin)
          Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
            onPressed: !_supported || _loading || _mutating ? null : () => _createOrEdit(),
            icon: const Icon(Icons.add), label: Text(_t('Create library', 'Créer une bibliothèque')))),
        const SizedBox(height: MediaDesign.space4),
        if (_message != null) Text(_message!),
        if (_supported && !_loading && _libraries.isEmpty)
          Text(_t('No libraries available.', 'Aucune bibliothèque disponible.')),
        for (final library in _libraries)
          Card(child: ListTile(
            leading: Icon(_icon(library['media_type'])),
            title: Text(library['name']?.toString() ?? ''),
            subtitle: Text([
              _type(library['media_type']),
              if (widget.admin) library['enabled'] == true ? _t('Enabled', 'Active') : _t('Disabled', 'Désactivée'),
            ].join(' · ')),
            trailing: const Icon(Icons.chevron_right),
            onTap: _loading || _mutating ? null : () => _open(library),
          )),
      ] else ...[
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(
          onPressed: _mutating ? null : _back,
          icon: const Icon(Icons.arrow_back), label: Text(_t('All libraries', 'Toutes les bibliothèques')))),
        Text(selected['name']?.toString() ?? '', style: theme.textTheme.headlineMedium),
        Text(_type(selected['media_type'])),
        if (widget.admin) ...[
          const SizedBox(height: MediaDesign.space5),
          Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SwitchListTile(
              title: Text(_t('Library enabled', 'Bibliothèque active')),
              subtitle: selected['is_restricted'] == true
                ? Text(_t('Reserved and isolated from the ordinary catalogue.', 'Dossier réservé et isolé du catalogue général.')) : null,
              value: selected['enabled'] == true,
              onChanged: _mutating || selected['is_restricted'] == true || selected['media_type'] == 'legacy'
                ? null : _setEnabled),
            ListTile(title: Text(_t('Server folders', 'Dossiers du serveur')),
              subtitle: Text((selected['paths'] is List ? selected['paths'] as List : []).join('\n'))),
            Padding(padding: const EdgeInsets.all(MediaDesign.space4), child: Wrap(
              spacing: MediaDesign.space3, runSpacing: MediaDesign.space3, children: [
                OutlinedButton.icon(
                  onPressed: _mutating || selected['is_restricted'] == true || selected['media_type'] == 'legacy'
                    ? null : () => _createOrEdit(edit: true),
                  icon: const Icon(Icons.edit_outlined), label: Text(_t('Edit', 'Modifier'))),
                FilledButton.icon(onPressed: _mutating || !_canScan || !Platform.isMacOS ||
                    selected['paths'] is! List || (selected['paths'] as List).isEmpty ? null : _importMedia,
                  icon: const Icon(Icons.upload_file), label: Text(_t('Import file', 'Importer un fichier'))),
                OutlinedButton.icon(onPressed: _mutating || !_canScan ? null : () => _scan(),
                  icon: const Icon(Icons.sync), label: Text(_t('Scan and identify', 'Analyser et identifier'))),
                OutlinedButton.icon(
                  onPressed: _mutating || selected['enabled'] == true ||
                    selected['media_type'] == 'legacy' ? null : _delete,
                  icon: const Icon(Icons.delete_outline), label: Text(_t('Delete library', 'Supprimer la bibliothèque'))),
              ],
            )),
          ])),
          Text(_t('Imported files are indexed automatically. Scan manually after adding files directly on the server.',
            'Les fichiers importés sont indexés automatiquement. Lancez une analyse manuelle après un ajout direct sur le serveur.'),
            style: theme.textTheme.bodySmall),
          if (!Platform.isMacOS) Text(_t('Direct import is not yet available on this platform.',
            'L’import direct n’est pas encore disponible sur cette plateforme.'), style: theme.textTheme.bodySmall),
          if (!_canScan) Text(_t('Scanning is currently limited to enabled movie and series libraries.',
            'L’analyse est actuellement limitée aux bibliothèques actives de films et séries.'),
            style: theme.textTheme.bodySmall),
          if (_report != null) ...[
            const SizedBox(height: MediaDesign.space4),
            Wrap(spacing: MediaDesign.space4, runSpacing: MediaDesign.space2, children: [
              for (final entry in [
                ('added', _t('Added', 'Ajoutés')), ('updated', _t('Updated', 'Mis à jour')),
                ('unchanged', _t('Unchanged', 'Inchangés')), ('missing', _t('Missing', 'Manquants')),
                ('skipped', _t('Skipped', 'Ignorés')), ('errors', _t('Errors', 'Erreurs')),
                if (_report!.containsKey('tmdb_matched')) ('tmdb_matched', _t('TMDB matched', 'TMDB associés')),
                if (_report!.containsKey('tmdb_unmatched')) ('tmdb_unmatched', _t('TMDB to review', 'TMDB à vérifier')),
                if (_report!.containsKey('tmdb_deferred')) ('tmdb_deferred', _t('TMDB deferred', 'TMDB différés')),
                if (_report!.containsKey('tmdb_errors')) ('tmdb_errors', _t('TMDB errors', 'Erreurs TMDB')),
              ]) Text('${entry.$2} : ${_report![entry.$1] ?? 0}'),
            ]),
          ],
        ],
        if (_message != null) Padding(padding: const EdgeInsets.symmetric(vertical: MediaDesign.space4),
          child: Semantics(liveRegion: true, child: Text(_message!))),
        const SizedBox(height: MediaDesign.space6),
        Row(children: [
          if (_parents.isNotEmpty) IconButton(
            onPressed: _reading || _mutating ? null : () {
              setState(() => _parents.removeLast());
              _read();
            }, icon: const Icon(Icons.arrow_back), tooltip: _t('Parent folder', 'Niveau précédent')),
          Expanded(child: Text(_parents.isEmpty ? _t('Content', 'Contenu')
            : catalogueTitle(_parents.last), style: theme.textTheme.titleLarge)),
          IconButton(onPressed: _reading || _mutating ? null : () {
              if (widget.admin && _canScan && _parents.isEmpty) {
                unawaited(_scan());
              } else {
                unawaited(_read());
              }
            },
            icon: const Icon(Icons.refresh),
            tooltip: widget.admin && _canScan && _parents.isEmpty
              ? _t('Refresh and identify', 'Actualiser et identifier')
              : _t('Refresh content', 'Actualiser le contenu')),
        ]),
        if (_parents.isNotEmpty && associatedTMDB(_parents.last) != null)
          TMDBMetadataSummary(item: _parents.last, transport: widget.transport,
            session: widget.session, unlock: widget.unlock, language: widget.language),
        if (_catalogError != null) Text(_catalogError!),
        if (!_reading && _catalogError == null && _items.isEmpty)
          Text(_t('No indexed content.', 'Aucun contenu indexé.')),
        for (final item in _items)
          Card(child: ListTile(
            leading: Icon(_icon(item['kind'])),
            title: Text(catalogueTitle(item)),
            subtitle: Text([
              _type(item['kind']),
              if (associatedTMDB(item)?['date'] case final String date when date.isNotEmpty) date,
              if (associatedTMDB(item) == null && item['year'] is int) '${item['year']}',
              if (associatedTMDB(item) != null) 'TMDB',
              if (!_container(item)) item['available'] == true ? _t('Indexed', 'Indexé') : _t('Unavailable', 'Indisponible'),
            ].join(' · ')),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (_canIdentify(item)) IconButton(
                tooltip: _t('Identify with TMDB', 'Identifier avec TMDB'),
                icon: Icon(associatedTMDB(item) != null ? Icons.link : Icons.manage_search),
                onPressed: _reading || _mutating ? null : () => _identify(item)),
              const Icon(Icons.chevron_right),
            ]),
            onTap: _reading || _mutating ? null : () => _openItem(item))),
        if (_cursor != null) TextButton(onPressed: _reading || _mutating ? null : () => _read(more: true),
          child: Text(_t('Load more', 'Charger plus'))),
      ],
    ]);
  }
}

class _LibraryEditor extends StatefulWidget {
  const _LibraryEditor({required this.language, this.library});
  final String language;
  final Map<String, Object?>? library;

  @override
  State<_LibraryEditor> createState() => _LibraryEditorState();
}

class _LibraryEditorState extends State<_LibraryEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.library?['name']?.toString() ?? '');
  late final _paths = TextEditingController(text: (widget.library?['paths'] is List
    ? widget.library!['paths'] as List : []).join('\n'));
  late String _kind = widget.library?['media_type']?.toString() ?? 'movies';
  bool _enabled = true;
  bool _restricted = false;

  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;
  List<String> get _roots => _paths.text.split('\n').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();

  @override
  void dispose() {
    _name.dispose();
    _paths.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.library != null;
    return AlertDialog(
      title: Text(edit ? _t('Edit library', 'Modifier la bibliothèque') : _t('Create library', 'Créer une bibliothèque')),
      content: SizedBox(width: 480, child: SingleChildScrollView(child: Form(
        key: _form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          TextFormField(controller: _name, maxLength: 64,
            decoration: InputDecoration(labelText: _t('Name', 'Nom')),
            validator: (value) => value == null || value.trim().isEmpty
              ? _t('Enter a name', 'Saisissez un nom') : null),
          const SizedBox(height: MediaDesign.space4),
          DropdownButtonFormField<String>(
            initialValue: _kind,
            decoration: InputDecoration(labelText: _t('Media type', 'Type de média')),
            items: [
              for (final entry in [
                ('movies', _t('Movies', 'Films')), ('series', _t('Series', 'Séries')),
                ('music', _t('Music', 'Musique')), ('books', _t('Books', 'Livres')),
                ('comics', _t('Comics', 'BD et comics')), ('manga', 'Mangas'),
                ('audiobooks', _t('Audiobooks', 'Livres audio')),
                ('private', _t('Private', 'Privée')),
              ]) DropdownMenuItem(value: entry.$1, child: Text(entry.$2)),
            ],
            onChanged: edit ? null : (value) {
              if (value != null) setState(() {
                _kind = value;
                if (value == 'private') {
                  _restricted = true;
                  _enabled = false;
                }
              });
            },
          ),
          const SizedBox(height: MediaDesign.space4),
          TextFormField(controller: _paths, minLines: 3, maxLines: 6,
            decoration: InputDecoration(labelText: _t('Server folders', 'Dossiers du serveur'),
              hintText: _kind == 'private' ? 'private' : 'movies',
              helperText: _t('One folder per line, relative to the media root or an absolute server path.', 'Un dossier par ligne, relatif à la racine média ou chemin absolu du serveur.'),
              helperMaxLines: 2),
            validator: (_) {
              final roots = _roots;
              if (roots.isEmpty || roots.length > 16 || roots.toSet().length != roots.length ||
                  roots.any((p) => p.length > 1024 || p.split('/').contains('..'))) {
                return _t('Enter 1–16 distinct folder paths.', 'Saisissez 1 à 16 chemins de dossiers distincts.');
              }
              if (edit && (widget.library!['paths'] is List) &&
                  (widget.library!['paths'] as List).any((p) => !roots.contains(p))) {
                return _t('Existing folders must be kept to preserve content.', 'Conservez les dossiers existants pour préserver les contenus.');
              }
              return null;
            }),
          if (!edit) ...[
            SwitchListTile(contentPadding: EdgeInsets.zero,
              title: Text(_t('Reserve a private library', 'Réserver une bibliothèque privée')),
              subtitle: Text(_t('Kept disabled and hidden from all profiles until dedicated authorization is available.',
                'Reste désactivée et masquée pour tous les profils tant que l’accès privé dédié n’est pas disponible.')),
              value: _restricted, onChanged: _kind == 'private' ? null : (value) => setState(() {
                _restricted = value;
                if (value) _enabled = false;
              })),
            SwitchListTile(contentPadding: EdgeInsets.zero,
              title: Text(_t('Enable library', 'Activer la bibliothèque')),
              value: _enabled, onChanged: _restricted ? null : (value) => setState(() => _enabled = value)),
          ],
          if (edit) Padding(padding: const EdgeInsets.only(top: MediaDesign.space3),
            child: Text(_t('You can rename the library and add folders. Existing folders and media type are preserved.',
              'Vous pouvez renommer la bibliothèque et ajouter des dossiers. Les dossiers existants et le type de média sont conservés.'))),
        ]),
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(_t('Cancel', 'Annuler'))),
        FilledButton(onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, <String, Object?>{
            'name': _name.text.trim(), 'paths': _roots,
            if (!edit) ...{'media_type': _kind, 'enabled': _kind == 'private' ? false : _enabled,
              if (_restricted || _kind == 'private') 'is_restricted': true},
          });
        }, child: Text(_t('Save', 'Enregistrer'))),
      ],
    );
  }
}
