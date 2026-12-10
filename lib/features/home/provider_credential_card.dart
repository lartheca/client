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
  bool _editing = false;
  String? _testStatus;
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
      _testStatus = null;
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
          _editing = false;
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

  Future<void> _testConnection() async {
    if (_busy || _configured != true) return;
    setState(() {
      _busy = true;
      _message = null;
      _testStatus = null;
    });
    try {
      final result = await widget.transport.request(
        'POST', '/api/v1/providers/${widget.provider}/test',
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      final data = result['body'];
      setState(() {
        if (result['status'] == 200 && data is Map<Object?, Object?>) {
          final status = data['status'];
          _testStatus = status is String ? status : 'unavailable';
          _message = switch (_testStatus) {
            'valid' => 'The provider accepted your credential.',
            'invalid' => 'The provider rejected your credential.',
            'rate_limited' => 'Provider rate limit reached. Try again later.',
            'not_configured' => 'No credential is stored.',
            _ => 'Provider unavailable. Try again later.',
          };
          if (_testStatus == 'not_configured') _configured = false;
        } else {
          _message = switch (result['status']) {
            401 || 403 => 'Unlock your administrator profile again.',
            429 => 'Too many tests. Try again later.',
            _ => 'Connection test failed (HTTP ${result['status'] ?? 'unavailable'}). Check the server.',
          };
        }
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Connection test unavailable.');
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

  void _cancelEdit() {
    _key.clear();
    setState(() => _editing = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = switch (_configured) {
      true => switch (_testStatus) {
        'valid' => 'Connection valid',
        'invalid' => 'Credential rejected',
        'rate_limited' => 'Rate limited',
        'unavailable' => 'Provider unavailable',
        _ => 'Saved · not tested',
      },
      false => 'Not configured',
      null => _busy ? 'Checking…' : 'Status unavailable',
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(widget.provider == 'tmdb'
                      ? Icons.movie_outlined : Icons.image_outlined,
                    color: colors.onSecondaryContainer),
                ),
                const SizedBox(width: 14),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.name, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(widget.description, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 8),
                    Row(children: [
                      Icon(_configured == true ? Icons.lock_outline
                          : Icons.info_outline, size: 16,
                        color: colors.onSurfaceVariant),
                      const SizedBox(width: 6),
                      Flexible(child: Text(status,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant))),
                    ]),
                  ],
                )),
                IconButton(
                  onPressed: _busy ? null : _refresh,
                  tooltip: 'Refresh credential status',
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (_editing) ...[
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 8),
              Text(_configured == true
                ? 'Replace the existing credential'
                : 'Add your personal API credential',
                style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Text('The credential is encrypted on the server and never displayed again.',
                style: theme.textTheme.bodySmall),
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
                  prefixIcon: Icon(Icons.key_outlined),
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _key,
                  builder: (context, value, child) => FilledButton(
                    onPressed: _busy || _configured == null || value.text.trim().isEmpty
                        ? null : () => _operate('PUT'),
                    child: const Text('Save securely'),
                  ),
                ),
                TextButton(onPressed: _busy ? null : _cancelEdit,
                  child: const Text('Cancel')),
              ]),
            ] else ...[
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(
                  onPressed: _busy || _configured == null
                      ? null : () => setState(() => _editing = true),
                  icon: Icon(_configured == true ? Icons.edit_outlined : Icons.add),
                  label: Text(_configured == true ? 'Replace key' : 'Configure'),
                ),
                if (_configured == true)
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _testConnection,
                    icon: const Icon(Icons.network_check),
                    label: const Text('Test connection'),
                  ),
                if (_configured == true)
                  TextButton(
                    onPressed: _busy ? null : _remove,
                    child: Text('Remove', style: TextStyle(color: colors.error)),
                  ),
              ]),
            ],
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(_message!, style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}
