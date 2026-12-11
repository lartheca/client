import 'dart:convert';

import 'package:flutter/material.dart';
import '../../core/api/native_transport.dart';

class PrivateAccountGrant extends StatefulWidget {
  const PrivateAccountGrant({super.key, required this.transport, required this.session,
    required this.unlock, required this.accountId, required this.language, this.onChanged});
  final NativeTransport transport;
  final VoidCallback? onChanged;
  final String session, unlock, accountId, language;

  @override
  State<PrivateAccountGrant> createState() => _PrivateAccountGrantState();
}

class _PrivateAccountGrantState extends State<PrivateAccountGrant> {
  bool? _allowed;
  bool _busy = false;
  String? _error;
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load([bool? allowed]) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await widget.transport.request(allowed == null ? 'GET' : 'PUT',
        '/api/v1/admin/accounts/${Uri.encodeComponent(widget.accountId)}/private-access',
        session: widget.session, unlock: widget.unlock,
        body: allowed == null ? '' : jsonEncode({'allowed': allowed}));
      if (!mounted) return;
      final data = result['body'];
      if (result['status'] != 200 || data is! Map || data['allowed'] is! bool) {
        throw StateError('Grant not confirmed');
      }
      setState(() => _allowed = data['allowed'] as bool);
      if (allowed != null) widget.onChanged?.call();
    } catch (_) {
      if (mounted) setState(() {
        _allowed = null;
        _error = _t('Permission could not be confirmed.', 'Autorisation non confirmée.');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change(bool allowed) async {
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(_t('Private access', 'Accès privé')),
      content: Text(allowed
        ? _t('Confirm that this account may manage access for its eligible adult profiles.',
          'Confirmez que ce compte peut gérer les accès de ses profils adultes éligibles.')
        : _t('Revoking this account also revokes all its profile grants.',
          'Le retrait de cet accès révoque également les autorisations de tous ses profils.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_t('Cancel', 'Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(_t('Confirm', 'Confirmer'))),
      ],
    ));
    if (mounted && confirmed == true) await _load(allowed);
  }

  @override
  Widget build(BuildContext context) => Column(children: [
    SwitchListTile(secondary: const Icon(Icons.lock_outline),
      title: Text(_t('Allow private space', 'Autoriser l’espace privé')),
      subtitle: Text(_t('The main profile must explicitly delegate access. No content is enabled yet.',
        'Le profil principal doit autoriser les profils explicitement. Les contenus restent désactivés.')),
      value: _allowed == true, onChanged: _busy || _allowed == null ? null : _change),
    if (_busy) const LinearProgressIndicator(),
    if (_error != null) ListTile(title: Text(_error!),
      trailing: IconButton(onPressed: _busy ? null : () => _load(), icon: const Icon(Icons.refresh))),
  ]);
}
