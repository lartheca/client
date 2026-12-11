import 'package:flutter/material.dart';
import '../../core/api/native_transport.dart';

/// The public health endpoint provides only the server version and engine status.
class ServerHealthCard extends StatefulWidget {
  const ServerHealthCard({super.key, required this.transport, required this.language});
  final NativeTransport transport;
  final String language;
  @override
  State<ServerHealthCard> createState() => _ServerHealthCardState();
}

class _ServerHealthCardState extends State<ServerHealthCard> {
  bool _loading = true;
  Map<String, Object?>? _health;
  String? _error;
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() { _loading = true; _error = null; _health = null; });
    try {
      final result = await widget.transport.request('GET', '/api/v1/health');
      if (!mounted) return;
      final data = result['body'];
      setState(() {
        if ((result['status'] == 200 || result['status'] == 503) &&
            data is Map && const ['ok', 'degraded'].contains(data['status']) &&
            const ['up', 'down'].contains(data['engine']) && data['version'] is String) {
          _health = Map<String, Object?>.from(data);
        } else {
          _error = _t('Health endpoint unavailable.', 'État du serveur indisponible.');
        }
      });
    } catch (_) {
      if (mounted) setState(() => _error = _t('Server connection unavailable.', 'Connexion au serveur indisponible.'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(child: Column(children: [
    ListTile(leading: const Icon(Icons.monitor_heart_outlined),
      title: Text(_t('Server health', 'État du serveur')),
      trailing: IconButton(onPressed: _loading ? null : _refresh,
        icon: const Icon(Icons.refresh), tooltip: _t('Refresh', 'Actualiser'))),
    if (_loading) const LinearProgressIndicator(),
    if (_error != null) ListTile(title: Text(_error!)),
    if (_health case final health?) ...[
      ListTile(title: Text(_t('Server version', 'Version du serveur')),
        trailing: Text(health['version'] as String)),
      ListTile(leading: Icon(health['status'] == 'ok' ? Icons.check_circle_outline : Icons.warning_amber),
        title: Text(_t('Server', 'Serveur')),
        subtitle: Text(health['status'] == 'ok' ? _t('Operational', 'Opérationnel') : _t('Degraded', 'Dégradé'))),
      ListTile(leading: Icon(health['engine'] == 'up' ? Icons.check_circle_outline : Icons.warning_amber),
        title: Text(_t('Media engine', 'Moteur multimédia')),
        subtitle: Text(health['engine'] == 'up' ? _t('Available', 'Disponible') : _t('Unavailable', 'Indisponible'))),
    ],
    Padding(padding: const EdgeInsets.all(12), child: Text(_t(
      'CPU, GPU, storage and active streams are not exposed by this health endpoint.',
      'Le CPU, le GPU, le stockage et les lectures actives ne sont pas exposés par cette API.'))),
  ]));
}
