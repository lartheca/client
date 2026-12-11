import 'dart:convert';

import 'package:flutter/material.dart';
import '../../core/api/native_transport.dart';

class DownloadSettings extends StatelessWidget {
  const DownloadSettings({super.key, required this.transport, required this.session,
    required this.unlock, required this.language});
  final NativeTransport transport;
  final String session, unlock, language;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(language == 'fr' ? 'Règles de téléchargement' : 'Download rules',
        style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 12),
      for (final service in ['radarr', 'sonarr', 'whisparr'])
        _DownloadService(key: ValueKey(service), service: service, transport: transport,
          session: session, unlock: unlock, language: language),
    ],
  );
}

class _DownloadService extends StatefulWidget {
  const _DownloadService({super.key, required this.service, required this.transport,
    required this.session, required this.unlock, required this.language});
  final NativeTransport transport;
  final String service, session, unlock, language;
  @override
  State<_DownloadService> createState() => _DownloadServiceState();
}

class _DownloadServiceState extends State<_DownloadService> {
  bool _busy = true, _ready = false, _enabled = false;
  int _resolution = 0;
  String _audio = 'auto', _priority = 'resolution';
  bool _preferMulti = true, _languageRequired = false;
  final Set<String> _subtitles = {};
  static const _languageNames = <String, String>{
    'fr': 'Français', 'en': 'English', 'de': 'Deutsch', 'es': 'Español',
    'it': 'Italiano', 'pt': 'Português', 'nl': 'Nederlands', 'ja': '日本語',
  };
  List<Map<String, Object?>> _sizes = [];
  String? _message, _sizeMessage;
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;
  bool get _privateService => widget.service == 'whisparr';
  String get _base => '/api/v1/admin/downloads/${widget.service}';
  Future<Map<String, Object?>> _request(String method, String path, [String body = '']) =>
    widget.transport.request(method, '$_base/$path', body: body,
      session: widget.session, unlock: widget.unlock);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _busy = true; _ready = false; _message = null; _sizeMessage = null; _sizes = []; });
    try {
      final result = await _request('GET', 'policy');
      if (!mounted) return;
      final data = result['body'];
      if (result['status'] != 200 || data is! Map) {
        setState(() => _message = result['status'] == 409
          ? _t('Managed by server environment.', 'Configuration gérée par le serveur.')
          : _t('Connect the service first or check administrator access.', 'Connectez d’abord le service ou vérifiez les droits administrateur.'));
        return;
      }
      final resolution = data['max_resolution'];
      final languages = data['language_policy'];
      setState(() {
        _ready = true;
        _enabled = !_privateService && data['enabled'] == true;
        _resolution = const [0, 720, 1080, 2160].contains(resolution) ? resolution as int : 0;
        _audio = 'auto';
        _priority = 'resolution';
        _preferMulti = true;
        _languageRequired = false;
        _subtitles.clear();
        if (languages is Map<Object?, Object?>) {
          final audio = languages['audio'];
          if (audio is String && (audio == 'auto' || _languageNames.containsKey(audio))) _audio = audio;
          _priority = languages['priority'] == 'language' ? 'language' : 'resolution';
          _preferMulti = languages['prefer_multi'] != false;
          _languageRequired = languages['required'] == true;
          final subtitles = languages['subtitles'];
          if (subtitles is List<Object?>) {
            _subtitles.addAll(subtitles.whereType<String>().where(_languageNames.containsKey));
          }
        }
      });
      if (_privateService) return;
      final sizes = await _request('GET', 'sizes');
      if (!mounted) return;
      final rows = sizes['body'];
      setState(() {
        if (sizes['status'] == 200 && rows is List) {
          _sizes = rows.whereType<Map<Object?, Object?>>().map((row) => Map<String, Object?>.from(row))
            .where((row) => row['id'] is int && row['title'] is String).toList();
        } else {
          _sizeMessage = sizes['status'] == 409
            ? _t('This Sonarr version manages sizes per profile. Set them in Sonarr.', 'Cette version de Sonarr gère les tailles par profil. Réglez-les dans Sonarr.')
            : _t('Size settings unavailable.', 'Limites de taille indisponibles.');
        }
      });
    } catch (_) {
      if (mounted) setState(() => _message = _t('Server unavailable.', 'Serveur indisponible.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    setState(() { _busy = true; _message = null; });
    try {
      final result = await _request('PUT', 'policy', jsonEncode({
        'enabled': !_privateService && _enabled, 'max_resolution': _resolution,
        'language_policy': {
          'audio': _audio, 'prefer_multi': _preferMulti,
          'required': _languageRequired, 'priority': _priority,
          'subtitles': _subtitles.toList(),
        },
      }));
      if (mounted) setState(() => _message = result['status'] == 204
        ? _t('Rules saved.', 'Règles enregistrées.')
        : _t('Unable to save rules.', 'Impossible d’enregistrer les règles.'));
    } catch (_) {
      if (mounted) setState(() => _message = _t('Server unavailable.', 'Serveur indisponible.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editSize(Map<String, Object?> row) async {
    final values = await showDialog<Map<String, Object?>>(context: context,
      builder: (_) => _SizeDialog(row: row, language: widget.language));
    if (!mounted || values == null) return;
    setState(() { _busy = true; _sizeMessage = null; });
    try {
      final result = await _request('PUT', 'sizes', jsonEncode(values));
      if (!mounted) return;
      if (result['status'] == 204) {
        await _load();
        if (mounted) setState(() => _sizeMessage = _t('Size limits saved in the service.', 'Limites enregistrées dans le service.'));
      } else {
        setState(() => _sizeMessage = _t('Size update rejected or unconfirmed. Refresh before retrying.', 'Modification refusée ou non confirmée. Actualisez avant de réessayer.'));
      }
    } catch (_) {
      if (mounted) setState(() => _sizeMessage = _t('Update unconfirmed.', 'Modification non confirmée.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(child: Padding(
    padding: const EdgeInsets.all(16),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(_privateService ? _t('Private · Whisparr', 'Privé · Whisparr') : widget.service == 'radarr' ? _t('Movies · Radarr', 'Films · Radarr') : _t('Series · Sonarr', 'Séries · Sonarr'),
          style: Theme.of(context).textTheme.titleLarge)),
        IconButton(onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh), tooltip: _t('Refresh', 'Actualiser')),
      ]),
      if (_busy) const LinearProgressIndicator(),
      if (_ready) ...[
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _enabled,
          onChanged: _busy || _privateService ? null : (value) => setState(() => _enabled = value),
          title: Text(_t('Allow authorized requests', 'Autoriser les demandes de contenu'))),
        if (_privateService) Text(_t('These preferences are saved but not applied until private requests are implemented.', 'Ces préférences sont enregistrées, mais ne sont pas appliquées tant que les demandes privées ne sont pas implémentées.')),
        Text(_t('Quality ceiling', 'Résolution maximale')),
        DropdownButton<int>(isExpanded: true, value: _resolution,
          items: [
            DropdownMenuItem(value: 0, child: Text(_t('Highest available quality (default)', 'Qualité maximale disponible (par défaut)'))),
            const DropdownMenuItem(value: 2160, child: Text('4K · 2160p')),
            const DropdownMenuItem(value: 1080, child: Text('Full HD · 1080p')),
            const DropdownMenuItem(value: 720, child: Text('HD · 720p')),
          ],
          onChanged: _busy ? null : (value) { if (value != null) setState(() => _resolution = value); }),
        if (!_privateService) Text(_t('The server selects a compatible provider profile and an unambiguous root folder. Availability and provider rules still apply.',
          'Le serveur choisit un profil compatible et un dossier racine non ambigu. La disponibilité et les règles du service restent applicables.')),
        const Divider(),
        Text(_t('Audio and subtitles', 'Audio et sous-titres'),
          style: Theme.of(context).textTheme.titleMedium),
        Text(_t('Preferred audio language', 'Langue audio préférée')),
        DropdownButton<String>(isExpanded: true, value: _audio,
          items: [
            DropdownMenuItem(value: 'auto', child: Text(_t('Automatic (requesting profile)', 'Automatique (langue du profil)'))),
            for (final entry in _languageNames.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: _busy ? null : (value) {
            if (value != null) setState(() => _audio = value);
          }),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _preferMulti,
          onChanged: _busy ? null : (value) => setState(() => _preferMulti = value),
          title: Text(_t('Prefer multilingual versions', 'Préférer les versions multilingues'))),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _languageRequired,
          onChanged: _busy ? null : (value) => setState(() => _languageRequired = value),
          title: Text(_t('Preferred language is required', 'Langue préférée obligatoire')),
          subtitle: _privateService ? null : Text(widget.service == 'radarr'
            ? _t('If needed, an authorized new request creates a separate language profile without changing existing profiles.',
              'Si nécessaire, une nouvelle demande autorisée crée un profil de langue dédié, sans modifier les profils existants.')
            : _t('Reject new requests if no existing provider profile enforces this language.',
              'Refuse les nouvelles demandes si aucun profil du service n’impose cette langue.'))),
        Text(_t('Selection priority', 'Priorité de sélection')),
        DropdownButton<String>(isExpanded: true, value: _priority,
          items: [
            DropdownMenuItem(value: 'resolution', child: Text(_t('Resolution first', 'Résolution en priorité'))),
            DropdownMenuItem(value: 'language', child: Text(_t('Language first', 'Langue en priorité'))),
          ],
          onChanged: _busy ? null : (value) {
            if (value != null) setState(() => _priority = value);
          }),
        if (!_privateService) Text(_t('Existing provider profiles and explicit language rules are used. Release metadata may be inaccurate. Existing media are not changed.',
          'Les profils existants et leurs règles de langue explicites sont utilisés. Les métadonnées peuvent être inexactes. Les contenus existants ne sont pas modifiés.')),
        const SizedBox(height: 12),
        Text(_t('Preferred subtitle languages', 'Langues de sous-titres préférées')),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final entry in _languageNames.entries)
            FilterChip(label: Text(entry.value), selected: _subtitles.contains(entry.key),
              onSelected: _busy ? null : (selected) => setState(() {
                if (selected) { _subtitles.add(entry.key); } else { _subtitles.remove(entry.key); }
              })),
        ]),
        Text(_t('Saved preferences only; automatic subtitle retrieval is not yet supported.',
          'Préférences enregistrées uniquement ; la récupération automatique des sous-titres n’est pas encore prise en charge.')),
        const SizedBox(height: 12),
        Align(alignment: Alignment.centerRight, child: FilledButton(onPressed: _busy ? null : _save, child: Text(_t('Save rules', 'Enregistrer les règles')))),
        if (!_privateService) ...[
        const Divider(),
        Text(_t('File size limits by quality (MiB/min)', 'Limites de taille par qualité (Mio/min)'),
          style: Theme.of(context).textTheme.titleMedium),
        Text(_t('These settings apply to the entire connected service, including existing media searches.',
          'Ces réglages s’appliquent à tout le service connecté, y compris les recherches de contenus existants.')),
        for (final row in _sizes)
          ListTile(contentPadding: EdgeInsets.zero, title: Text(row['title'].toString()),
            subtitle: Text('${row['minSize'] ?? 0} – ${row['maxSize'] ?? "∞"} Mio/min'),
            trailing: const Icon(Icons.edit_outlined), onTap: _busy ? null : () => _editSize(row)),
        ],
        if (_privateService) Text(_t('Provider size limits are not supported yet.', 'Les limites de poids Whisparr ne sont pas encore prises en charge.')),
      ],
      if (_message != null) Text(_message!),
      if (_sizeMessage != null) Text(_sizeMessage!),
    ]),
  ));
}

class _SizeDialog extends StatefulWidget {
  const _SizeDialog({required this.row, required this.language});
  final Map<String, Object?> row;
  final String language;
  @override
  State<_SizeDialog> createState() => _SizeDialogState();
}
class _SizeDialogState extends State<_SizeDialog> {
  late final _min = TextEditingController(text: '${widget.row['minSize'] ?? 0}');
  late final _max = TextEditingController(text: widget.row['maxSize']?.toString() ?? '');
  late final _preferred = TextEditingController(text: widget.row['preferredSize']?.toString() ?? '');
  final _form = GlobalKey<FormState>();
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;
  @override
  void dispose() { _min.dispose(); _max.dispose(); _preferred.dispose(); super.dispose(); }
  double? _parse(String text) => double.tryParse(text.trim().replaceAll(',', '.'));
  String? _validate(String? value, {bool required = false}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty && !required) return null;
    final n = _parse(text);
    return n == null || !n.isFinite || n < 0 ? _t('Enter a valid number.', 'Saisissez un nombre valide.') : null;
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.row['title'].toString()),
    content: Form(key: _form, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(_t('This changes the size rules for the entire connected service.', 'Cela modifie les règles de taille pour tout le service connecté.')),
      TextFormField(controller: _min, validator: (v) => _validate(v, required: true),
        decoration: const InputDecoration(labelText: 'Min (Mio/min)')),
      TextFormField(controller: _max, validator: (v) => _validate(v),
        decoration: InputDecoration(labelText: _t('Max (empty = unlimited)', 'Max (vide = illimité)'))),
      TextFormField(controller: _preferred, validator: (v) => _validate(v),
        decoration: InputDecoration(labelText: _t('Preferred (Mio/min)', 'Préféré (Mio/min)'))),
    ]))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_t('Cancel', 'Annuler'))),
      FilledButton(onPressed: () {
        if (_form.currentState?.validate() != true) return;
        Navigator.pop(context, {'id': widget.row['id'], 'min': _parse(_min.text),
          'max': _parse(_max.text), 'preferred': _parse(_preferred.text), 'confirmed': true});
      }, child: Text(_t('Apply to service', 'Appliquer au service'))),
    ],
  );
}
