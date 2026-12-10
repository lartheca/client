import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';

class ProviderCredentialCard extends StatefulWidget {
  const ProviderCredentialCard({
    super.key,
    required this.provider,
    required this.name,
    required this.description,
    required this.transport,
    required this.session,
    required this.unlock,
  });

  final String provider;
  final String name;
  final String description;
  final NativeTransport transport;
  final String session;
  final String unlock;

  @override
  State<ProviderCredentialCard> createState() => _ProviderCredentialCardState();
}

class _ProviderCredentialCardState extends State<ProviderCredentialCard> {
  final _key = TextEditingController();
  bool _busy = false;
  bool? _configured;
  String? _message;

  String get _path => '/api/v1/providers/${widget.provider}/credential';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _key.clear();
    _key.dispose();
    super.dispose();
  }

  Future<void> _refresh() => _operate('GET');

  Future<void> _operate(String method) async {
    if (_busy) return;
    if (method == 'PUT' && _key.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final body = method == 'PUT'
          ? jsonEncode({'credential': _key.text.trim()})
          : '';
      _key.clear();
      final response = await widget.transport.request(
        method, _path, body: body,
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      final data = response['body'];
      setState(() {
        if (method == 'GET' && response['status'] == 200 &&
            data is Map<Object?, Object?> && data['configured'] is bool) {
          _configured = data['configured'] as bool;
        } else if (method != 'GET' && response['status'] == 204) {
          _configured = method == 'PUT';
          _message = method == 'PUT'
              ? 'Saved securely. Connection not tested.'
              : 'Credential removed.';
        } else {
          _configured = null;
          _message = switch (response['status']) {
            401 || 403 => 'Unlock your administrator profile again.',
            _ => 'Credential operation failed (HTTP ${response['status'] ?? 'unavailable'}). Refresh to check the status.',
          };
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _configured = null;
          _message = 'Server unavailable. Refresh to check the status.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${widget.name} credential?'),
        content: const Text('The stored API credential will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove')),
        ],
      ),
    );
    if (mounted && confirmed == true) await _operate('DELETE');
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.name, style: Theme.of(context).textTheme.titleLarge),
          Text(widget.description),
          const SizedBox(height: 8),
          Text(switch (_configured) {
            true => 'Credential stored · not validated',
            false => 'Not configured',
            null => 'Status unknown',
          }),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: 4096,
            enabled: !_busy && _configured != null,
            decoration: const InputDecoration(
              labelText: 'API key or token',
              border: OutlineInputBorder(),
            ),
          ),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton(
              onPressed: _busy || _configured == null ? null : () => _operate('PUT'),
              child: const Text('Save credential'),
            ),
            OutlinedButton(
              onPressed: _busy || _configured != true ? null : _remove,
              child: const Text('Remove credential'),
            ),
            TextButton(onPressed: _busy ? null : _refresh,
              child: const Text('Refresh')),
          ]),
          if (_busy) const LinearProgressIndicator(),
          if (_message != null) Text(_message!),
        ],
      ),
    ),
  );
}
