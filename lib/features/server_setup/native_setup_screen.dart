import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/native_transport.dart';
import '../../core/appearance/server_appearance.dart';
import '../../core/appearance/appearance_assets.dart';
import '../../core/design/media_design.dart';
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
  Uint8List? _logo;
  Uint8List? _background;
  AppearanceAssets? _appearanceAssets;
  String? _appearanceAssetsSession;
  int _appearanceGeneration = 0;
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
          _profiles = body.whereType<Map<Object?, Object?>>().map((p) => Map<String, Object?>.from(p)).toList();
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
    final generation = ++_appearanceGeneration;
    try {
      final result = await widget.transport.request(
        'GET', '/api/v1/appearance', session: session,
      );
      final appearance = ServerAppearance.parse(result['body']);
      if (!mounted || _session != session || generation != _appearanceGeneration ||
          result['status'] != 200 || appearance == null) return;
      if (_appearanceAssetsSession != session) {
        _appearanceAssets = AppearanceAssets(widget.transport, session);
        _appearanceAssetsSession = session;
      }
      final assets = _appearanceAssets!;
      final logo = await assets.load(appearance.values['logo_asset']);
      final background = await assets.load(appearance.values['background_asset']);
      if (!mounted || _session != session || generation != _appearanceGeneration) return;
      setState(() {
        _appearance = appearance;
        _logo = logo;
        _background = background;
      });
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
         (_pin.text.isNotEmpty && !RegExp(r'^[0-9]{4,12}$').hasMatch(_pin.text))))) {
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
        _profiles = values.whereType<Map<Object?, Object?>>().map((p) => Map<String, Object?>.from(p)).toList();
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
        _appearanceGeneration++;
        _appearanceAssets = null;
        _appearanceAssetsSession = null;
        _logo = null;
        _background = null;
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
    final fill = avatarColor ?? colors.primaryContainer;
    return SizedBox(
      width: _appearance.avatarSize + 12,
      child: Semantics(
        selected: selected,
        button: true,
        label: profile['pin_required'] == true ? '$name, ${_label('PIN required', 'Code PIN requis')}' : name,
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
                  color: fill,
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
                        color: ServerAppearance.readable(fill, colors.onPrimaryContainer))),
                    if (profile['pin_required'] == true)
                      Positioned(right: 10, bottom: 10, child: Icon(Icons.lock_outline, size: 18,
                        color: ServerAppearance.readable(fill, colors.onPrimaryContainer))),
                  ],
                ),
              ),
              const SizedBox(height: MediaDesign.space4),
              Text(name, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                textAlign: TextAlign.center),
              const SizedBox(height: MediaDesign.space2),
              Text(profile['is_main'] == true ? _label('Main profile', 'Profil principal')
                : _label('Profile', 'Profil'),
                textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }

  String _label(String en, String fr) =>
      _appearance.string('default_language',
        WidgetsBinding.instance.platformDispatcher.locale.languageCode) == 'fr'
      ? fr : en;

  Widget _field(String label, TextEditingController controller, {
    bool secret = false,
    TextInputType? keyboard,
    VoidCallback? submit,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: MediaDesign.space4),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      obscureText: secret,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: keyboard,
      textInputAction: submit == null ? TextInputAction.next : TextInputAction.done,
      onSubmitted: submit == null || _busy ? null : (_) => submit(),
      decoration: InputDecoration(labelText: label),
    ),
  );

  Widget _heading(BuildContext context, String title, String subtitle) {
    final theme = Theme.of(context);
    return Column(children: [
      Text(title, textAlign: TextAlign.center,
        style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
      if (subtitle.isNotEmpty) ...[
        const SizedBox(height: MediaDesign.space3),
        Text(subtitle, textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
      const SizedBox(height: MediaDesign.space7),
    ]);
  }

  Widget _primary(String label, VoidCallback action, IconData icon) =>
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: _busy ? null : action,
          icon: Icon(icon, size: 20),
          label: Text(label),
        ),
      );

  Widget _disconnectButton() => TextButton(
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
    child: Text(_label('Disconnect', 'Déconnecter le serveur')),
  );

  Widget _connectionContent(BuildContext context) {
    if (_restorePending) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _heading(context, _label('Connecting', 'Connexion'),
          _label('Restoring your saved connection', 'Restauration de votre connexion enregistrée')),
        if (!_busy) _primary(_label('Retry connection', 'Réessayer la connexion'),
          _restore, Icons.refresh),
      ]);
    }
    if (!_connected) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _heading(context, _label('Connect to your server', 'Connecter votre serveur'),
          _label('Enter the ticket provided by your Lartheca server.',
            'Saisissez le ticket fourni par votre serveur Lartheca.')),
        _field(_label('Server ticket', 'Ticket du serveur'), _ticket,
          secret: true, submit: _connect),
        _primary(_label('Connect', 'Connecter'), _connect, Icons.arrow_forward),
      ]);
    }
    if (_signIn) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _heading(context, _label('Sign in', 'Connexion'),
            _label('Access your personal media space.',
              'Accédez à votre espace multimédia personnel.')),
          _field(_label('Email', 'Adresse e-mail'), _email,
            keyboard: TextInputType.emailAddress),
          _field(_label('Password', 'Mot de passe'), _password,
            secret: true, submit: _login),
          const SizedBox(height: MediaDesign.space3),
          _primary(_label('Sign in', 'Se connecter'), _login, Icons.arrow_forward),
          if (!_created) ...[
            const SizedBox(height: MediaDesign.space5),
            const Divider(),
            TextButton(onPressed: _busy ? null : _showTicketOptions,
              child: Text(_label('Activate invitation or pairing ticket',
                'Activer une invitation ou un ticket d’appairage'))),
            TextButton(
              onPressed: _busy ? null : () => setState(() {
                _signIn = false;
                _acceptingInvitation = false;
              }),
              child: Text(_label('First installation', 'Première installation')),
            ),
          ],
        ],
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _heading(context,
        _acceptingInvitation ? _label('Create your account', 'Créer votre compte')
          : _label('First installation', 'Première installation'),
        _acceptingInvitation
          ? _label('Create your account with an invitation.', 'Créez votre compte à partir d’une invitation.')
          : _label('Use a bootstrap ticket only.', 'Utilisez uniquement un ticket d’initialisation.')),
      _field(_label('Email', 'Adresse e-mail'), _email, keyboard: TextInputType.emailAddress),
      _field(_label('Password', 'Mot de passe'), _password, secret: true),
      _field(_label('Profile name', 'Nom du profil'), _profile),
      _field(_acceptingInvitation ? _label('Profile PIN (optional)', 'Code PIN du profil (facultatif)')
        : _label('Profile PIN', 'Code PIN du profil'), _pin,
        secret: true, keyboard: TextInputType.number),
      _field(_label('Device name', 'Nom de l’appareil'), _device),
      _primary(_acceptingInvitation ? _label('Create account', 'Créer le compte')
        : _label('Create administrator', 'Créer l’administrateur'),
        () => _acceptingInvitation ? _acceptTicket(invitation: true) : _setup(),
        Icons.arrow_forward),
      TextButton(onPressed: _busy ? null : () => setState(() {
        _signIn = true;
        _acceptingInvitation = false;
      }), child: Text(_label('Back to sign in', 'Retour à la connexion'))),
    ]);
  }

  Widget _profileContent(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _profiles.where((p) => p['id'] == _selected).firstOrNull;
    final requiresPin = selected?['pin_required'] == true;
    final welcome = _appearance.string('welcome_message', '');
    return Column(children: [
      _heading(context, _label('Who is watching?', 'Qui regarde ?'),
        welcome.isEmpty ? _label('Choose your profile to continue.',
          'Choisissez votre profil pour continuer.') : welcome),
      if (_profiles.isEmpty)
        Text(_label('No profiles available.', 'Aucun profil disponible.'))
      else
        Wrap(
          alignment: WrapAlignment.center,
          spacing: MediaDesign.space6,
          runSpacing: MediaDesign.space6,
          children: [
            for (final profile in _profiles)
              if (profile['id'] is String) _profileCard(profile),
          ],
        ),
      if (selected != null) ...[
        const SizedBox(height: MediaDesign.space7),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (requiresPin) ...[
              Text(selected['name']?.toString() ?? '',
                textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
              const SizedBox(height: MediaDesign.space4),
              _field(_label('Profile PIN', 'Code PIN du profil'), _pin,
                secret: true, keyboard: TextInputType.number, submit: _unlockProfile),
            ],
            _primary(_label('Continue', 'Continuer'), _unlockProfile, Icons.arrow_forward),
          ]),
        ),
      ],
      const SizedBox(height: MediaDesign.space7),
      TextButton(onPressed: _busy ? null : _logout,
        child: Text(_label('Sign out', 'Se déconnecter'))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final unlock = _unlock;
    if (session != null && unlock != null) {
      final active = _profiles.where((p) => p['id'] == _selected).firstOrNull;
      final name = active?['name'];
      return NativeHomeScreen(
        transport: widget.transport,
        session: session,
        unlock: unlock,
        profileName: name is String ? name : 'Profile',
        profileId: _selected,
        profileAvatar: active?['avatar'],
        email: _email.text,
        onLock: () {
          setState(() { _unlock = null; _selected = null; });
          _refreshAppearance(session);
          _refreshProfiles(session);
        },
        onSignOut: _logout,
      );
    }
    final theme = MediaDesign.components(_appearance.theme(Theme.of(context)),
      controlRadius: _appearance.radius);
    return Theme(
      data: theme,
      child: Builder(builder: (context) => Scaffold(
        body: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            image: _background == null || theme.brightness == Brightness.light
              ? null : _appearance.backgroundImage(MemoryImage(_background!)),
          ),
          child: SafeArea(
          child: LayoutBuilder(builder: (context, constraints) {
            final profileMode = session != null && !_restorePending;
            final inset = MediaDesign.pageInset(constraints.maxWidth);
            return Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(inset),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: profileMode ? 840 : 440),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        if (_logo != null)
                          Image.memory(_logo!, width: _appearance.logoWidth,
                            height: _appearance.logoHeight, fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => Icon(Icons.play_circle_outline,
                              color: theme.colorScheme.primary, size: 30))
                        else Icon(Icons.play_circle_outline, color: theme.colorScheme.primary, size: 30),
                        if (_logo == null || _appearance.flag('show_service_name', true)) ...[
                          const SizedBox(width: MediaDesign.space3),
                          Flexible(child: Text(_appearance.name,
                            textAlign: TextAlign.center, maxLines: 2,
                            style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
                        ],
                      ]),
                      const SizedBox(height: MediaDesign.space7),
                      if (profileMode && _background == null) _profileContent(context)
                      else Container(
                        padding: EdgeInsets.all(constraints.maxWidth < 400
                          ? MediaDesign.space5 : MediaDesign.space7),
                        decoration: _appearance.panelDecoration(theme.colorScheme),
                        child: profileMode ? _profileContent(context) : _connectionContent(context),
                      ),
                      if (_busy) ...[
                        const SizedBox(height: MediaDesign.space5),
                        const LinearProgressIndicator(),
                      ],
                      if (_message != null) Padding(
                        padding: const EdgeInsets.only(top: MediaDesign.space5),
                        child: Semantics(liveRegion: true, child: Text(_message!,
                          textAlign: TextAlign.center, style: theme.textTheme.bodyMedium)),
                      ),
                      if (_connected && session == null && !_restorePending) ...[
                        const SizedBox(height: MediaDesign.space5),
                        Center(child: _disconnectButton()),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
        ),
      )),
    );
  }
}
