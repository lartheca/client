import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/native_transport.dart';
import '../../core/design/media_design.dart';

/// Explicit, foreground upload. The server is the authority for committed bytes
/// and publication. A retry never blindly resends a chunk or overwrites a file.
class MediaUploadDialog extends StatefulWidget {
  const MediaUploadDialog({
    super.key,
    required this.transport,
    required this.session,
    required this.unlock,
    required this.libraryId,
    required this.paths,
    required this.language,
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String libraryId;
  final List<String> paths;
  final String language;

  @override
  State<MediaUploadDialog> createState() => _MediaUploadDialogState();
}

class _MediaUploadDialogState extends State<MediaUploadDialog> {
  static const _chunk = 512 * 1024;
  static const _maxSize = 100 * 1024 * 1024 * 1024;
  final _resume = TextEditingController();
  String? _path;
  String? _name;
  int _size = 0;
  DateTime? _modified;
  int _destination = 0;
  String? _id;
  int _offset = 0;
  bool _busy = false;
  bool _paused = false;
  bool _pauseRequested = false;
  bool _completed = false;
  bool _initializationUncertain = false;
  String? _message;
  String? _stage;

  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;

  @override
  void dispose() {
    _pauseRequested = true;
    _resume.dispose();
    super.dispose();
  }

  String _bytes(int value) {
    if (value >= 1024 * 1024 * 1024) return '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} Gio';
    if (value >= 1024 * 1024) return '${(value / (1024 * 1024)).toStringAsFixed(1)} Mio';
    return '$value o';
  }

  String _endpoint(String id) => '/api/v1/admin/uploads/${Uri.encodeComponent(id)}';

  Future<Map<String, Object?>> _request(String method, String path,
      [Map<String, Object?>? body]) => widget.transport.request(
        method, path, session: widget.session, unlock: widget.unlock,
        body: body == null ? '' : jsonEncode(body),
      );

  String _failure(Object? status) => switch (status) {
    400 => _t('Invalid file or request. Check the filename and destination.',
      'Fichier ou requête invalide. Vérifiez le nom et la destination.'),
    401 || 403 => _t('Authorization expired or denied. Unlock the administrator profile again, then resume with the upload ID.',
      'Autorisation expirée ou refusée. Déverrouillez à nouveau le profil administrateur, puis reprenez avec l’identifiant du transfert.'),
    404 || 405 || 501 => _t('Upload or API unavailable on this server.',
      'Transfert ou API indisponible sur ce serveur.'),
    409 => _t('Conflict: check the destination, upload offset or checksum.',
      'Conflit : vérifiez la destination, la progression ou la somme de contrôle.'),
    503 => _t('Uploads disabled or storage unavailable.',
      'Transferts désactivés ou stockage indisponible.'),
    _ => _t('Connection interrupted. Resume using the server status.',
      'Connexion interrompue. Reprenez à partir de l’état du serveur.'),
  };

  Future<void> _pick() async {
    if (_busy || _id != null || _initializationUncertain) return;
    try {
      final path = await widget.transport.pickMediaFile();
      if (!mounted || path == null) return;
      final stat = await File(path).stat();
      if (!mounted) return;
      final name = Uri.file(path).pathSegments.last;
      if (stat.type != FileSystemEntityType.file || stat.size < 1 ||
          stat.size > _maxSize || utf8.encode(name).length > 255) {
        setState(() => _message = _t('Choose a regular file between 1 byte and 100 GiB.',
          'Choisissez un fichier ordinaire de 1 octet à 100 Gio.'));
        return;
      }
      setState(() {
        _path = path; _name = name; _size = stat.size; _modified = stat.modified;
        _message = null; _offset = 0;
      });
    } catch (_) {
      if (mounted) setState(() => _message = _t('Unable to access the selected file.',
        'Impossible d’accéder au fichier sélectionné.'));
    }
  }

  Future<bool> _unchanged() async {
    if (_path == null) return false;
    final stat = await File(_path!).stat();
    return stat.type == FileSystemEntityType.file &&
      stat.size == _size && stat.modified == _modified;
  }

  // Reject mismatched responses before sending any bytes to an unexpected
  // upload. The server independently verifies the full SHA-256 on completion.
  bool _accept(Map<String, Object?> response, int status, {String? expectedId}) {
    final body = response['body'];
    if (response['status'] != status || body is! Map ||
        body['library_id'] != widget.libraryId ||
        body['filename'] != _name || body['size'] != _size ||
        body['id'] is! String || body['offset'] is! int ||
        !const ['pending', 'complete'].contains(body['state'])) return false;
    final id = body['id'] as String;
    final offset = body['offset'] as int;
    if (!RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(id) ||
        (expectedId != null && id != expectedId) ||
        offset < 0 || offset > _size ||
        (body['state'] == 'complete' && offset != _size)) return false;
    setState(() {
      _id = id;
      _offset = offset;
      _completed = body['state'] == 'complete';
    });
    return true;
  }

  Future<bool> _status(String id) async {
    final response = await _request('GET', _endpoint(id));
    if (!mounted) return false;
    if (_accept(response, 200, expectedId: id)) return true;
    setState(() => _message = _failure(response['status']));
    return false;
  }

  Future<void> _run() async {
    if (_busy || _completed || _path == null || _initializationUncertain) return;
    final resume = _resume.text.trim();
    if (_id == null && resume.isNotEmpty &&
        !RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(resume)) {
      setState(() => _message = _t('Invalid upload ID.', 'Identifiant de transfert invalide.'));
      return;
    }
    setState(() {
      _busy = true; _paused = false; _pauseRequested = false;
      _message = null; _stage = _t('Checking file', 'Vérification du fichier');
    });
    RandomAccessFile? file;
    try {
      if (!await _unchanged()) {
        if (mounted) setState(() => _message = _t('The local file changed. Select the original file.',
          'Le fichier local a changé. Sélectionnez le fichier original.'));
        return;
      }
      if (!mounted) return;
      final existing = _id ?? (resume.isEmpty ? null : resume);
      if (existing != null) {
        if (!await _status(existing)) return;
      } else {
        setState(() => _stage = _t('Calculating SHA-256', 'Calcul SHA-256'));
        final digest = await widget.transport.hashMediaFile(_path!);
        if (!mounted || _pauseRequested) return;
        if (digest == null || !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) || !await _unchanged()) {
          if (mounted) setState(() => _message = _t('File verification failed.',
            'La vérification du fichier a échoué.'));
          return;
        }
        if (!mounted) return;
        setState(() => _stage = _t('Initializing upload', 'Initialisation du transfert'));
        // A lost initialization response has no known ID. Do not retry
        // automatically: the server may already have reserved a transfer.
        _initializationUncertain = true;
        final response = await _request('POST',
          '/api/v1/admin/libraries/${Uri.encodeComponent(widget.libraryId)}/uploads',
          {'filename': _name, 'size': _size, 'sha256': digest, 'path_index': _destination});
        if (!mounted) return;
        if (!_accept(response, 201)) {
          if (response['status'] is int && response['status'] != 201) {
            _initializationUncertain = false;
          }
          setState(() => _message = _initializationUncertain
            ? _t('Initialization could not be confirmed. No automatic duplicate will be created.',
              'Impossible de confirmer l’initialisation. Aucun transfert en double ne sera créé automatiquement.')
            : _failure(response['status']));
          return;
        }
        _initializationUncertain = false;
      }
      if (!mounted || _completed || _pauseRequested) return;
      final id = _id!;
      file = await File(_path!).open();
      if (!mounted) return;
      setState(() => _stage = _t('Uploading', 'Transfert en cours'));
      while (_offset < _size && !_pauseRequested && mounted) {
        final start = _offset;
        final length = math.min(_chunk, _size - start);
        await file.setPosition(start);
        final data = await file.read(length);
        if (!mounted || _pauseRequested) return;
        if (data.length != length) {
          setState(() => _message = _t('Local file changed during upload.',
            'Le fichier local a changé pendant le transfert.'));
          return;
        }
        final response = await widget.transport.uploadChunk(
          '${_endpoint(id)}/chunks?offset=$start', data,
          session: widget.session, unlock: widget.unlock);
        if (!mounted) return;
        if (!_accept(response, 200, expectedId: id) ||
            _offset != start + length || _completed) {
          // A lost or ambiguous acknowledgment is resolved on manual resume
          // by GET, never by assuming the last chunk was committed.
          setState(() => _message = _failure(response['status']));
          return;
        }
      }
      if (!mounted || _pauseRequested) return;
      if (!await _unchanged()) {
        if (mounted) setState(() => _message = _t('The file changed; upload not published.',
          'Le fichier a changé ; le transfert n’a pas été publié.'));
        return;
      }
      if (!mounted) return;
      setState(() => _stage = _t('Server SHA-256 verification', 'Vérification SHA-256 côté serveur'));
      final response = await _request('POST', '${_endpoint(id)}/complete');
      if (!mounted) return;
      if (!_accept(response, 200, expectedId: id) || !_completed) {
        setState(() => _message = _failure(response['status']));
      }
    } catch (_) {
      if (mounted) setState(() => _message = _initializationUncertain
        ? _t('Initialization was not confirmed. No duplicate will be created automatically.',
          'Initialisation non confirmée. Aucun transfert en double ne sera créé automatiquement.')
        : _failure(null));
    } finally {
      try { await file?.close(); } catch (_) {}
      if (mounted) setState(() {
        _busy = false; _stage = null;
        _paused = _pauseRequested && !_completed;
      });
    }
  }

  Future<void> _cancel() async {
    final id = _id;
    if (_busy || _completed || id == null) return;
    setState(() { _busy = true; _message = null; _stage = _t('Cancelling', 'Annulation'); });
    try {
      final response = await _request('DELETE', _endpoint(id));
      if (!mounted) return;
      if (response['status'] == 204) {
        Navigator.of(context).pop(false);
      } else {
        setState(() => _message = _failure(response['status']));
      }
    } catch (_) {
      if (mounted) setState(() => _message = _failure(null));
    } finally {
      if (mounted) setState(() { _busy = false; _stage = null; });
    }
  }

  Future<void> _close() async {
    if (_busy) return;
    if (!_completed && (_id != null || _initializationUncertain)) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_t('Leave upload?', 'Quitter le transfert ?')),
          content: Text(_t('The server may retain the incomplete transfer. Keep the upload ID to resume later on this account and device.',
            'Le serveur peut conserver le transfert incomplet. Gardez son identifiant pour reprendre ultérieurement sur ce compte et cet appareil.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_t('Stay', 'Rester'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(_t('Leave', 'Quitter'))),
          ],
        ),
      );
      if (!mounted || leave != true) return;
    }
    if (mounted) Navigator.of(context).pop(_completed);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Closing a completed import must return true to the library so it indexes.
    canPop: !_busy && !_completed && _id == null && !_initializationUncertain,
    child: AlertDialog(
      title: Text(_t('Import media file', 'Importer un fichier multimédia')),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (_id == null && !_initializationUncertain && !_completed) ...[
            OutlinedButton.icon(onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.folder_open), label: Text(_t('Choose file', 'Choisir un fichier'))),
            if (_name != null) ...[
              const SizedBox(height: MediaDesign.space3),
              Text(_name!), Text(_bytes(_size)),
            ],
            const SizedBox(height: MediaDesign.space4),
            DropdownButtonFormField<int>(
              initialValue: _destination,
              isExpanded: true,
              decoration: InputDecoration(labelText: _t('Server destination', 'Destination serveur')),
              items: [
                for (var i = 0; i < widget.paths.length; i++)
                  DropdownMenuItem(value: i, child: Text(widget.paths[i], overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _busy ? null : (value) { if (value != null) setState(() => _destination = value); },
            ),
            const SizedBox(height: MediaDesign.space4),
            TextField(controller: _resume, enabled: !_busy,
              decoration: InputDecoration(labelText: _t('Existing upload ID (optional)', 'Identifiant de transfert existant (facultatif)'),
                helperText: _t('For resuming an interrupted transfer.', 'Pour reprendre un transfert interrompu.'))),
          ],
          if (_id != null) ...[
            Text(_name ?? ''),
            const SizedBox(height: MediaDesign.space3),
            LinearProgressIndicator(value: _size == 0 ? 0 : _offset / _size),
            const SizedBox(height: MediaDesign.space2),
            Text('${_bytes(_offset)} / ${_bytes(_size)}'),
            const SizedBox(height: MediaDesign.space3),
            SelectableText(_id!, style: Theme.of(context).textTheme.bodySmall),
            TextButton.icon(onPressed: () => Clipboard.setData(ClipboardData(text: _id!)),
              icon: const Icon(Icons.copy, size: 16), label: Text(_t('Copy upload ID', 'Copier l’identifiant du transfert'))),
          ],
          if (_stage != null) ...[
            const SizedBox(height: MediaDesign.space3),
            if (_id == null || _offset == _size) const LinearProgressIndicator(),
            Text(_stage!),
          ],
          if (_paused) Text(_t('Paused. Resume checks the committed server offset.',
            'En pause. La reprise vérifie la progression enregistrée par le serveur.')),
          if (_message != null) Padding(padding: const EdgeInsets.only(top: MediaDesign.space3),
            child: Semantics(liveRegion: true, child: Text(_message!))),
          if (_completed) Text(_t('File verified and saved on server. Close to index the library automatically.',
            'Fichier vérifié et enregistré sur le serveur. Fermez pour indexer automatiquement la bibliothèque.')),
        ],
      ))),
      actions: [
        if (!_busy && !_completed && _id != null)
          TextButton(onPressed: _cancel, child: Text(_t('Cancel upload', 'Annuler le transfert'))),
        TextButton(onPressed: _busy ? null : _close, child: Text(_completed ? _t('Finish and index', 'Terminer et indexer') : _t('Close', 'Fermer'))),
        if (_busy && _id != null && _offset < _size)
          OutlinedButton(onPressed: _pauseRequested ? null : () => setState(() => _pauseRequested = true),
            child: Text(_t('Pause', 'Pause'))),
        if (!_completed && !_initializationUncertain)
          FilledButton(onPressed: _busy || _path == null ? null : _run,
            child: Text(_id == null ? _t('Start / resume', 'Démarrer / reprendre') : _t('Resume', 'Reprendre'))),
      ],
    ),
  );
}
