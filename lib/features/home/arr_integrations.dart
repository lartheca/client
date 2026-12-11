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
  static const _services = ['prowlarr', 'sonarr', 'radarr'];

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
    final prefix = 'LARTHECA_${service.toUpperCase()}_';
    final name = service[0].toUpperCase() + service.substring(1);
    final port = service == 'prowlarr' ? 9696 : service == 'sonarr' ? 8989 : 7878;
    final settings = [
      '${prefix}URL=http://127.0.0.1:$port',
      '${prefix}API_KEY=…',
      if (service != 'prowlarr') ...[
        '${prefix}ROOT_FOLDER=…',
        '${prefix}QUALITY_PROFILE_ID=…',
      ],
    ];
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t('Connect $name', 'Connecter $name')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_t(
                'This version requires configuration on the Lartheca server. Open the service settings and find its API key under Settings > General.',
                'Cette version exige une configuration sur le serveur Lartheca. Ouvrez les paramètres du service et récupérez sa clé API dans Paramètres > Général.',
              )),
              const SizedBox(height: 12),
              Text(_t(
                'Set these environment variables for the server process (the address below is an example):',
                'Définissez ces variables d’environnement pour le processus serveur (l’adresse ci-dessous est un exemple) :',
              )),
              const SizedBox(height: 8),
              SelectableText(settings.join('\n')),
              const SizedBox(height: 12),
              Text(_t(
                'Use the actual address reachable from the server. If running in Docker, localhost refers to the Lartheca container. Prefer HTTPS; non-loopback HTTP requires LARTHECA_ARR_ALLOW_HTTP=true on a trusted private network.',
                'Utilisez l’adresse réellement accessible depuis le serveur. Dans Docker, localhost désigne le conteneur Lartheca. Préférez HTTPS ; le HTTP hors boucle locale nécessite LARTHECA_ARR_ALLOW_HTTP=true sur un réseau privé de confiance.',
              )),
              const SizedBox(height: 8),
              Text(_t(
                'Restart the Lartheca server after configuration, then test the connection here. Never share your API key.',
                'Redémarrez le serveur Lartheca après configuration, puis testez la connexion ici. Ne partagez jamais votre clé API.',
              )),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_t('Close', 'Fermer')),
          ),
        ],
      ),
    );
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
      Text(_t('Configure addresses and credentials on the server. API keys never leave it.',
        'Configurez les adresses et les clés API sur le serveur. Les clés API ne quittent jamais celui-ci.')),
      if (_busy) const LinearProgressIndicator(),
      for (final service in _services) ...[
        Card(child: ListTile(
          leading: Icon(service == 'prowlarr' ? Icons.manage_search :
            service == 'sonarr' ? Icons.tv : Icons.movie_outlined),
          title: Text(service[0].toUpperCase()+service.substring(1)),
          subtitle: Text(_status[service] == null
            ? _t('Checking…', 'Vérification…')
            : _status[service]!['error'] == true
              ? _t('API unavailable or access denied.', 'API indisponible ou accès refusé.')
              : _status[service]!['configured'] != true
                ? _t('Not configured on the server.', 'Non configuré sur le serveur.')
                : _status[service]!['connected'] != true
                  ? _t('Connection failed.', 'Connexion échouée.')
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
