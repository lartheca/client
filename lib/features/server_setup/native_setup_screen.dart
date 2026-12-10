import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/native_transport.dart';
import '../../core/appearance/server_appearance.dart';
import '../home/native_home_screen.dart';
import '../home/profile_avatars.dart';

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
  ServerAppearance _appearance = ServerAppearance.defaults();
  bool _busy = false;
  bool _restorePending = true;
  bool _savedServer = false;
  bool _connected = false;
  bool _created = false;
  bool _signIn = true;
  String? _session;
  String? _unlock;
  List<Map<String, Object?>> _profiles = [];
  String? _selected;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _restore();
    });
  }

  Future<void> _refreshProfiles(String session) async {
    try {
      final result = await widget.transport.request('GET', '/api/v1/profiles', session: session);
      if (!mounted || _session != session || _unlock != null) return;
      final body = result['body'];
      if (result['status'] == 200 && body is List) {
        setState(() {
          _profiles = body.whereType<Map>().map((p) => Map<String, Object?>.from(p)).toList();
          if (!_profiles.any((p) => p['id'] == _selected)) {
            _selected = null;
            _pin.clear();
          }
        });
      }
    } catch (_) {
      // Retain the last directory if the server is temporarily unreachable.
    }
  }

  Future<void> _refreshAppearance(String session) async {
    try {
      final result = await widget.transport.request(
        'GET', '/api/v1/appearance', session: session,
      );
      final appearance = ServerAppearance.parse(result['body']);
      if (mounted && _session == session && result['status'] == 200 && appearance != null) {
        setState(() => _appearance = appearance);
      }
    } catch (_) {
      // Older servers and temporary outages retain the current appearance.
    }
  }

  Future<void> _restore() async {
    await _run(() async {
      final saved = await widget.transport.restore();
      if (!mounted) return;
      if (saved == null) {
        setState(() => _restorePending = false);
        return;
      }
      final token = saved['session'] ?? '';
      _email.text = saved['email'] ?? '';
      if (token.isEmpty) {
        setState(() {
          _savedServer = true;
          _connected = true;
          _created = true;
          _restorePending = false;
        });
        return;
      }
      final response = await widget.transport.request(
        'GET', '/api/v1/profiles', session: token,
      );
      if (!mounted) return;
      if (response['status'] == 401) {
        await widget.transport.clearSession();
        if (!mounted) return;
        setState(() {
          _savedServer = true;
          _connected = true;
          _created = true;
          _restorePending = false;
          _message = 'Your session expired. Please sign in again.';
        });
        return;
      }
      if (response['status'] != 200 || response['body'] is! List) {
        setState(() => _message = 'Unable to restore the session. Retry when the server is available.');
        return;
      }
      final values = response['body'] as List<Object?>;
      setState(() {
        _savedServer = true;
        _connected = true;
        _created = true;
        _restorePending = false;
        _session = token;
        _profiles = values.whereType<Map<Object?, Object?>>()
            .map((p) => Map<String, Object?>.from(p)).toList();
      });
      await _refreshAppearance(token);
    });
  }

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
          _signIn = true;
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
        if (_created) _signIn = true;
        _message = _created
            ? 'Administrator created. You can now sign in.'
            : 'Setup failed. Check the ticket and account details.';
      });
    });
  }

  bool _acceptingInvitation = false;

  Future<void> _acceptTicket({required bool invitation}) async {
    if (_device.text.trim().isEmpty || (invitation &&
        (_email.text.trim().isEmpty || _password.text.length < 12 ||
         _profile.text.trim().isEmpty ||
         (_pin.text.isNotEmpty && !RegExp(r'^[0-9]{4,12}
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _message = 'Enter your email and password.');
      return;
    }
    await _run(() async {
      final response = await widget.transport.request(
        'POST', '/api/v1/session',
        body: jsonEncode({'email': _email.text.trim(), 'password': _password.text}),
      );
      if (!mounted) return;
      _password.clear();
      final body = response['body'];
      if (response['status'] != 201 || body is! Map || body['session_token'] is! String) {
        setState(() => _message = 'Sign-in failed. Check credentials and device approval.');
        return;
      }
      final token = body['session_token'] as String;
      await widget.transport.remember(token, _email.text.trim());
      if (!mounted) return;
      final profiles = await widget.transport.request('GET', '/api/v1/profiles', session: token);
      if (!mounted) return;
      final values = profiles['body'];
      if (profiles['status'] != 200 || values is! List) {
        if (profiles['status'] == 401) {
          await widget.transport.clearSession();
          if (mounted) setState(() => _message = 'Session rejected. Please sign in again.');
        } else if (mounted) {
          setState(() {
            _connected = false;
            _restorePending = true;
            _message = 'Unable to load profiles. Your session is saved; retry the connection.';
          });
        }
        return;
      }
      setState(() {
        _savedServer = true;
        _created = true;
        _session = token;
        _profiles = values.whereType<Map>().map((p) => Map<String, Object?>.from(p)).toList();
      });
      await _refreshAppearance(token);
    });
  }

  Future<void> _unlockProfile() async {
    final id = _selected;
    final session = _session;
    if (id == null || session == null) return;
    await _run(() async {
      final response = await widget.transport.request(
        'POST', '/api/v1/profiles/${Uri.encodeComponent(id)}/unlock',
        session: session, body: jsonEncode({'pin': _pin.text}),
      );
      if (!mounted) return;
      _pin.clear();
      final body = response['body'];
      setState(() {
        if (response['status'] == 200 && body is Map && body['unlock_token'] is String) {
          _unlock = body['unlock_token'] as String;
        } else {
          _message = 'Profile unlock failed. Check your PIN.';
        }
      });
    });
  }

  Future<void> _logout() async {
    await _run(() async {
      final session = _session;
      if (session != null) {
        final response = await widget.transport.request('DELETE', '/api/v1/session', session: session);
        if (response['status'] != 204 && response['status'] != 401) {
          if (mounted) setState(() => _message = 'Server sign-out failed. Try again.');
          return;
        }
      }
      await widget.transport.clearSession();
      if (!mounted) return;
      setState(() {
        _session = null;
        _unlock = null;
        _selected = null;
        _profiles = [];
        _appearance = ServerAppearance.defaults();
        _pin.clear();
        _password.clear();
      });
    });
  }

  Widget _profileCard(Map<String, Object?> profile) {
    final id = profile['id'] as String;
    final name = profile['name']?.toString() ?? 'Profile';
    final selected = _selected == id;
    final avatarColor = ProfileAvatars.color(profile['avatar']);
    final colors = _appearance.theme(Theme.of(context)).colorScheme;
    return SizedBox(
      width: _appearance.avatarSize + 12,
      child: Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(_appearance.avatarRadius),
          onTap: _busy ? null : () => setState(() {
            _selected = id;
            _pin.clear();
          }),
          child: Column(
            children: [
              AnimatedContainer(
                duration: _appearance.motionDuration(MediaQuery.disableAnimationsOf(context)),
                width: _appearance.avatarSize,
                height: _appearance.avatarSize,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [
                    avatarColor ?? colors.primaryContainer,
                    avatarColor == null ? colors.tertiaryContainer : Color.lerp(avatarColor, Colors.black, 0.18)!,
                  ], begin: Alignment.topLeft, end: Alignment.bottomRight),
                  borderRadius: BorderRadius.circular(_appearance.avatarRadius),
                  border: Border.all(
                    color: selected ? colors.primary : colors.outlineVariant,
                    width: selected ? 3 : 1,
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Text(ProfileAvatars.symbol(profile['avatar'], name),
                      style: TextStyle(fontSize: _appearance.avatarSize * 0.46,
                        color: avatarColor == null ? colors.onPrimaryContainer : Colors.white)),
                    if (profile['pin_required'] == true)
                      Positioned(right: 10, bottom: 10, child: Icon(Icons.lock_outline, size: 18,
                        color: avatarColor == null ? colors.onPrimaryContainer : Colors.white)),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(name, maxLines: 2, overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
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
  Widget build(BuildContext context) {
    final session = _session;
    final unlock = _unlock;
    if (session != null && unlock != null) {
      final name = _profiles.where((p) => p['id'] == _selected).firstOrNull?['name'];
      return NativeHomeScreen(
        transport: widget.transport,
        session: session,
        unlock: unlock,
        profileName: name is String ? name : 'Profile',
        email: _email.text,
        onLock: () {
          setState(() { _unlock = null; _selected = null; });
          _refreshAppearance(session);
          _refreshProfiles(session);
        },
        onSignOut: _logout,
      );
    }
    return Theme(
      data: _appearance.theme(Theme.of(context)),
      child: Builder(builder: (context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: _session != null ? 760 : 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(_appearance.name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineLarge),
                    if (_session != null && _appearance.string('welcome_message', '').isNotEmpty)
                      Text(_appearance.string('welcome_message', ''), textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    if (_restorePending) ...[
                      const Text('Restoring your saved connection'),
                      FilledButton(onPressed: _busy ? null : _restore, child: const Text('Retry connection')),
                    ] else if (!_connected) ...[
                      const Text('Connect using the ticket from your server.'),
                      const SizedBox(height: 16),
                      _field('Server ticket', _ticket, secret: true),
                      FilledButton(onPressed: _busy ? null : _connect, child: const Text('Connect')),
                    ] else ...[
                      if (_unlock != null) ...[
                        const Text('Profile unlocked'),
                        TextButton(onPressed: _busy ? null : () => setState(() {
                          _unlock = null;
                          _selected = null;
                        }), child: const Text('Lock profile')),
                      ] else if (_session != null) ...[
                        Text('Who is watching?', textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 28),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 20,
                          runSpacing: 20,
                          children: [
                            for (final profile in _profiles)
                              if (profile['id'] is String)
                                _profileCard(profile),
                          ],
                        ),
                        if (_selected != null) ...[
                          const SizedBox(height: 24),
                          if (_profiles.any((p) => p['id'] == _selected && p['pin_required'] == true))
                            _field('Profile PIN', _pin, secret: true),
                          FilledButton(
                            onPressed: _busy ? null : _unlockProfile,
                            child: const Text('Continue'),
                          ),
                        ],
                      ] else if (_signIn) ...[
                        _field('Email', _email),
                        _field('Password', _password, secret: true),
                        FilledButton(onPressed: _busy ? null : _login, child: const Text('Sign in')),
                        if (!_created) TextButton(onPressed: _busy ? null : _showTicketOptions, child: const Text('Activate invitation or pairing ticket')),
                        if (!_created) TextButton(
                          onPressed: _busy ? null : () => setState(() { _signIn = false; _acceptingInvitation = false; }),
                          child: const Text('First installation'),
                        ),
                      ] else ...[
                        const SizedBox(height: 16),
                        Text(_acceptingInvitation ? 'Create your account with an invitation.' : 'First installation — use a bootstrap ticket only.'),
                        const SizedBox(height: 16),
                        _field('Email', _email),
                        _field('Password', _password, secret: true),
                        _field('Profile name', _profile),
                        _field(_acceptingInvitation ? 'Profile PIN (optional)' : 'Profile PIN', _pin, secret: true),
                        _field('Device name', _device),
                        FilledButton(onPressed: _busy ? null : () => _acceptingInvitation ? _acceptTicket(invitation: true) : _setup(), child: Text(_acceptingInvitation ? 'Create account' : 'Create administrator')),
                        TextButton(onPressed: _busy ? null : () => setState(() { _signIn = true; _acceptingInvitation = false; }), child: const Text('Back to sign in')),
                      ],
                      if (_session != null) TextButton(onPressed: _busy ? null : _logout, child: const Text('Sign out')),
                      TextButton(
                        onPressed: _busy || _session != null ? null : () => _run(() async {
                          await widget.transport.disconnect();
                          if (!mounted) return;
                          setState(() {
                            _connected = false;
                            _restorePending = _savedServer;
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
      )),
    );
  }
}
).hasMatch(_pin.text))))) {
      setState(() => _message = 'Check the device and account details.');
      return;
    }
    await _run(() async {
      try {
        final response = await widget.transport.redeem(
          invitation ? '/api/v1/invitations/redeem' : '/api/v1/tickets/redeem',
          jsonEncode({
            'device_name': _device.text.trim(),
            'platform': 'macos',
            'shared': false,
            if (invitation) ...{
              'email': _email.text.trim(),
              'password': _password.text,
              'profile_name': _profile.text.trim(),
              'pin': _pin.text,
            },
          }),
        );
        if (!mounted) return;
        if (response['status'] == (invitation ? 201 : 200)) {
          setState(() {
            _created = true;
            _signIn = true;
            _message = 'Access approved. You can now sign in.';
          });
        } else {
          setState(() => _message = 'Ticket rejected. Check its purpose and validity.');
        }
      } finally {
        if (mounted) { _password.clear(); _pin.clear(); }
      }
    });
  }

  Future<void> _showTicketOptions() async {
    final invitation = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Activate access'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(context, true), child: const Text('Create account with invitation')),
          SimpleDialogOption(onPressed: () => Navigator.pop(context, false), child: const Text('Approve this device with pairing ticket')),
        ],
      ),
    );
    if (!mounted || invitation == null) return;
    if (invitation) {
      setState(() { _acceptingInvitation = true; _signIn = false; });
    } else {
      await _acceptTicket(invitation: false);
    }
  }

  Future<void> _login() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _message = 'Enter your email and password.');
      return;
    }
    await _run(() async {
      final response = await widget.transport.request(
        'POST', '/api/v1/session',
        body: jsonEncode({'email': _email.text.trim(), 'password': _password.text}),
      );
      if (!mounted) return;
      _password.clear();
      final body = response['body'];
      if (response['status'] != 201 || body is! Map || body['session_token'] is! String) {
        setState(() => _message = 'Sign-in failed. Check credentials and device approval.');
        return;
      }
      final token = body['session_token'] as String;
      await widget.transport.remember(token, _email.text.trim());
      if (!mounted) return;
      final profiles = await widget.transport.request('GET', '/api/v1/profiles', session: token);
      if (!mounted) return;
      final values = profiles['body'];
      if (profiles['status'] != 200 || values is! List) {
        if (profiles['status'] == 401) {
          await widget.transport.clearSession();
          if (mounted) setState(() => _message = 'Session rejected. Please sign in again.');
        } else if (mounted) {
          setState(() {
            _connected = false;
            _restorePending = true;
            _message = 'Unable to load profiles. Your session is saved; retry the connection.';
          });
        }
        return;
      }
      setState(() {
        _savedServer = true;
        _created = true;
        _session = token;
        _profiles = values.whereType<Map>().map((p) => Map<String, Object?>.from(p)).toList();
      });
      await _refreshAppearance(token);
    });
  }

  Future<void> _unlockProfile() async {
    final id = _selected;
    final session = _session;
    if (id == null || session == null) return;
    await _run(() async {
      final response = await widget.transport.request(
        'POST', '/api/v1/profiles/${Uri.encodeComponent(id)}/unlock',
        session: session, body: jsonEncode({'pin': _pin.text}),
      );
      if (!mounted) return;
      _pin.clear();
      final body = response['body'];
      setState(() {
        if (response['status'] == 200 && body is Map && body['unlock_token'] is String) {
          _unlock = body['unlock_token'] as String;
        } else {
          _message = 'Profile unlock failed. Check your PIN.';
        }
      });
    });
  }

  Future<void> _logout() async {
    await _run(() async {
      final session = _session;
      if (session != null) {
        final response = await widget.transport.request('DELETE', '/api/v1/session', session: session);
        if (response['status'] != 204 && response['status'] != 401) {
          if (mounted) setState(() => _message = 'Server sign-out failed. Try again.');
          return;
        }
      }
      await widget.transport.clearSession();
      if (!mounted) return;
      setState(() {
        _session = null;
        _unlock = null;
        _selected = null;
        _profiles = [];
        _appearance = ServerAppearance.defaults();
        _pin.clear();
        _password.clear();
      });
    });
  }

  Widget _profileCard(Map<String, Object?> profile) {
    final id = profile['id'] as String;
    final name = profile['name']?.toString() ?? 'Profile';
    final selected = _selected == id;
    final avatarColor = ProfileAvatars.color(profile['avatar']);
    final colors = _appearance.theme(Theme.of(context)).colorScheme;
    return SizedBox(
      width: _appearance.avatarSize + 12,
      child: Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(_appearance.avatarRadius),
          onTap: _busy ? null : () => setState(() {
            _selected = id;
            _pin.clear();
          }),
          child: Column(
            children: [
              AnimatedContainer(
                duration: _appearance.motionDuration(MediaQuery.disableAnimationsOf(context)),
                width: _appearance.avatarSize,
                height: _appearance.avatarSize,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [
                    avatarColor ?? colors.primaryContainer,
                    avatarColor == null ? colors.tertiaryContainer : Color.lerp(avatarColor, Colors.black, 0.18)!,
                  ], begin: Alignment.topLeft, end: Alignment.bottomRight),
                  borderRadius: BorderRadius.circular(_appearance.avatarRadius),
                  border: Border.all(
                    color: selected ? colors.primary : colors.outlineVariant,
                    width: selected ? 3 : 1,
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Text(ProfileAvatars.symbol(profile['avatar'], name),
                      style: TextStyle(fontSize: _appearance.avatarSize * 0.46,
                        color: avatarColor == null ? colors.onPrimaryContainer : Colors.white)),
                    if (profile['pin_required'] == true)
                      Positioned(right: 10, bottom: 10, child: Icon(Icons.lock_outline, size: 18,
                        color: avatarColor == null ? colors.onPrimaryContainer : Colors.white)),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(name, maxLines: 2, overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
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
  Widget build(BuildContext context) {
    final session = _session;
    final unlock = _unlock;
    if (session != null && unlock != null) {
      final name = _profiles.where((p) => p['id'] == _selected).firstOrNull?['name'];
      return NativeHomeScreen(
        transport: widget.transport,
        session: session,
        unlock: unlock,
        profileName: name is String ? name : 'Profile',
        email: _email.text,
        onLock: () {
          setState(() { _unlock = null; _selected = null; });
          _refreshAppearance(session);
          _refreshProfiles(session);
        },
        onSignOut: _logout,
      );
    }
    return Theme(
      data: _appearance.theme(Theme.of(context)),
      child: Builder(builder: (context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: _session != null ? 760 : 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(_appearance.name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineLarge),
                    if (_session != null && _appearance.string('welcome_message', '').isNotEmpty)
                      Text(_appearance.string('welcome_message', ''), textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    if (_restorePending) ...[
                      const Text('Restoring your saved connection'),
                      FilledButton(onPressed: _busy ? null : _restore, child: const Text('Retry connection')),
                    ] else if (!_connected) ...[
                      const Text('Connect using the ticket from your server.'),
                      const SizedBox(height: 16),
                      _field('Server ticket', _ticket, secret: true),
                      FilledButton(onPressed: _busy ? null : _connect, child: const Text('Connect')),
                    ] else ...[
                      if (_unlock != null) ...[
                        const Text('Profile unlocked'),
                        TextButton(onPressed: _busy ? null : () => setState(() {
                          _unlock = null;
                          _selected = null;
                        }), child: const Text('Lock profile')),
                      ] else if (_session != null) ...[
                        Text('Who is watching?', textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 28),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 20,
                          runSpacing: 20,
                          children: [
                            for (final profile in _profiles)
                              if (profile['id'] is String)
                                _profileCard(profile),
                          ],
                        ),
                        if (_selected != null) ...[
                          const SizedBox(height: 24),
                          if (_profiles.any((p) => p['id'] == _selected && p['pin_required'] == true))
                            _field('Profile PIN', _pin, secret: true),
                          FilledButton(
                            onPressed: _busy ? null : _unlockProfile,
                            child: const Text('Continue'),
                          ),
                        ],
                      ] else if (_signIn) ...[
                        _field('Email', _email),
                        _field('Password', _password, secret: true),
                        FilledButton(onPressed: _busy ? null : _login, child: const Text('Sign in')),
                        if (!_created) TextButton(
                          onPressed: _busy ? null : () => setState(() => _signIn = false),
                          child: const Text('First installation'),
                        ),
                      ] else ...[
                        const SizedBox(height: 16),
                        const Text('First installation — use a bootstrap ticket only.'),
                        const SizedBox(height: 16),
                        _field('Email', _email),
                        _field('Password', _password, secret: true),
                        _field('Profile name', _profile),
                        _field('Profile PIN', _pin, secret: true),
                        _field('Device name', _device),
                        FilledButton(onPressed: _busy ? null : _setup, child: const Text('Create administrator')),
                        TextButton(onPressed: _busy ? null : () => setState(() => _signIn = true), child: const Text('Back to sign in')),
                      ],
                      if (_session != null) TextButton(onPressed: _busy ? null : _logout, child: const Text('Sign out')),
                      TextButton(
                        onPressed: _busy || _session != null ? null : () => _run(() async {
                          await widget.transport.disconnect();
                          if (!mounted) return;
                          setState(() {
                            _connected = false;
                            _restorePending = _savedServer;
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
      )),
    );
  }
}
