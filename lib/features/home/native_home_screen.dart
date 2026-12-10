import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../core/appearance/server_appearance.dart';
import '../../core/appearance/appearance_assets.dart';

import '../../core/api/native_transport.dart';
import 'theme_studio.dart';
import 'profile_avatars.dart';
import 'create_profile_dialog.dart';
import 'account_admin_dialog.dart';
import 'package:flutter/services.dart';

class NativeHomeScreen extends StatefulWidget {
  const NativeHomeScreen({
    super.key,
    required this.transport,
    required this.session,
    required this.unlock,
    required this.profileName,
    required this.email,
    required this.onLock,
    required this.onSignOut,
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String profileName;
  final String email;
  final VoidCallback onLock;
  final Future<void> Function() onSignOut;

  @override
  State<NativeHomeScreen> createState() => _NativeHomeScreenState();
}

class _NativeHomeScreenState extends State<NativeHomeScreen> {
  ServerAppearance _appearance = ServerAppearance.defaults();
  late final _assets = AppearanceAssets(widget.transport, widget.session);
  Uint8List? _logo;
  Uint8List? _background;
  Timer? _appearanceTimer;
  bool _fetchingAppearance = false;
  bool _editingAppearance = false;
  bool _appearanceAvailable = false;
  int _tab = 0;
  int _adminSection = 0;
  bool _loadingAccounts = false;
  bool _managingAccount = false;
  String? _accountsError;
  String? _accountCursor;
  List<Map<String, Object?>> _accounts = [];
  bool _loadingProfiles = false;
  bool _savingAvatar = false;
  bool _creatingProfile = false;
  String? _profilesError;
  List<Map<String, Object?>> _ownProfiles = [];
  bool _savingLanguage = false;
  String? _languageMessage;
  static const _languages = {'en': 'English', 'fr': 'Français', 'de': 'Deutsch', 'es': 'Español', 'it': 'Italiano', 'pt': 'Português', 'nl': 'Nederlands', 'ja': '日本語'};
  int _universe = 0;
  bool _authorized = false;
  bool _loading = true;
  bool _mutatingDevice = false;
  String? _deviceMessage;
  bool _signingOut = false;
  List<Map<String, Object?>> _devices = [];
  String? _error;

  static const _universes = [
    ('For you', Icons.home_outlined),
    ('Movies', Icons.movie_outlined),
    ('Series', Icons.tv),
    ('Music', Icons.music_note),
    ('Books', Icons.menu_book),
    ('Comics & manga', Icons.auto_stories),
    ('Audiobooks', Icons.headphones),
  ];

  @override
  void initState() {
    super.initState();
    _loadDevices();
    _loadAppearance();
    _appearanceTimer = Timer.periodic(const Duration(seconds: 60), (_) => _loadAppearance());
  }

  @override
  void dispose() {
    _appearanceTimer?.cancel();
    super.dispose();
  }

  Future<void> _syncNativeBranding() async {
    try {
      await widget.transport.applyBranding(_appearance.name, _logo);
    } catch (_) {
      // Non-macOS platforms may not implement runtime branding.
    }
  }

  Future<void> _loadAppearance() async {
    if (_fetchingAppearance || _editingAppearance) return;
    _fetchingAppearance = true;
    try {
      final response = await widget.transport.request('GET', '/api/v1/appearance', session: widget.session);
      if (!mounted || response['status'] != 200) return;
      final appearance = ServerAppearance.parse(response['body']);
      if (appearance != null && !_editingAppearance) {
        final logo = await _assets.load(appearance.values['logo_asset']);
        final background = await _assets.load(appearance.values['background_asset']);
        if (!mounted || _editingAppearance) return;
        setState(() {
          _appearance = appearance;
          _appearanceAvailable = true;
          _logo = logo;
          _background = background;
        });
        await _syncNativeBranding();
      }
    } catch (_) {
      // Preserve the last successful appearance during temporary outages.
    } finally {
      _fetchingAppearance = false;
    }
  }

  Future<void> _loadDevices() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final result = await widget.transport.request(
        'GET', '/api/v1/devices',
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      final body = result['body'];
      setState(() {
        _authorized = result['status'] == 200 && body is List;
        if (_authorized && body is List) {
          _devices = body.whereType<Map<Object?, Object?>>()
              .map((value) => Map<String, Object?>.from(value)).toList();
        } else {
          _devices = [];
          _tab = _tab == 2 ? 0 : _tab;
          if (result['status'] != 403 && result['status'] != 401) {
            _error = 'Server permissions could not be checked.';
          }
        }
        _loading = false;
      });
      if (result['status'] == 401) widget.onLock();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _authorized = false;
        _devices = [];
        _tab = _tab == 2 ? 0 : _tab;
        _loading = false;
        _error = 'Server permissions could not be checked.';
      });
    }
  }

  Future<void> _changeDevice(Map<String, Object?> device, bool revoke) async {
    if (_mutatingDevice || _loading || !_authorized) return;
    final id = device['id'];
    final status = device['status'];
    if (id is! String || !RegExp(r'^[a-f0-9-]{36}
    if (_signingOut) return;
    setState(() => _signingOut = true);
    try {
      await widget.onSignOut();
      try { await widget.transport.applyBranding('Lartheca', null); } catch (_) {}
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Widget _streaming(ThemeData theme) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final key in _appearance.universeOrder)
            ChoiceChip(
              avatar: Icon(_universes[ServerAppearance.universeKeys.indexOf(key)].$2, size: 18),
              label: Text(_universes[ServerAppearance.universeKeys.indexOf(key)].$1),
              selected: _universe == ServerAppearance.universeKeys.indexOf(key),
              onSelected: (_) => setState(() => _universe = ServerAppearance.universeKeys.indexOf(key)),
            ),
        ],
      ),
      const SizedBox(height: 24),
      if (_appearance.flag('show_hero', true)) Container(
        constraints: BoxConstraints(minHeight: switch (_appearance.string('hero_height', 'medium')) { 'small' => 150, 'large' => 320, _ => 220 }),
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        decoration: _background == null
          ? _appearance.panelDecoration(theme.colorScheme)
          : BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(_appearance.panelRadius),
              image: _appearance.backgroundImage(MemoryImage(_background!)),
            ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_universes[_universe].$2, size: 44,
              color: _background == null ? theme.colorScheme.onSurface : Colors.white),
            const SizedBox(height: 16),
            Text(_universe == 0 ? 'Welcome, ${widget.profileName}' : _universes[_universe].$1,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 28 * _appearance.textScale, fontWeight: FontWeight.w600,
                color: _background == null ? theme.colorScheme.onSurface : Colors.white)),
            const SizedBox(height: 12),
            Text(_appearance.string('tagline', 'Your personal media collection'),
              style: TextStyle(color: _background == null ? theme.colorScheme.onSurface : Colors.white)),
          ],
        ),
      ),
      const SizedBox(height: 28),
      Text('Your library', style: theme.textTheme.titleLarge),
      const SizedBox(height: 12),
      const Text('The media catalog is not connected yet. No sample titles are displayed.'),
    ],
  );

  Future<void> _loadOwnProfiles() async {
    if (_loadingProfiles) return;
    setState(() { _loadingProfiles = true; _profilesError = null; });
    try {
      final result = await widget.transport.request('GET', '/api/v1/profiles', session: widget.session);
      if (!mounted) return;
      final body = result['body'];
      if (result['status'] == 200 && body is List) {
        setState(() => _ownProfiles = body.whereType<Map>().map((p) => Map<String, Object?>.from(p)).toList());
      } else {
        setState(() { _ownProfiles = []; _profilesError = 'Unable to load your profiles.'; });
      }
    } catch (_) {
      if (mounted) setState(() { _ownProfiles = []; _profilesError = 'Unable to load your profiles.'; });
    } finally {
      if (mounted) setState(() => _loadingProfiles = false);
    }
  }

  Future<void> _createProfile([Map<String, Object?>? profile]) async {
    if (_creatingProfile || _savingAvatar || _loadingProfiles) return;
    setState(() { _creatingProfile = true; _profilesError = null; });
    Map<String, Object?>? draft;
    try {
      draft = await showDialog<Map<String, Object?>>(
        context: context, builder: (_) => CreateProfileDialog(profile: profile),
      );
      if (!mounted || draft == null) return;
      final body = jsonEncode(draft);
      draft.remove('pin');
      final result = await widget.transport.request(
        profile == null ? 'POST' : 'PUT',
        profile == null ? '/api/v1/profiles' : '/api/v1/profiles/${Uri.encodeComponent(profile['id'] as String)}', body: body,
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      if (result['status'] == (profile == null ? 201 : 204)) {
        await _loadOwnProfiles();
      } else {
        setState(() => _profilesError = switch (result['status']) {
          403 => 'Unlock your main profile to create profiles.',
          409 => 'The account has reached its profile limit.',
          429 => 'Too many requests. Try again shortly.',
          _ => 'Unable to create the profile.',
        });
      }
    } catch (_) {
      if (mounted) setState(() => _profilesError = 'Unable to create the profile. Refresh before retrying.');
    } finally {
      draft?.remove('pin');
      if (mounted) setState(() => _creatingProfile = false);
    }
  }

  Future<void> _deleteProfile(Map<String, Object?> profile) async {
    if (_creatingProfile || _savingAvatar || _loadingProfiles || profile['is_main'] == true) return;
    final id = profile['id'];
    if (id is! String || id.isEmpty) return;
    setState(() { _creatingProfile = true; _profilesError = null; });
    try {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete profile permanently?'),
          content: Text("Delete ${profile['name']} and its reading and playback progress? This cannot be undone."),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete profile')),
          ],
        ),
      );
      if (!mounted || confirm != true) return;
      final result = await widget.transport.request('DELETE', '/api/v1/profiles/${Uri.encodeComponent(id)}',
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      if (result['status'] == 204) {
        await _loadOwnProfiles();
      } else {
        setState(() => _profilesError = result['status'] == 403
          ? 'Unlock your main profile to delete secondary profiles.'
          : 'Unable to delete profile.');
      }
    } catch (_) {
      if (mounted) setState(() => _profilesError = 'Unable to delete profile. Refresh before retrying.');
    } finally {
      if (mounted) setState(() => _creatingProfile = false);
    }
  }

  Future<void> _changeAvatar(Map<String, Object?> profile) async {
    if (_savingAvatar || _loadingProfiles || _creatingProfile) return;
    final id = profile['id'];
    if (id is! String || id.isEmpty) return;
    setState(() { _savingAvatar = true; _profilesError = null; });
    try {
      final avatar = await ProfileAvatars.pick(context, profile['avatar'],
        profile['name']?.toString() ?? 'Profile');
      if (!mounted || avatar == null) return;
      final response = await widget.transport.request(
        'PATCH', '/api/v1/profiles/${Uri.encodeComponent(id)}',
        body: jsonEncode({'avatar': avatar}),
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      if (response['status'] == 204) {
        await _loadOwnProfiles();
      } else {
        setState(() => _profilesError = response['status'] == 403
            ? 'Unlock your main profile to change avatars.'
            : 'Unable to save the avatar.');
      }
    } catch (_) {
      if (mounted) setState(() => _profilesError = 'Unable to save the avatar.');
    } finally {
      if (mounted) setState(() => _savingAvatar = false);
    }
  }

  Future<void> _loadAccounts({bool more = false}) async {
    if (_loadingAccounts || !_authorized) return;
    if (more && _accountCursor == null) return;
    setState(() { _loadingAccounts = true; _accountsError = null; });
    try {
      final path = more ? '/api/v1/accounts?after=${Uri.encodeQueryComponent(_accountCursor!)}' : '/api/v1/accounts';
      final result = await widget.transport.request('GET', path,
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final body = result['body'];
      if (result['status'] == 200 && body is Map && body['accounts'] is List) {
        final page = (body['accounts'] as List).whereType<Map>().map((a) => Map<String, Object?>.from(a)).toList();
        setState(() {
          _accounts = more ? [..._accounts, ...page] : page;
          _accountCursor = body['next_cursor'] is String ? body['next_cursor'] as String : null;
        });
      } else {
        setState(() {
          _accounts = []; _accountCursor = null;
          _accountsError = result['status'] == 403 ? 'Administrator access required.' : 'Unable to load accounts.';
        });
      }
    } catch (_) {
      if (mounted) setState(() { _accounts = []; _accountCursor = null; _accountsError = 'Unable to load accounts.'; });
    } finally {
      if (mounted) setState(() => _loadingAccounts = false);
    }
  }

  Future<void> _manageAccount(Map<String, Object?> account) async {
    if (_managingAccount || _loadingAccounts || account['is_admin'] == true) return;
    final id = account['id'];
    if (id is! String || id.isEmpty) return;
    setState(() { _managingAccount = true; _accountsError = null; });
    try {
      final draft = await showDialog<Map<String, Object?>>(
        context: context, builder: (_) => AccountAdminDialog(account: account),
      );
      if (!mounted || draft == null) return;
      final response = await widget.transport.request(
        'PUT', '/api/v1/accounts/${Uri.encodeComponent(id)}',
        body: jsonEncode(draft), session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      if (response['status'] == 204) {
        await _loadAccounts();
      } else {
        setState(() => _accountsError = response['status'] == 403
          ? 'Administrator access and main profile unlock required.'
          : 'Unable to save account settings.');
      }
    } catch (_) {
      if (mounted) setState(() => _accountsError = 'Unable to save account settings. Refresh before retrying.');
    } finally {
      if (mounted) setState(() => _managingAccount = false);
    }
  }

  Future<void> _issueInvitation() async {
    if (_managingAccount || _loadingAccounts || _accountsError != null) return;
    setState(() => _managingAccount = true);
    try {
      final days = await showDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Create a single-use invitation'),
          children: [
            const Padding(padding: EdgeInsets.all(16), child: Text('Anyone holding this ticket can create one ordinary account. Share it privately.')),
            for (final duration in [1, 3, 7])
              SimpleDialogOption(onPressed: () => Navigator.pop(context, duration),
                child: Text('Valid for $duration day(s)')),
            SimpleDialogOption(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ],
        ),
      );
      if (!mounted || days == null) return;
      final response = await widget.transport.request('POST', '/api/v1/invitations',
        session: widget.session, unlock: widget.unlock,
        body: jsonEncode({'max_uses': 1, 'expires_in': days * 86400}));
      if (!mounted) return;
      final body = response['body'];
      if (response['status'] != 201 || body is! Map || body['ticket'] is! String) {
        setState(() => _accountsError = 'Unable to issue invitation. Check administrator authorization.');
        return;
      }
      final ticket = body['ticket'] as String;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Invitation created'),
          content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Expires: ${body['expires_at']}'),
              const SizedBox(height: 12),
              const Text('Treat this single-use ticket as a secret. It will not be shown again here.'),
              const SizedBox(height: 12),
              SelectableText(ticket),
            ],
          ))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
            FilledButton(onPressed: () async {
              await Clipboard.setData(ClipboardData(text: ticket));
              if (context.mounted) Navigator.pop(context);
            }, child: const Text('Copy ticket and close')),
          ],
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _accountsError = 'Invitation operation failed.');
    } finally {
      if (mounted) setState(() => _managingAccount = false);
    }
  }

  void _selectAdminSection(int index) {
    setState(() => _adminSection = index);
    if (index == 4) _loadAccounts();
  }

  Widget _account(ThemeData theme) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text('Account settings', style: theme.textTheme.headlineMedium),
      const SizedBox(height: 16),
      ListTile(leading: const Icon(Icons.person_outline), title: Text(widget.profileName), subtitle: Text(widget.email)),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(child: Text('My profiles', style: theme.textTheme.titleLarge)),
        IconButton(onPressed: _loadingProfiles ? null : _loadOwnProfiles, icon: const Icon(Icons.refresh), tooltip: 'Refresh profiles'),
      ]),
      if (_loadingProfiles || _savingAvatar || _creatingProfile) const LinearProgressIndicator(),
      Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
        onPressed: _loadingProfiles || _savingAvatar || _creatingProfile || _ownProfiles.length >= 10 ? null : () => _createProfile(),
        icon: const Icon(Icons.person_add_outlined), label: const Text('Add profile'),
      )),
      if (_profilesError != null) Text(_profilesError!),
      for (final profile in _ownProfiles)
        Card(child: ListTile(
          leading: CircleAvatar(
            backgroundColor: ProfileAvatars.color(profile['avatar']),
            child: Text(ProfileAvatars.symbol(profile['avatar'], profile['name']?.toString() ?? 'Profile'),
              style: const TextStyle(fontSize: 24)),
          ),
          title: Text(profile['name']?.toString() ?? 'Profile'),
          subtitle: Text(profile['is_main'] == true ? 'Main profile' : 'Secondary profile'),
          trailing: profile['is_main'] == true
            ? IconButton(icon: const Icon(Icons.edit_outlined), tooltip: 'Change avatar',
                onPressed: _savingAvatar || _loadingProfiles || _creatingProfile ? null : () => _changeAvatar(profile))
            : PopupMenuButton<String>(
                enabled: !_savingAvatar && !_loadingProfiles && !_creatingProfile,
                onSelected: (action) {
                  if (action == 'edit') _createProfile(profile);
                  if (action == 'delete') _deleteProfile(profile);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit profile')),
                  PopupMenuItem(value: 'delete', child: Text('Delete profile')),
                ],
              ),
        )),
      const SizedBox(height: 16),
      ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Lock profile'), onTap: _signingOut ? null : widget.onLock),
      ListTile(leading: const Icon(Icons.logout), title: const Text('Sign out'), onTap: _signingOut ? null : _signOut),
      if (_signingOut) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (!_authorized && !_loading) TextButton(onPressed: _loadDevices, child: const Text('Retry server permission check')),
    ],
  );

  Future<void> _openThemeStudio() async {
    if (_editingAppearance || _fetchingAppearance || !_appearanceAvailable) return;
    _editingAppearance = true;
    try {
      final result = await Navigator.of(context).push<ServerAppearance>(
        MaterialPageRoute(builder: (_) => ThemeStudio(
          initial: _appearance, transport: widget.transport,
          session: widget.session, unlock: widget.unlock,
        )),
      );
      if (mounted && result != null) {
        final logo = await _assets.load(result.values['logo_asset']);
        final background = await _assets.load(result.values['background_asset']);
        if (mounted) setState(() {
          _appearance = result;
          _logo = logo;
          _background = background;
        });
      }
    } finally {
      _editingAppearance = false;
      if (mounted) await _loadAppearance();
    }
  }

  Future<void> _saveDefaultLanguage(String language) async {
    if (_savingLanguage || _editingAppearance || _fetchingAppearance || !_appearanceAvailable) return;
    setState(() { _savingLanguage = true; _languageMessage = null; });
    _editingAppearance = true;
    try {
      final result = await widget.transport.request(
        'PUT', '/api/v1/appearance',
        body: jsonEncode({..._appearance.values, 'default_language': language}),
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      final published = ServerAppearance.parse(result['body']);
      setState(() {
        if (result['status'] == 200 && published != null) {
          _appearance = published;
          _languageMessage = 'Default language saved. Translation coverage is still limited.';
        } else {
          _languageMessage = switch (result['status']) {
            403 => 'Administrator permission and an unlocked main profile are required.',
            409 => 'Settings changed elsewhere. Refresh and retry.',
            _ => 'Unable to save the default language.',
          };
        }
      });
    } catch (_) {
      if (mounted) setState(() => _languageMessage = 'Unable to save the default language.');
    } finally {
      _editingAppearance = false;
      if (mounted) {
        setState(() => _savingLanguage = false);
        await _loadAppearance();
      }
    }
  }

  Widget _administration(ThemeData theme) {
    final sections = [
      ('Overview', Icons.dashboard_outlined),
      ('Devices', Icons.devices_outlined),
      ('Appearance', Icons.palette_outlined),
      ('Languages', Icons.language),
      ('Users', Icons.people_outline),
    ];
    Widget content;
    if (_adminSection == 1) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Managed devices', style: theme.textTheme.headlineSmall)),
          IconButton(onPressed: _loading ? null : _loadDevices, icon: const Icon(Icons.refresh), tooltip: 'Refresh devices'),
        ]),
        const SizedBox(height: 12),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (_deviceMessage != null) Text(_deviceMessage!),
        if (_mutatingDevice) const LinearProgressIndicator(),
        for (final device in _devices) _deviceCard(device),
        if (!_loading && _devices.isEmpty) const Text('No managed devices.'),
        const SizedBox(height: 16),
        const Text('Approval status is not a live connectivity indicator.'),
      ]);
    } else if (_adminSection == 4) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Users', style: theme.textTheme.headlineSmall)),
          IconButton(onPressed: _loadingAccounts ? null : () => _loadAccounts(), icon: const Icon(Icons.refresh), tooltip: 'Refresh accounts'),
        ]),
        if (_loadingAccounts || _managingAccount) const LinearProgressIndicator(),
        Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
          onPressed: _loadingAccounts || _managingAccount || _accountsError != null ? null : _issueInvitation,
          icon: const Icon(Icons.person_add_outlined), label: const Text('Invite user'),
        )),
        if (_accountsError != null) Text(_accountsError!),
        for (final account in _accounts)
          Card(child: ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(account['display_name']?.toString() ?? 'Account'),
            subtitle: Text("${account['email']} · ${account['is_admin'] == true ? 'Administrator' : 'User'} · ${account['profile_count']} profiles"),
            trailing: Chip(label: Text(account['status']?.toString() ?? 'Unknown')),
            onTap: account['is_admin'] == true || _managingAccount || _loadingAccounts ? null : () => _manageAccount(account),
          )),
        if (_accountCursor != null) TextButton(onPressed: _loadingAccounts ? null : () => _loadAccounts(more: true), child: const Text('Load more')),
      ]);
    } else if (_adminSection == 3) {
      final language = _appearance.string('default_language', 'en');
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Languages', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        const Text('Default interface language for accounts without a personal preference.'),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          key: ValueKey(language),
          initialValue: _languages.containsKey(language) ? language : 'en',
          decoration: const InputDecoration(labelText: 'Default language', border: OutlineInputBorder()),
          items: [for (final entry in _languages.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value))],
          onChanged: _savingLanguage || !_appearanceAvailable ? null : (value) {
            if (value != null) _saveDefaultLanguage(value);
          },
        ),
        if (_savingLanguage) const LinearProgressIndicator(),
        if (_languageMessage != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_languageMessage!)),
        const SizedBox(height: 16),
        const Text('This preference is stored on the server. Full interface translations are not yet available.'),
      ]);
    } else if (_adminSection == 2) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Appearance', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        Card(child: ListTile(
          leading: const Icon(Icons.palette_outlined),
          title: const Text('Theme Studio'),
          subtitle: Text(_appearanceAvailable ? 'Identity, colors, style and layout' : 'Appearance API unavailable'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _appearanceAvailable ? _openThemeStudio : null,
        )),
      ]);
    } else {
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Server overview', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        const Card(child: ListTile(leading: Icon(Icons.check_circle_outline),
          title: Text('Connected via iroh'), subtitle: Text('Authenticated client connection'))),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final status in ['pending', 'approved', 'revoked'])
            SizedBox(width: 150, child: Card(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_loading || _error != null ? '—' : '${_devices.where((d) => d['status'] == status).length}',
                  style: theme.textTheme.headlineMedium),
                Text(status),
              ]),
            ))),
        ]),
        const SizedBox(height: 12),
        const Text('Counts include only devices you are authorized to manage.'),
      ]);
    }
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 760;
      final panel = ListView(padding: const EdgeInsets.all(24), children: [
        if (!wide) ...[
          DropdownButton<int>(value: _adminSection, isExpanded: true,
            items: [for (var i = 0; i < sections.length; i++)
              DropdownMenuItem(value: i, child: Text(sections[i].$1))],
            onChanged: (i) { if (i != null) _selectAdminSection(i); }),
          const SizedBox(height: 16),
        ],
        content,
      ]);
      if (!wide) return panel;
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 220, child: ListView(padding: const EdgeInsets.all(12), children: [
          const Padding(padding: EdgeInsets.all(12), child: Text('Administration')),
          for (var i = 0; i < sections.length; i++)
            ListTile(selected: _adminSection == i, leading: Icon(sections[i].$2),
              title: Text(sections[i].$1), onTap: () => _selectAdminSection(i)),
        ])),
        const VerticalDivider(width: 1),
        Expanded(child: panel),
      ]);
    });
  }

  Widget _navigation({required bool vertical}) {
    final entries = [
      (0, 'Streaming', Icons.play_circle_outline),
      (1, 'Account settings', Icons.person_outline),
      if (_authorized) (2, 'Server administration', Icons.dns_outlined),
    ];
    final children = [
      for (final entry in entries)
        Padding(
          padding: const EdgeInsets.all(4),
          child: TextButton.icon(
            icon: Icon(entry.$3, size: 20),
            label: Text(entry.$2),
            style: TextButton.styleFrom(
              foregroundColor: _tab == entry.$1
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurface,
            ),
            onPressed: () {
              setState(() => _tab = entry.$1);
              if (entry.$1 == 1) _loadOwnProfiles();
              if (entry.$1 == 2 && _adminSection == 4) _loadAccounts();
            },
          ),
        ),
    ];
    return vertical
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)
        : Wrap(alignment: WrapAlignment.center, children: children);
  }

  @override
  Widget build(BuildContext context) {
    final theme = _appearance.theme(Theme.of(context));
    return Theme(
      data: theme,
      child: Builder(builder: (context) {
        final narrow = MediaQuery.sizeOf(context).width < 700;
        final preferred = _appearance.string(narrow ? 'navigation_mobile' : 'navigation', 'adaptive');
        final placement = preferred == 'adaptive' ? (narrow ? 'bottom' : 'top') :
            preferred == 'left' && narrow ? 'bottom' : preferred;
        final page = switch (_tab) {
          1 => _account(theme),
          2 when _authorized => _administration(theme),
          _ => _streaming(theme),
        };
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: _appearance.logoHeight + 16 > 56 ? _appearance.logoHeight + 16 : 56,
            title: Row(mainAxisAlignment: _appearance.logoAlignment, children: [
              if (_logo != null) ...[
                Image.memory(_logo!, height: _appearance.logoHeight, width: _appearance.logoWidth, fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Text(_appearance.name)),
                if (_appearance.flag('show_service_name', true)) const SizedBox(width: 12),
              ],
              if (_logo == null || _appearance.flag('show_service_name', true))
                Flexible(child: Text(_appearance.name, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 2))),
            ]),
            actions: [
              IconButton(onPressed: _signingOut ? null : widget.onLock,
                icon: const Icon(Icons.lock_outline), tooltip: 'Lock profile'),
            ],
          ),
          body: placement == 'left'
            ? Row(children: [
                SizedBox(width: 230, child: SingleChildScrollView(child: _navigation(vertical: true))),
                const VerticalDivider(width: 1),
                Expanded(child: page),
              ])
            : Column(children: [
                if (placement != 'bottom') _navigation(vertical: false),
                Expanded(child: page),
                if (placement == 'bottom') SafeArea(top: false, child: _navigation(vertical: false)),
              ]),
        );
      }),
    );
  }
}
).hasMatch(id)) return;
    if (revoke ? !['pending', 'approved'].contains(status) : status != 'pending') return;
    setState(() { _mutatingDevice = true; _deviceMessage = null; });
    try {
      final name = device['name']?.toString() ?? 'Device';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(revoke ? 'Revoke device access?' : 'Approve device?'),
          content: Text(revoke
            ? 'Revoke access for $name? All its sessions will be invalidated. This is permanent for this device identity and may disconnect your current device.'
            : 'Allow $name to authenticate to this server? Approve only devices you recognize.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true),
              child: Text(revoke ? 'Revoke access' : 'Approve')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final action = revoke ? 'revoke' : 'approve';
      final result = await widget.transport.request(
        'POST', '/api/v1/devices/${Uri.encodeComponent(id)}/$action',
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      if (result['status'] == 204) {
        setState(() => _deviceMessage = revoke ? 'Device access revoked.' : 'Device approved.');
        await _loadDevices();
      } else if (result['status'] == 401) {
        widget.onLock();
      } else {
        setState(() => _deviceMessage = result['status'] == 403
          ? 'Operation denied. Check permissions or unlock your main profile again.'
          : 'Device operation failed. Refresh the list before retrying.');
      }
    } catch (_) {
      if (mounted) setState(() => _deviceMessage = 'Device operation failed. Refresh the list before retrying.');
    } finally {
      if (mounted) setState(() => _mutatingDevice = false);
    }
  }

  Widget _deviceCard(Map<String, Object?> device) {
    final status = device['status']?.toString() ?? 'unknown';
    return Card(child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.devices),
          title: Text(device['name']?.toString() ?? 'Device'),
          subtitle: Text(device['platform']?.toString() ?? ''),
          trailing: Chip(label: Text(status)),
        ),
        Text(device['shared'] == true ? 'Shared device' : 'Personal device'),
        Text(device['locked_account_id'] == null ? 'No account lock' : 'Locked to an account'),
        if (status == 'pending' || status == 'approved')
          Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
            if (status == 'pending')
              FilledButton(onPressed: _loading || _mutatingDevice ? null : () => _changeDevice(device, false),
                child: const Text('Approve')),
            OutlinedButton(onPressed: _loading || _mutatingDevice ? null : () => _changeDevice(device, true),
              child: Text(status == 'pending' ? 'Reject permanently' : 'Revoke access')),
          ]),
      ]),
    ));
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    try {
      await widget.onSignOut();
      try { await widget.transport.applyBranding('Lartheca', null); } catch (_) {}
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Widget _streaming(ThemeData theme) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final key in _appearance.universeOrder)
            ChoiceChip(
              avatar: Icon(_universes[ServerAppearance.universeKeys.indexOf(key)].$2, size: 18),
              label: Text(_universes[ServerAppearance.universeKeys.indexOf(key)].$1),
              selected: _universe == ServerAppearance.universeKeys.indexOf(key),
              onSelected: (_) => setState(() => _universe = ServerAppearance.universeKeys.indexOf(key)),
            ),
        ],
      ),
      const SizedBox(height: 24),
      if (_appearance.flag('show_hero', true)) Container(
        constraints: BoxConstraints(minHeight: switch (_appearance.string('hero_height', 'medium')) { 'small' => 150, 'large' => 320, _ => 220 }),
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        decoration: _background == null
          ? _appearance.panelDecoration(theme.colorScheme)
          : BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(_appearance.panelRadius),
              image: _appearance.backgroundImage(MemoryImage(_background!)),
            ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_universes[_universe].$2, size: 44,
              color: _background == null ? theme.colorScheme.onSurface : Colors.white),
            const SizedBox(height: 16),
            Text(_universe == 0 ? 'Welcome, ${widget.profileName}' : _universes[_universe].$1,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 28 * _appearance.textScale, fontWeight: FontWeight.w600,
                color: _background == null ? theme.colorScheme.onSurface : Colors.white)),
            const SizedBox(height: 12),
            Text(_appearance.string('tagline', 'Your personal media collection'),
              style: TextStyle(color: _background == null ? theme.colorScheme.onSurface : Colors.white)),
          ],
        ),
      ),
      const SizedBox(height: 28),
      Text('Your library', style: theme.textTheme.titleLarge),
      const SizedBox(height: 12),
      const Text('The media catalog is not connected yet. No sample titles are displayed.'),
    ],
  );

  Widget _account(ThemeData theme) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text('Account settings', style: theme.textTheme.headlineMedium),
      const SizedBox(height: 16),
      ListTile(leading: const Icon(Icons.person_outline), title: Text(widget.profileName), subtitle: Text(widget.email)),
      ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Lock profile'), onTap: _signingOut ? null : widget.onLock),
      ListTile(leading: const Icon(Icons.logout), title: const Text('Sign out'), onTap: _signingOut ? null : _signOut),
      if (_signingOut) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (!_authorized && !_loading) TextButton(onPressed: _loadDevices, child: const Text('Retry server permission check')),
    ],
  );

  Future<void> _openThemeStudio() async {
    if (_editingAppearance || _fetchingAppearance || !_appearanceAvailable) return;
    _editingAppearance = true;
    try {
      final result = await Navigator.of(context).push<ServerAppearance>(
        MaterialPageRoute(builder: (_) => ThemeStudio(
          initial: _appearance, transport: widget.transport,
          session: widget.session, unlock: widget.unlock,
        )),
      );
      if (mounted && result != null) {
        final logo = await _assets.load(result.values['logo_asset']);
        final background = await _assets.load(result.values['background_asset']);
        if (mounted) setState(() {
          _appearance = result;
          _logo = logo;
          _background = background;
        });
      }
    } finally {
      _editingAppearance = false;
      if (mounted) await _loadAppearance();
    }
  }

  Future<void> _saveDefaultLanguage(String language) async {
    if (_savingLanguage || _editingAppearance || _fetchingAppearance || !_appearanceAvailable) return;
    setState(() { _savingLanguage = true; _languageMessage = null; });
    _editingAppearance = true;
    try {
      final result = await widget.transport.request(
        'PUT', '/api/v1/appearance',
        body: jsonEncode({..._appearance.values, 'default_language': language}),
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      final published = ServerAppearance.parse(result['body']);
      setState(() {
        if (result['status'] == 200 && published != null) {
          _appearance = published;
          _languageMessage = 'Default language saved. Translation coverage is still limited.';
        } else {
          _languageMessage = switch (result['status']) {
            403 => 'Administrator permission and an unlocked main profile are required.',
            409 => 'Settings changed elsewhere. Refresh and retry.',
            _ => 'Unable to save the default language.',
          };
        }
      });
    } catch (_) {
      if (mounted) setState(() => _languageMessage = 'Unable to save the default language.');
    } finally {
      _editingAppearance = false;
      if (mounted) {
        setState(() => _savingLanguage = false);
        await _loadAppearance();
      }
    }
  }

  Widget _administration(ThemeData theme) {
    final sections = [
      ('Overview', Icons.dashboard_outlined),
      ('Devices', Icons.devices_outlined),
      ('Appearance', Icons.palette_outlined),
      ('Languages', Icons.language),
    ];
    Widget content;
    if (_adminSection == 1) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Managed devices', style: theme.textTheme.headlineSmall)),
          IconButton(onPressed: _loading ? null : _loadDevices, icon: const Icon(Icons.refresh), tooltip: 'Refresh devices'),
        ]),
        const SizedBox(height: 12),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        for (final device in _devices)
          Card(child: ListTile(
            leading: const Icon(Icons.devices),
            title: Text(device['name']?.toString() ?? 'Device'),
            subtitle: Text(device['platform']?.toString() ?? ''),
            trailing: Chip(label: Text(device['status']?.toString() ?? 'Unknown')),
          )),
        if (!_loading && _devices.isEmpty) const Text('No managed devices.'),
        const SizedBox(height: 16),
        const Text('Approval status is not a live connectivity indicator.'),
      ]);
    } else if (_adminSection == 3) {
      final language = _appearance.string('default_language', 'en');
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Languages', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        const Text('Default interface language for accounts without a personal preference.'),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          key: ValueKey(language),
          initialValue: _languages.containsKey(language) ? language : 'en',
          decoration: const InputDecoration(labelText: 'Default language', border: OutlineInputBorder()),
          items: [for (final entry in _languages.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value))],
          onChanged: _savingLanguage || !_appearanceAvailable ? null : (value) {
            if (value != null) _saveDefaultLanguage(value);
          },
        ),
        if (_savingLanguage) const LinearProgressIndicator(),
        if (_languageMessage != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_languageMessage!)),
        const SizedBox(height: 16),
        const Text('This preference is stored on the server. Full interface translations are not yet available.'),
      ]);
    } else if (_adminSection == 2) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Appearance', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        Card(child: ListTile(
          leading: const Icon(Icons.palette_outlined),
          title: const Text('Theme Studio'),
          subtitle: Text(_appearanceAvailable ? 'Identity, colors, style and layout' : 'Appearance API unavailable'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _appearanceAvailable ? _openThemeStudio : null,
        )),
      ]);
    } else {
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Server overview', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        const Card(child: ListTile(leading: Icon(Icons.check_circle_outline),
          title: Text('Connected via iroh'), subtitle: Text('Authenticated client connection'))),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final status in ['pending', 'approved', 'revoked'])
            SizedBox(width: 150, child: Card(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_loading || _error != null ? '—' : '${_devices.where((d) => d['status'] == status).length}',
                  style: theme.textTheme.headlineMedium),
                Text(status),
              ]),
            ))),
        ]),
        const SizedBox(height: 12),
        const Text('Counts include only devices you are authorized to manage.'),
      ]);
    }
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 760;
      final panel = ListView(padding: const EdgeInsets.all(24), children: [
        if (!wide) ...[
          DropdownButton<int>(value: _adminSection, isExpanded: true,
            items: [for (var i = 0; i < sections.length; i++)
              DropdownMenuItem(value: i, child: Text(sections[i].$1))],
            onChanged: (i) { if (i != null) setState(() => _adminSection = i); }),
          const SizedBox(height: 16),
        ],
        content,
      ]);
      if (!wide) return panel;
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 220, child: ListView(padding: const EdgeInsets.all(12), children: [
          const Padding(padding: EdgeInsets.all(12), child: Text('Administration')),
          for (var i = 0; i < sections.length; i++)
            ListTile(selected: _adminSection == i, leading: Icon(sections[i].$2),
              title: Text(sections[i].$1), onTap: () => setState(() => _adminSection = i)),
        ])),
        const VerticalDivider(width: 1),
        Expanded(child: panel),
      ]);
    });
  }

  Widget _navigation({required bool vertical}) {
    final entries = [
      (0, 'Streaming', Icons.play_circle_outline),
      (1, 'Account settings', Icons.person_outline),
      if (_authorized) (2, 'Server administration', Icons.dns_outlined),
    ];
    final children = [
      for (final entry in entries)
        Padding(
          padding: const EdgeInsets.all(4),
          child: TextButton.icon(
            icon: Icon(entry.$3, size: 20),
            label: Text(entry.$2),
            style: TextButton.styleFrom(
              foregroundColor: _tab == entry.$1
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurface,
            ),
            onPressed: () => setState(() => _tab = entry.$1),
          ),
        ),
    ];
    return vertical
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)
        : Wrap(alignment: WrapAlignment.center, children: children);
  }

  @override
  Widget build(BuildContext context) {
    final theme = _appearance.theme(Theme.of(context));
    return Theme(
      data: theme,
      child: Builder(builder: (context) {
        final narrow = MediaQuery.sizeOf(context).width < 700;
        final preferred = _appearance.string(narrow ? 'navigation_mobile' : 'navigation', 'adaptive');
        final placement = preferred == 'adaptive' ? (narrow ? 'bottom' : 'top') :
            preferred == 'left' && narrow ? 'bottom' : preferred;
        final page = switch (_tab) {
          1 => _account(theme),
          2 when _authorized => _administration(theme),
          _ => _streaming(theme),
        };
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: _appearance.logoHeight + 16 > 56 ? _appearance.logoHeight + 16 : 56,
            title: Row(mainAxisAlignment: _appearance.logoAlignment, children: [
              if (_logo != null) ...[
                Image.memory(_logo!, height: _appearance.logoHeight, width: _appearance.logoWidth, fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Text(_appearance.name)),
                if (_appearance.flag('show_service_name', true)) const SizedBox(width: 12),
              ],
              if (_logo == null || _appearance.flag('show_service_name', true))
                Flexible(child: Text(_appearance.name, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 2))),
            ]),
            actions: [
              IconButton(onPressed: _signingOut ? null : widget.onLock,
                icon: const Icon(Icons.lock_outline), tooltip: 'Lock profile'),
            ],
          ),
          body: placement == 'left'
            ? Row(children: [
                SizedBox(width: 230, child: SingleChildScrollView(child: _navigation(vertical: true))),
                const VerticalDivider(width: 1),
                Expanded(child: page),
              ])
            : Column(children: [
                if (placement != 'bottom') _navigation(vertical: false),
                Expanded(child: page),
                if (placement == 'bottom') SafeArea(top: false, child: _navigation(vertical: false)),
              ]),
        );
      }),
    );
  }
}
