import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/native_transport.dart';

class NativeSetupScreen extends StatefulWidget {
  const NativeSetupScreen({super.key, this.transport = const NativeTransport()});

  final NativeTransport transport;

  @override
  State<NativeSetupScreen> createState() => _NativeSetupScreenState();
}

class _NativeSetupScreenState extends State<NativeSetupScreen> {
  final _ticket = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _profile = TextEditingController();
  final _pin = TextEditingController();
  final _device = TextEditingController(text: 'Mac');
  bool _busy = false;
  bool _connected = false;
  bool _created = false;
  String? _message;

  @override
  void dispose() {
    for (final controller in [_ticket, _email, _password, _profile, _pin, _device]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => _message = switch (error.code) {
        'KEYCHAIN' => 'Cannot access the device identity in Keychain.',
        'NATIVE_LIBRARY' => 'The native transport library could not be loaded.',
        _ => 'Connection failed. Check the ticket and server availability.',
      });
    } on MissingPluginException {
      if (mounted) setState(() => _message = 'Native transport is unavailable on this platform.');
    } catch (_) {
      if (mounted) setState(() => _message = 'The operation failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() async {
    final ticket = _ticket.text.trim();
    if (ticket.isEmpty || ticket.length > 8192) {
      setState(() => _message = 'Enter a valid Lartheca ticket.');
      return;
    }
    await _run(() async {
      final connected = await widget.transport.connect(ticket);
      if (!mounted) return;
      setState(() {
        _connected = connected;
        if (connected) {
          _ticket.clear();
        } else {
          _message = 'Connection failed.';
        }
      });
    });
  }

  Future<void> _setup() async {
    if (_email.text.trim().isEmpty ||
        _password.text.length < 12 ||
        _profile.text.trim().isEmpty ||
        _device.text.trim().isEmpty ||
        !RegExp(r'^[0-9]{4,12}$').hasMatch(_pin.text)) {
      setState(() => _message = 'Enter an email, a password of at least 12 characters, a profile and device name, and a 4–12 digit PIN.');
      return;
    }
    await _run(() async {
      final response = await widget.transport.redeem(
        '/api/v1/setup',
        jsonEncode({
          'email': _email.text.trim(),
          'password': _password.text,
          'profile_name': _profile.text.trim(),
          'pin': _pin.text,
          'device_name': _device.text.trim(),
          'platform': 'macos',
          'shared': false,
        }),
      );
      if (!mounted) return;
      setState(() {
        _password.clear();
        _pin.clear();
        _created = response['status'] == 201;
        _message = _created
            ? 'Administrator created. Sign-in will be available in the next build.'
            : 'Setup failed. Check the ticket and account details.';
      });
    });
  }

  Widget _field(String label, TextEditingController controller, {bool secret = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: controller,
          enabled: !_busy,
          obscureText: secret,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Lartheca', style: Theme.of(context).textTheme.headlineLarge),
                    const SizedBox(height: 16),
                    if (!_connected) ...[
                      const Text('Connect using the ticket from your server.'),
                      const SizedBox(height: 16),
                      _field('Server ticket', _ticket, secret: true),
                      FilledButton(onPressed: _busy ? null : _connect, child: const Text('Connect')),
                    ] else ...[
                      const Text('Connected via iroh'),
                      if (!_created) ...[
                        const SizedBox(height: 16),
                        const Text('First installation — use a bootstrap ticket only.'),
                        const SizedBox(height: 16),
                        _field('Email', _email),
                        _field('Password', _password, secret: true),
                        _field('Profile name', _profile),
                        _field('Profile PIN', _pin, secret: true),
                        _field('Device name', _device),
                        FilledButton(onPressed: _busy ? null : _setup, child: const Text('Create administrator')),
                      ],
                      TextButton(
                        onPressed: _busy ? null : () => _run(() async {
                          await widget.transport.disconnect();
                          if (!mounted) return;
                          setState(() {
                            _connected = false;
                            _created = false;
                            _password.clear();
                            _pin.clear();
                          });
                        }),
                        child: const Text('Disconnect'),
                      ),
                    ],
                    if (_busy) const LinearProgressIndicator(),
                    if (_message != null) Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_message!),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
