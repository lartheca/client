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
          trailing: Icon(_status[service]?['connected'] == true ? Icons.check_circle_outline : Icons.info_outline),
        )),
      ],
      Text(_t('Only request content you are entitled to obtain. The configured service handles search, quality and transfer.',
        'Demandez uniquement les contenus que vous êtes autorisé à obtenir. Le service configuré gère la recherche, la qualité et le transfert.')),
    ],
  );
}
