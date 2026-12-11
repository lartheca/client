import 'dart:convert';

import 'package:flutter/material.dart';
import '../../core/api/native_transport.dart';

class ArrIntegrations extends StatefulWidget {
  const ArrIntegrations({super.key, required this.transport, required this.session,
    required this.unlock, required this.language});
  final NativeTransport transport;
  final String session;
  final String unlock;
  final String language;
  @override
  State<ArrIntegrations> createState() => _ArrIntegrationsState();
}

class _ArrIntegrationsState extends State<ArrIntegrations> {
  final _status = <String, Map<String, Object?>>{};
  bool _busy = false;
  int _generation = 0;
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;
  static const _services = ['prowlarr', 'sonarr', 'radarr', 'qbittorrent'];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didUpdateWidget(covariant ArrIntegrations oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session != oldWidget.session || widget.unlock != oldWidget.unlock ||
        widget.transport != oldWidget.transport) _refresh();
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    setState(() { _busy = true; _status.clear(); });
    for (final service in _services) {
      Map<String, Object?> row = const {'error': true};
      try {
        final response = await widget.transport.request('GET',
          '/api/v1/admin/integrations/$service/status',
          session: widget.session, unlock: widget.unlock);
        final data = response['body'];
        if (response['status'] == 200 && data is Map) {
          row = Map<String, Object?>.from(data);
        }
      } catch (_) {}
      if (!mounted || generation != _generation) return;
      setState(() => _status[service] = row);
    }
    if (mounted && generation == _generation) setState(() => _busy = false);
  }


  Future<void> _showConfiguration(String service) async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _IntegrationDialog(
        service: service, transport: widget.transport, session: widget.session,
        unlock: widget.unlock, language: widget.language,
      ),
    );
    if (mounted && changed == true) await _refresh();
  }

  String _name(String service) => service == 'qbittorrent'
      ? 'qBittorrent' : service[0].toUpperCase()+service.substring(1);

  String _downloadStatus(Map<String, Object?> row) {
    final speed = row['download_speed'];
    final upload = row['upload_speed'];
    final count = row['active_downloads'];
    final progress = row['download_progress'];
    final eta = row['eta_seconds'];
    final parts = <String>[_t('Connected', 'Connecté')];
    if (speed is num) parts.add('↓ ${(speed / 1048576).toStringAsFixed(2)} MiB/s');
    if (upload is num) parts.add('↑ ${(upload / 1048576).toStringAsFixed(2)} MiB/s');
    if (count is num) parts.add(_t('$count active', '$count actifs'));
    if (progress is num) parts.add('${(progress * 100).toStringAsFixed(0)} %');
    if (eta is num) parts.add(_t('${(eta / 60).ceil()} min remaining', '${(eta / 60).ceil()} min restantes'));
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(_t('Acquisition services', 'Services d’acquisition'),
          style: Theme.of(context).textTheme.titleLarge)),
        IconButton(onPressed: _busy ? null : _refresh, icon: const Icon(Icons.refresh),
          tooltip: _t('Test connections', 'Tester les connexions')),
      ]),
      Text(_t('Connect your services here. Credentials are encrypted on the server.',
        'Connectez vos services ici. Les identifiants sont chiffrés sur le serveur.')),
      if (_busy) const LinearProgressIndicator(),
      for (final service in _services) ...[
        Card(child: ListTile(
          leading: Icon(service == 'prowlarr' ? Icons.manage_search :
            service == 'sonarr' ? Icons.tv : service == 'qbittorrent' ? Icons.download : Icons.movie_outlined),
          title: Text(_name(service)),
          subtitle: Text(_status[service] == null
            ? _t('Checking…', 'Vérification…')
            : _status[service]!['error'] == true
              ? _t('API unavailable or access denied.', 'API indisponible ou accès refusé.')
              : _status[service]!['configured'] != true
                ? _t('Not configured on the server.', 'Non configuré sur le serveur.')
                : _status[service]!['connected'] != true
                  ? _t('Connection failed.', 'Connexion échouée.')
                  : service == 'qbittorrent'
                    ? _downloadStatus(_status[service]!)
                    : service == 'prowlarr'
                    ? _t('Connected · indexer management', 'Connecté · gestion des indexeurs')
                    : _status[service]!['can_request'] == true
                      ? _t('Connected · administrator requests enabled', 'Connecté · demandes administrateur activées')
                      : _t('Connected · requests disabled or incomplete configuration', 'Connecté · demandes désactivées ou configuration incomplète')),
          onTap: () => _showConfiguration(service),
          trailing: IconButton(
            onPressed: () => _showConfiguration(service),
            tooltip: _t('Connection settings', 'Paramètres de connexion'),
            icon: Icon(_status[service]?['connected'] == true
              ? Icons.check_circle_outline : Icons.settings_outlined),
          ),
        )),
      ],
      Text(_t('Only request content you are entitled to obtain. The configured service handles search, quality and transfer.',
        'Demandez uniquement les contenus que vous êtes autorisé à obtenir. Le service configuré gère la recherche, la qualité et le transfert.')),
    ],
  );
}

class _IntegrationDialog extends StatefulWidget {
  const _IntegrationDialog({
    required this.service, required this.transport, required this.session,
    required this.unlock, required this.language,
  });
  final String service;
  final NativeTransport transport;
  final String session;
  final String unlock;
  final String language;
  @override
  State<_IntegrationDialog> createState() => _IntegrationDialogState();
}

class _IntegrationDialogState extends State<_IntegrationDialog> {
  final _url = TextEditingController();
  final _credential = TextEditingController();
  final _username = TextEditingController();
  final _root = TextEditingController();
  final _quality = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = true;
  bool _loaded = false;
  bool _configured = false;
  bool _managed = false;
  bool _allowHTTP = false;
  bool _enableRequests = false;
  String _savedUrl = '';
  List<String> _rootFolders = [];
  Map<int, String> _qualityProfiles = {};
  bool _loadingOptions = false;
  String? _message;
  bool get _qbit => widget.service == 'qbittorrent';
  bool get _arr => widget.service == 'sonarr' || widget.service == 'radarr';
  String get _base => '/api/v1/admin/integrations/${widget.service}';
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _credential.clear();
    for (final controller in [_url, _credential, _username, _root, _quality]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final result = await widget.transport.request('GET', '$_base/configuration',
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final data = result['body'];
      if (result['status'] != 200 || data is! Map) {
        setState(() => _message = _error(result['status']));
        return;
      }
      _url.text = data['url']?.toString() ?? '';
      _savedUrl = _url.text;
      _username.text = data['username']?.toString() ?? '';
      _root.text = data['root_folder']?.toString() ?? '';
      final quality = data['quality_profile_id'];
      _quality.text = quality is int && quality > 0 ? '$quality' : '';
      setState(() {
        _loaded = true;
        _configured = data['configured'] == true;
        _managed = data['managed_by_environment'] == true;
        _allowHTTP = data['allow_private_http'] == true;
        _enableRequests = data['enable_requests'] == true;
      });
    } catch (_) {
      if (mounted) setState(() => _message = _error(null));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadOptions() async {
    if (_busy || _loadingOptions || !_configured || _url.text.trim() != _savedUrl) return;
    setState(() { _loadingOptions = true; _message = null; });
    try {
      final result = await widget.transport.request('GET', '$_base/options',
        session: widget.session, unlock: widget.unlock);
      if (!mounted || _url.text.trim() != _savedUrl) return;
      final data = result['body'];
      if (result['status'] != 200 || data is! Map ||
          data['root_folders'] is! List || data['quality_profiles'] is! List) {
        setState(() => _message = _error(result['status']));
        return;
      }
      final roots = (data['root_folders'] as List).whereType<String>().toSet().toList();
      final profiles = <int, String>{};
      for (final row in (data['quality_profiles'] as List).whereType<Map>()) {
        if (row['id'] is int && row['name'] is String) {
          profiles[row['id'] as int] = row['name'] as String;
        }
      }
      setState(() {
        _rootFolders = roots;
        _qualityProfiles = profiles;
        if (roots.isEmpty || profiles.isEmpty) {
          _message = _t('Create a root folder and a quality profile in the service first.',
            'Créez d’abord un dossier racine et un profil qualité dans le service.');
        }
      });
    } catch (_) {
      if (mounted) setState(() => _message = _error(null));
    } finally {
      if (mounted) setState(() => _loadingOptions = false);
    }
  }

  String _error(Object? status) => switch (status) {
    400 => _t('Invalid settings. Check the URL and fields.', 'Paramètres invalides. Vérifiez l’adresse et les champs.'),
    401 || 403 => _t('Unlock your administrator profile again.', 'Déverrouillez à nouveau votre profil administrateur.'),
    404 => _t('Update the Lartheca server first.', 'Mettez d’abord à jour le serveur Lartheca.'),
    409 => _t('Managed by the server environment.', 'Configuration gérée par le serveur.'),
    429 => _t('A connection test is already running.', 'Un test de connexion est déjà en cours.'),
    _ => _t('Connection failed. Check the address, credentials and server network.', 'Connexion échouée. Vérifiez l’adresse, les identifiants et le réseau du serveur.'),
  };

  Future<void> _submit(String method) async {
    if (_busy || !_loaded || _managed) return;
    if (method != 'DELETE' && !(_form.currentState?.validate() ?? false)) return;
    if (method == 'DELETE') {
      final confirm = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(_t('Remove connection?', 'Supprimer la connexion ?')),
        content: Text(_t('This removes the saved settings from Lartheca, not from the service.',
          'Les paramètres seront supprimés de Lartheca, pas du service.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_t('Cancel', 'Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(_t('Remove', 'Supprimer'))),
        ],
      ));
      if (!mounted || confirm != true) return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      final body = method == 'DELETE' ? '' : jsonEncode({
        'url': _url.text.trim(),
        'credential': _credential.text,
        if (_qbit) 'username': _username.text.trim(),
        if (_arr) 'root_folder': _root.text.trim(),
        if (_arr) 'quality_profile_id': int.tryParse(_quality.text.trim()) ?? 0,
        'allow_private_http': _allowHTTP,
        if (_arr) 'enable_requests': _enableRequests,
      });
      final result = await widget.transport.request(method,
        '$_base/${method == 'POST' ? 'test' : 'configuration'}',
        body: body, session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      if (result['status'] == 204) {
        if (method == 'POST') {
          setState(() => _message = _t('Connection successful.', 'Connexion réussie.'));
        } else {
          _credential.clear();
          Navigator.pop(context, true);
        }
      } else {
        setState(() => _message = _error(result['status']));
      }
    } catch (_) {
      if (mounted) setState(() => _message = _error(null));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _required(String? value) => (value == null || value.trim().isEmpty)
      ? _t('Required', 'Obligatoire') : null;

  @override
  Widget build(BuildContext context) {
    final name = _qbit ? 'qBittorrent' : widget.service[0].toUpperCase()+widget.service.substring(1);
    final port = switch (widget.service) {
      'sonarr' => 8989, 'radarr' => 7878, 'prowlarr' => 9696, _ => 8080,
    };
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(_t('Connect $name', 'Connecter $name')),
        content: SizedBox(width: 460, child: SingleChildScrollView(child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_busy) const LinearProgressIndicator(),
            if (_managed)
              Text(_t('This connection is managed by the server environment and is read-only here.',
                'Cette connexion est gérée par les variables d’environnement du serveur et ne peut pas être modifiée ici.')),
            if (_loaded && !_managed) ...[
              Text(_t('Use an address reachable from the Lartheca server. In Docker, localhost means the server container.',
                'Utilisez une adresse accessible depuis le serveur Lartheca. Dans Docker, localhost désigne le conteneur du serveur.')),
              const SizedBox(height: 12),
              TextFormField(controller: _url, enabled: !_busy && !_loadingOptions, onChanged: (_) {
                setState(() { _rootFolders = []; _qualityProfiles = {}; });
              }, validator: (value) {
                final uri = Uri.tryParse(value?.trim() ?? '');
                return uri == null || !uri.hasAuthority || uri.host.isEmpty ||
                    (uri.scheme != 'http' && uri.scheme != 'https') ||
                    uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment
                    ? _t('Enter an HTTP or HTTPS base URL.', 'Saisissez une adresse HTTP ou HTTPS.') : null;
              }, decoration: InputDecoration(labelText: _t('Service URL', 'Adresse du service'),
                hintText: 'http://192.168.1.10:$port', border: const OutlineInputBorder())),
              if (_qbit) ...[
                const SizedBox(height: 12),
                TextFormField(controller: _username, enabled: !_busy, validator: _required,
                  decoration: InputDecoration(labelText: _t('Web UI username', 'Identifiant Web UI'), border: const OutlineInputBorder())),
              ],
              const SizedBox(height: 12),
              TextFormField(controller: _credential, enabled: !_busy, validator: _configured ? null : _required,
                obscureText: true, autocorrect: false, enableSuggestions: false,
                decoration: InputDecoration(labelText: _qbit ? _t('Web UI password', 'Mot de passe Web UI') : _t('API key', 'Clé API'),
                  helperText: _configured ? _t('Leave blank to keep the saved credential if the address is unchanged.', 'Laissez vide pour conserver la clé si l’adresse reste identique.') : null,
                  border: const OutlineInputBorder())),
              if (_arr) ...[
                const SizedBox(height: 12),
                if (_configured) OutlinedButton.icon(
                  onPressed: _busy || _loadingOptions || _url.text.trim() != _savedUrl ? null : _loadOptions,
                  icon: const Icon(Icons.refresh),
                  label: Text(_t('Load folders and quality profiles', 'Charger les dossiers et profils qualité'))),
                if (_loadingOptions) const LinearProgressIndicator(),
                if (_rootFolders.isNotEmpty)
                  DropdownButton<String>(
                    isExpanded: true,
                    hint: Text(_t('Select a root folder', 'Choisir un dossier racine')),
                    value: _rootFolders.contains(_root.text) ? _root.text : null,
                    items: [for (final root in _rootFolders) DropdownMenuItem(value: root, child: Text(root, overflow: TextOverflow.ellipsis))],
                    onChanged: _busy ? null : (value) {
                      if (value != null) setState(() => _root.text = value);
                    },
                  ),
                TextFormField(controller: _root, enabled: !_busy, onChanged: (_) => setState(() {}), validator: _enableRequests ? _required : null, decoration: InputDecoration(
                  labelText: _enableRequests ? _t('Root folder', 'Dossier racine') : _t('Root folder (optional)', 'Dossier racine (facultatif)'), border: const OutlineInputBorder())),
                const SizedBox(height: 12),
                if (_qualityProfiles.isNotEmpty)
                  DropdownButton<int>(
                    isExpanded: true,
                    hint: Text(_t('Select a quality profile', 'Choisir un profil qualité')),
                    value: _qualityProfiles.containsKey(int.tryParse(_quality.text)) ? int.tryParse(_quality.text) : null,
                    items: [for (final entry in _qualityProfiles.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis))],
                    onChanged: _busy ? null : (value) {
                      if (value != null) setState(() => _quality.text = '$value');
                    },
                  ),
                TextFormField(controller: _quality, enabled: !_busy, onChanged: (_) => setState(() {}), keyboardType: TextInputType.number,
                  validator: (value) => (_enableRequests || (value?.trim().isNotEmpty ?? false)) &&
                    ((int.tryParse(value?.trim() ?? '') ?? 0) <= 0) ? _t('Enter a positive ID.', 'Saisissez un ID positif.') : null,
                  decoration: InputDecoration(labelText: _enableRequests ? _t('Quality profile ID', 'ID du profil qualité') : _t('Quality profile ID (optional)', 'ID du profil qualité (facultatif)'), border: const OutlineInputBorder())),
              ],
              if (_arr) SwitchListTile(contentPadding: EdgeInsets.zero, value: _enableRequests,
                onChanged: _busy ? null : (value) => setState(() => _enableRequests = value),
                title: Text(_t('Enable administrator requests', 'Autoriser les demandes de contenu')),
                subtitle: Text(_t('Select an existing root folder and quality profile in the service. Only authorized content may be requested.', 'Renseignez un dossier racine et un profil qualité existants dans le service. Demandez uniquement les contenus autorisés.'))),
              CheckboxListTile(contentPadding: EdgeInsets.zero, value: _allowHTTP,
                onChanged: _busy ? null : (value) => setState(() => _allowHTTP = value ?? false),
                title: Text(_t('Allow HTTP on a trusted private network', 'Autoriser HTTP sur un réseau privé de confiance')),
                subtitle: Text(_t('Prefer HTTPS. HTTP transmits credentials without encryption.', 'Préférez HTTPS. HTTP transmet les identifiants sans chiffrement.'))),
            ],
            if (_message != null) ...[const SizedBox(height: 12), Text(_message!)],
          ]),
        ))),
        actions: [
          if (_configured && !_managed)
            TextButton(onPressed: _busy ? null : () => _submit('DELETE'), child: Text(_t('Remove', 'Supprimer'))),
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(_t('Close', 'Fermer'))),
          if (_loaded && !_managed) ...[
            OutlinedButton(onPressed: _busy ? null : () => _submit('POST'), child: Text(_t('Test connection', 'Tester la connexion'))),
            FilledButton(onPressed: _busy ? null : () => _submit('PUT'), child: Text(_t('Save', 'Enregistrer'))),
          ],
        ],
      ),
    );
  }
}
