import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/api/native_transport.dart';

/// Reauthentication for the private space. Tokens stay in memory and never
/// enter the ordinary catalogue, artwork cache, or persistent preferences.
class PrivateUnlockPanel extends StatefulWidget {
  const PrivateUnlockPanel({super.key, required this.transport,
    required this.session, required this.unlock, required this.language});
  final NativeTransport transport;
  final String session, unlock, language;

  @override
  State<PrivateUnlockPanel> createState() => _PrivateUnlockPanelState();
}

class _PrivateUnlockPanelState extends State<PrivateUnlockPanel>
    with WidgetsBindingObserver {
  final _pin = TextEditingController();
  Timer? _timer;
  String? _token, _error;
  bool _busy = false;
  int _generation = 0;
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> _revoke(String token, NativeTransport transport,
      String session, String unlock) async {
    try {
      await transport.request('POST', '/api/v1/profile/private-unlock/lock',
        session: session, unlock: unlock, body: jsonEncode({'token': token}));
    } catch (_) {
      // The server's absolute deadline remains in effect if offline.
    }
  }

  void _lock() {
    ++_generation;
    _timer?.cancel();
    final token = _token;
    final transport = widget.transport;
    final session = widget.session;
    final unlock = widget.unlock;
    _pin.clear();
    setState(() { _token = null; _busy = false; _error = null; });
    if (token != null) unawaited(_revoke(token, transport, session, unlock));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && mounted) _lock();
  }

  @override
  void didUpdateWidget(covariant PrivateUnlockPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session || oldWidget.unlock != widget.unlock ||
        oldWidget.transport != widget.transport) {
      final token = _token;
      if (token != null) unawaited(_revoke(token, oldWidget.transport,
        oldWidget.session, oldWidget.unlock));
      ++_generation;
      _timer?.cancel();
      _pin.clear();
      _token = null;
      _error = null;
      _busy = false;
    }
  }

  Future<void> _open() async {
    if (_busy || _pin.text.length < 4) return;
    final generation = ++_generation;
    final transport = widget.transport;
    final session = widget.session;
    final unlock = widget.unlock;
    final pin = _pin.text;
    _pin.clear();
    setState(() { _busy = true; _error = null; });
    try {
      final result = await transport.request('POST', '/api/v1/profile/private-unlock/open',
        session: session, unlock: unlock, body: jsonEncode({'pin': pin}));
      final data = result['body'];
      final token = data is Map ? data['token'] : null;
      if (!mounted || generation != _generation) {
        if (result['status'] == 200 && token is String) {
          unawaited(_revoke(token, transport, session, unlock));
        }
        return;
      }
      final expires = data is Map && data['expires_at'] is String
        ? DateTime.tryParse(data['expires_at'] as String) : null;
      if (result['status'] != 200 || token is! String || expires == null ||
          !expires.isAfter(DateTime.now())) {
        throw StateError('Private unlock denied');
      }
      setState(() => _token = token);
      _timer = Timer.periodic(const Duration(seconds: 15), (_) async {
        if (!mounted || generation != _generation) return;
        if (!expires.isAfter(DateTime.now())) {
          _lock();
          return;
        }
        try {
          final check = await transport.request('POST', '/api/v1/profile/private-unlock/status',
            session: session, unlock: unlock, body: jsonEncode({'token': token}));
          if (mounted && generation == _generation && check['status'] != 204) _lock();
        } catch (_) {
          if (mounted && generation == _generation) _lock();
        }
      });
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _error =
        _t('Private access denied or unavailable.', 'Accès privé refusé ou indisponible.'));
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    ++_generation;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    final token = _token;
    if (token != null) unawaited(_revoke(token, widget.transport, widget.session, widget.unlock));
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Card(child: Padding(
    padding: const EdgeInsets.all(24),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ListTile(contentPadding: EdgeInsets.zero,
        leading: Icon(_token == null ? Icons.lock_outline : Icons.lock_open),
        title: Text(_t('Private space', 'Espace privé')),
        subtitle: Text(_token == null
          ? _t('Re-enter your profile PIN to unlock this space for 10 minutes.',
            'Saisissez à nouveau le PIN du profil pour déverrouiller cet espace pendant 10 minutes.')
          : _t('Private reauthentication confirmed. The private catalogue is not enabled.',
            'Déverrouillage privé confirmé. Le catalogue privé n’est pas activé.'))),
      if (_token == null) ...[
        SizedBox(width: 320, child: TextField(controller: _pin,
          obscureText: true, keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)],
          decoration: InputDecoration(labelText: _t('Profile PIN', 'PIN du profil')),
          enabled: !_busy, onSubmitted: (_) => _open())),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : _open, child: Text(_t('Unlock', 'Déverrouiller'))),
      ] else
        OutlinedButton.icon(onPressed: _lock, icon: const Icon(Icons.lock),
          label: Text(_t('Lock private space', 'Verrouiller l’espace privé'))),
      if (_busy) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
    ]),
  ));
}
