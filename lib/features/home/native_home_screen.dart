import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import '../../core/appearance/server_appearance.dart';
import '../../core/appearance/appearance_assets.dart';

import '../../core/api/native_transport.dart';
import 'theme_studio.dart';
import 'profile_avatars.dart';
import 'create_profile_dialog.dart';
import 'change_password_dialog.dart';
import 'account_admin_dialog.dart';
import 'provider_credential_card.dart';
import 'arr_integrations.dart';
import 'download_settings.dart';
import 'discovery_panel.dart';
import 'libraries_panel.dart';
import 'personalized_home.dart';
import 'home_preferences.dart';
import 'private_access_panel.dart';
import 'server_health_card.dart';
import '../../core/design/media_design.dart';
import 'package:flutter/services.dart';

class NativeHomeScreen extends StatefulWidget {
  const NativeHomeScreen({
    super.key,
    required this.transport,
    required this.session,
    required this.unlock,
    required this.profileName,
    this.profileId,
    this.profileAvatar,
    required this.email,
    required this.onLock,
    required this.onSignOut,
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String profileName;
  final String? profileId;
  final Object? profileAvatar;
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
  bool _checkingUnlock = false;
  bool _unlockInvalid = false;
  DateTime? _lastUnlockRenewalAttempt;
  bool _fetchingAppearance = false;
  bool _editingAppearance = false;
  bool _appearanceAvailable = false;
  int _tab = 0;
  int _adminSection = 0;
  String? _managedAccountId;
  int _managedProfileGeneration = 0;
  bool _loadingManagedProfiles = false;
  bool _savingManagedProfile = false;
  String? _managedProfilesError;
  List<Map<String, Object?>> _managedProfiles = [];
  int _accountSection = 0;
  bool _loadingOwnSessions = false;
  bool _revokingOwnSession = false;
  String? _ownSessionsError;
  List<Map<Object?, Object?>> _ownSessions = [];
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
  String _personalLanguage = '';
  bool _profileLanguageReady = false;
  bool _savingPersonalLanguage = false;
  String? _personalLanguageMessage;
  Set<String>? _libraryTypes;
  bool _loadingLibraryTypes = false;
  String get _effectiveLanguage => _personalLanguage.isNotEmpty ? _personalLanguage : _appearance.string('default_language', 'en');
  bool get _hasMovies => _libraryTypes?.contains('movies') == true;
  bool get _hasSeries => _libraryTypes?.contains('series') == true;
  int _universe = 0;
  Map<String, Object?>? _privateAccess;
  bool _privateBusy = false;
  int _privateGeneration = 0;
  String? _privateError;
  bool get _hasPrivate => _privateAccess?['profile_allowed'] == true;
  bool get _canManagePrivate => _privateAccess?['can_manage'] == true;
  HomePreferences _homePreferences = const HomePreferences();
  bool _homePreferencesBusy = false;
  bool _compactSidebar = false;
  final _streamScroll = ScrollController();
  final _globalSearch = TextEditingController();
  String _lastSearchQuery = '';
  bool _showScrollTop = false;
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
    _streamScroll.addListener(_onStreamScroll);
    _globalSearch.addListener(_onSearchChanged);
    _loadDevices();
    _loadAppearance();
    _loadOwnProfiles();
    _loadPersonalLanguage();
    _loadHomePreferences();
    _loadPrivateAccess();
    _loadLibraryTypes();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onProfilePointer);
    HardwareKeyboard.instance.addHandler(_onProfileKey);
    unawaited(_checkProfileUnlock());
    _appearanceTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      _loadAppearance();
      _loadLibraryTypes();
      _loadPrivateAccess();
      unawaited(_checkProfileUnlock());
    });
  }

  @override
  void dispose() {
    _appearanceTimer?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onProfilePointer);
    HardwareKeyboard.instance.removeHandler(_onProfileKey);
    _streamScroll.dispose();
    _globalSearch.removeListener(_onSearchChanged);
    _globalSearch.dispose();
    super.dispose();
  }

  // Only actual input renews the unlock. Background refreshes merely check it.
  void _onProfilePointer(PointerEvent event) {
    if (event is PointerDownEvent || event is PointerSignalEvent) _onProfileActivity();
  }

  bool _onProfileKey(KeyEvent event) {
    if (event is KeyDownEvent) _onProfileActivity();
    return false;
  }

  void _onProfileActivity() {
    if (!mounted || _unlockInvalid || _signingOut || _checkingUnlock) return;
    final now = DateTime.now();
    final last = _lastUnlockRenewalAttempt;
    if (last != null && now.difference(last) < const Duration(minutes: 5)) return;
    _lastUnlockRenewalAttempt = now;
    unawaited(_checkProfileUnlock(renew: true));
  }

  Future<void> _checkProfileUnlock({bool renew = false}) async {
    if (!mounted || _checkingUnlock || _unlockInvalid || _signingOut) return;
    _checkingUnlock = true;
    try {
      final result = await widget.transport.request(renew ? 'POST' : 'GET',
        '/api/v1/profile/unlock', session: widget.session, unlock: widget.unlock);
      if (!mounted || _signingOut || _unlockInvalid) return;
      final status = result['status'];
      if (status == 401 || status == 403) {
        _unlockInvalid = true;
        // Dismiss details and dialogs above this screen before returning to
        // profile selection; do not treat unrelated permission failures as expiry.
        final homeRoute = ModalRoute.of(context);
        if (homeRoute != null && homeRoute.isActive) {
          Navigator.of(context).popUntil((route) => route == homeRoute);
        }
        widget.onLock();
      } else if (renew && status != 200) {
        _lastUnlockRenewalAttempt = _unlockRetryTimestamp();
      }
    } catch (_) {
      // A temporary connection failure does not invalidate a profile.
      if (renew) _lastUnlockRenewalAttempt = _unlockRetryTimestamp();
    } finally {
      _checkingUnlock = false;
    }
  }

  DateTime _unlockRetryTimestamp() => DateTime.now().subtract(const Duration(minutes: 4, seconds: 30));

  Future<void> _loadHomePreferences() async {
    try {
      final result = await widget.transport.request('GET', '/api/v1/profile/home-preferences',
        session: widget.session, unlock: widget.unlock);
      final preferences = HomePreferences.parse(result['body']);
      if (mounted && result['status'] == 200 && preferences != null) {
        setState(() => _homePreferences = preferences);
      }
    } catch (_) {
      // Defaults remain available for older servers.
    }
  }

  Future<void> _customizeHome() async {
    if (_homePreferencesBusy) return;
    setState(() => _homePreferencesBusy = true);
    try {
      final preferences = await editHomePreferences(context, _homePreferences, _effectiveLanguage);
      if (!mounted || preferences == null) return;
      final result = await widget.transport.request('PUT', '/api/v1/profile/home-preferences',
        session: widget.session, unlock: widget.unlock, body: jsonEncode(preferences.toJson()));
      if (!mounted) return;
      if (result['status'] != 204) throw StateError('Not saved');
      setState(() => _homePreferences = preferences);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        _accountLabel('Home preferences could not be saved.', 'Impossible d’enregistrer les préférences d’accueil.'))));
    } finally {
      if (mounted) setState(() => _homePreferencesBusy = false);
    }
  }

  Future<void> _loadPersonalLanguage() async {
    try {
      final result = await widget.transport.request('GET', '/api/v1/profile/language',
        session: widget.session, unlock: widget.unlock);
      final body = result['body'];
      if (!mounted || result['status'] != 200 || body is! Map) return;
      final language = body['language'];
      if (language is String && (language.isEmpty || _languages.containsKey(language))) {
        setState(() { _personalLanguage = language; _profileLanguageReady = true; });
      }
    } catch (_) {
      // The server default remains the fallback.
    }
  }

  Future<void> _savePersonalLanguage(String language) async {
    if (_savingPersonalLanguage) return;
    setState(() { _savingPersonalLanguage = true; _personalLanguageMessage = null; });
    try {
      final result = await widget.transport.request('PUT', '/api/v1/profile/language',
        body: jsonEncode({'language': language}), session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      setState(() {
        if (result['status'] == 204) {
          _personalLanguage = language;
        } else {
          _personalLanguageMessage = _accountLabel('Unable to save language. Unlock your profile again if needed.',
            'Impossible d’enregistrer la langue. Déverrouillez à nouveau votre profil si nécessaire.');
        }
      });
    } catch (_) {
      if (mounted) setState(() => _personalLanguageMessage = _accountLabel('Server unavailable.', 'Serveur indisponible.'));
    } finally {
      if (mounted) setState(() => _savingPersonalLanguage = false);
    }
  }

  Future<void> _loadPrivateAccess() async {
    if (_privateBusy) return;
    final generation = ++_privateGeneration;
    Map<String, Object?>? access;
    try {
      final result = await widget.transport.request('GET', '/api/v1/profile/private-access',
        session: widget.session, unlock: widget.unlock);
      final data = result['body'];
      if (result['status'] == 200 && data is Map &&
          data['profile_allowed'] is bool && data['can_manage'] is bool) {
        access = Map<String, Object?>.from(data);
      }
    } catch (_) {
      // Fail closed on missing authorization or connection.
    }
    if (!mounted || generation != _privateGeneration) return;
    setState(() {
      _privateAccess = access;
      if (!_hasPrivate && _universe == 9) _universe = 0;
    });
  }

  Future<void> _setPrivateProfile(String id, bool allowed) async {
    if (_privateBusy || !_canManagePrivate) return;
    ++_privateGeneration;
    setState(() { _privateBusy = true; _privateError = null; });
    try {
      final result = await widget.transport.request('PUT',
        '/api/v1/profiles/${Uri.encodeComponent(id)}/private-access',
        session: widget.session, unlock: widget.unlock, body: jsonEncode({'allowed': allowed}));
      if (!mounted) return;
      if (result['status'] != 204) throw StateError('Grant not confirmed');
    } catch (_) {
      if (mounted) setState(() => _privateError = _accountLabel(
        'Private permission could not be saved.', 'Impossible d’enregistrer cette autorisation privée.'));
    } finally {
      if (mounted) {
        setState(() => _privateBusy = false);
        await _loadPrivateAccess();
      }
    }
  }

  Widget _privateProfileSettings(ThemeData theme) {
    final raw = _privateAccess?['profiles'];
    final granted = raw is List ? raw.whereType<String>().toSet() : <String>{};
    return Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ListTile(leading: const Icon(Icons.lock_outline),
        title: Text(_accountLabel('Private space permissions', 'Autorisations de l’espace privé')),
        subtitle: Text(_accountLabel('Only adult profiles with a PIN and without an age restriction can be authorized.',
          'Seuls les profils adultes protégés par un PIN et sans restriction d’âge peuvent être autorisés.')),
        trailing: IconButton(onPressed: _privateBusy ? null : _loadPrivateAccess, icon: const Icon(Icons.refresh))),
      if (_privateBusy) const LinearProgressIndicator(),
      for (final p in _ownProfiles)
        if (p['id'] is String)
          SwitchListTile(
            title: Text(p['name']?.toString() ?? ''),
            subtitle: p['pin_required'] != true || p['max_age'] != null
              ? Text(_accountLabel('Not eligible: PIN and unrestricted age rating required.', 'Non éligible : PIN et absence de restriction d’âge requis.'))
              : null,
            value: granted.contains(p['id']),
            onChanged: _privateBusy || !_canManagePrivate ||
              p['pin_required'] != true || p['max_age'] != null ? null :
                (value) => _setPrivateProfile(p['id'] as String, value),
          ),
      if (_privateError != null) Padding(padding: const EdgeInsets.all(12), child: Text(_privateError!)),
    ]));
  }

  Future<void> _loadLibraryTypes() async {
    if (_loadingLibraryTypes) return;
    _loadingLibraryTypes = true;
    Set<String>? types;
    try {
      final result = await widget.transport.request('GET', '/api/v1/libraries',
        session: widget.session, unlock: widget.unlock);
      final body = result['body'];
      if (result['status'] == 200 && body is List) {
        types = body.whereType<Map<Object?, Object?>>().where((row) => row['is_restricted'] != true)
          .map((row) => row['media_type']).whereType<String>().toSet();
      }
    } catch (_) {
      // Fail closed rather than showing a catalogue without a visible library.
    } finally {
      _loadingLibraryTypes = false;
      if (mounted) {
        setState(() {
          _libraryTypes = types;
          if ((_universe == 1 && !_hasMovies) || (_universe == 2 && !_hasSeries)) _universe = 0;
        });
      }
    }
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
        final incomingRevision = appearance.values['revision'];
        final currentRevision = _appearance.values['revision'];
        if (incomingRevision is int && currentRevision is int && incomingRevision < currentRevision) return;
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
    if (id is! String || !RegExp(r'^[a-f0-9-]{36}$').hasMatch(id)) return;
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
        if (device['valid_sessions'] is int) Text('${_accountLabel('Valid sessions', 'Sessions valides')} : ${device['valid_sessions']}'),
        if (DateTime.tryParse(device['last_seen_at']?.toString() ?? '') case final DateTime seen)
          Text('${_accountLabel('Last activity', 'Dernière activité')} : ${seen.toLocal()}'),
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

  void _onStreamScroll() {
    final show = _streamScroll.hasClients && _streamScroll.offset > 600;
    if (show != _showScrollTop && mounted) {
      setState(() => _showScrollTop = show);
    }
  }

  void _onSearchChanged() {
    final query = _globalSearch.text.trim();
    if (query == _lastSearchQuery) return;
    if (_lastSearchQuery.isEmpty != query.isEmpty && _streamScroll.hasClients) {
      _streamScroll.jumpTo(0);
    }
    _lastSearchQuery = query;
  }

  void _selectUniverse(int index) {
    if (index == 9 && !_hasPrivate) return;
    if (_globalSearch.text.isNotEmpty) _globalSearch.clear();
    if (_streamScroll.hasClients) _streamScroll.jumpTo(0);
    setState(() { _tab = 0; _universe = index; });
  }

  String _universeLabel(int index) => index == 7 ? _accountLabel('My list', 'Ma liste')
    : index == 8 ? _accountLabel('Favorites', 'Favoris')
    : index == 9 ? _accountLabel('Private', 'Privé') : _accountLabel(
    _universes[index].$1,
    const ['Accueil', 'Films', 'Séries', 'Musique', 'Livres',
      'Comics et mangas', 'Livres audio'][index],
  );

  void _openArea(int value) {
    if (value == 2 && !_authorized) return;
    if (value == 3) {
      widget.onLock();
      return;
    }
    setState(() => _tab = value);
    if (value == 0) _loadLibraryTypes();
    if (value == 1) {
      _loadPrivateAccess();
      _loadOwnProfiles();
      if (_accountSection == 5) _loadOwnSessions();
    }
    if (value == 2 && _adminSection == 4) _loadAccounts();
  }

  // Only implemented discovery universes are exposed here. Future server
  // capabilities must further restrict this list, not expand permissions.
  Iterable<int> get _visibleUniverses => _appearance.universeOrder
      .map(ServerAppearance.universeKeys.indexOf)
      .where((index) => index == 0 || (index == 1 && _hasMovies) || (index == 2 && _hasSeries));

  Widget _streaming(ThemeData theme, {required bool sidebar}) => Stack(
    children: [
      ListView(
        controller: _streamScroll,
        padding: EdgeInsets.all(MediaDesign.pageInset(MediaQuery.sizeOf(context).width)),
        children: [
          if (!sidebar) ...[
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final index in [..._visibleUniverses, if (_hasMovies || _hasSeries) ...[7, 8], if (_hasPrivate) 9])
                ChoiceChip(label: Text(_universeLabel(index)),
                  selected: _universe == index,
                  onSelected: (_) => _selectUniverse(index)),
            ]),
            const SizedBox(height: 16),
          ],
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _globalSearch,
            builder: (context, value, _) {
              final query = value.text.trim();
              final searching = query.isNotEmpty;
              final language = _effectiveLanguage;
              if (_universe == 9 && _hasPrivate) {
                return Card(child: ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: Text(_accountLabel('Private space', 'Espace privé')),
                  subtitle: Text(_accountLabel('Profile access is authorized. The private catalogue and requests are not enabled yet.',
                    'Ce profil est autorisé. Le catalogue et les demandes privés ne sont pas encore activés.')),
                  trailing: IconButton(onPressed: _loadPrivateAccess, icon: const Icon(Icons.refresh)),
                ));
              }
              if (!_hasMovies && !_hasSeries) {
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (_loadingLibraryTypes) const LinearProgressIndicator(),
                  Text(_accountLabel('No accessible movie or series library.', 'Aucune bibliothèque de films ou de séries accessible.')),
                  TextButton(onPressed: () => _openArea(5), child: Text(_accountLabel('Libraries', 'Bibliothèques'))),
                  TextButton(onPressed: _loadLibraryTypes, child: Text(_accountLabel('Refresh', 'Actualiser'))),
                ]);
              }
              // Only use the existing movie and series discovery capabilities.
              // Never infer access to other media or private libraries.
              if (!searching && (_universe == 7 || _universe == 8)) {
                return PersonalizedHomePanel(
                  key: ValueKey('personal-$_universe-$language'),
                  transport: widget.transport, session: widget.session, unlock: widget.unlock,
                  language: language, onLibraries: () => _openArea(5),
                  onlySection: _universe == 7 ? 'watchlist' : 'favorites',
                  motionDuration: _appearance.motionDuration(false));
              }
              if (searching || _universe == 0) {
                final mode = searching ? 'search' : 'home';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (searching) ...[
                      Text(_accountLabel('Search results', 'Résultats de recherche'),
                        style: theme.textTheme.headlineSmall),
                      const SizedBox(height: MediaDesign.space3),
                      Text(_hasMovies && _hasSeries ? _accountLabel('Movies and series', 'Films et séries') : _hasMovies ? _accountLabel('Movies', 'Films') : _accountLabel('Series', 'Séries'),
                        style: theme.textTheme.bodyMedium),
                      const SizedBox(height: MediaDesign.space6),
                    ],
                    if (_hasMovies) DiscoveryPanel(
                      key: ValueKey('$mode-movie-$language'),
                      transport: widget.transport,
                      session: widget.session,
                      unlock: widget.unlock,
                      kind: 'movie',
                      language: language,
                      searchController: _globalSearch,
                      showHero: !searching && _appearance.flag('show_hero', true),
                      afterHero: searching ? null : PersonalizedHomePanel(
                        transport: widget.transport, session: widget.session, unlock: widget.unlock,
                        language: language, onLibraries: () => _openArea(5),
                        preferences: _homePreferences, onCustomize: _homePreferencesBusy ? null : _customizeHome,
                        motionDuration: _appearance.motionDuration(false)),
                      heroHeight: _appearance.string('hero_height', 'medium'),
                      autoplayHero: _homePreferences.autoplayHero,
                      motionDuration: _appearance.motionDuration(false),
                      homeShelf: !searching,
                      groupedSearch: searching,
                      sectionTitle: searching
                        ? _accountLabel('Movies', 'Films')
                        : _accountLabel('Popular movies', 'Films populaires'),
                      onViewAll: searching ? null : () => _selectUniverse(1),
                    ),
                    if (!_hasMovies && !searching) PersonalizedHomePanel(
                      transport: widget.transport, session: widget.session, unlock: widget.unlock,
                      language: language, onLibraries: () => _openArea(5),
                        preferences: _homePreferences, onCustomize: _homePreferencesBusy ? null : _customizeHome,
                        motionDuration: _appearance.motionDuration(false)),
                    if (_hasMovies && _hasSeries) const SizedBox(height: MediaDesign.space6),
                    if (_hasSeries) DiscoveryPanel(
                      key: ValueKey('$mode-series-$language'),
                      transport: widget.transport,
                      session: widget.session,
                      unlock: widget.unlock,
                      kind: 'series',
                      language: language,
                      searchController: _globalSearch,
                      homeShelf: !searching,
                      groupedSearch: searching,
                      sectionTitle: searching
                        ? _accountLabel('Series', 'Séries')
                        : _accountLabel('Popular series', 'Séries populaires'),
                      onViewAll: searching ? null : () => _selectUniverse(2),
                    ),
                  ],
                );
              }
              return DiscoveryPanel(
                key: ValueKey('discovery-$_universe-$language'),
                transport: widget.transport,
                session: widget.session,
                unlock: widget.unlock,
                kind: _universe == 2 ? 'series' : 'movie',
                language: language,
                scrollController: _streamScroll,
                searchController: _globalSearch,
                sectionTitle: _universeLabel(_universe),
              );
            },
          ),
        ],
      ),
      if (_showScrollTop)
        Positioned(right: 24, bottom: 24, child: FloatingActionButton.small(
          heroTag: null, tooltip: _accountLabel('Back to top', 'Retour en haut'),
          onPressed: () => _streamScroll.animateTo(0,
            duration: MediaQuery.disableAnimationsOf(context) ? const Duration(milliseconds: 1) : _appearance.motionDuration(false) == Duration.zero ? const Duration(milliseconds: 1) : _appearance.motionDuration(false),
            curve: Curves.easeOutCubic),
          child: const Icon(Icons.keyboard_arrow_up),
        )),
    ],
  );

  Widget _desktopSidebar(ThemeData theme) {
    Widget entry(String label, IconData icon, bool selected, VoidCallback action) {
      final colors = theme.colorScheme;
      final tile = Material(
          color: selected ? colors.primary.withValues(alpha: .16) : Colors.transparent,
          borderRadius: MediaDesign.panelCorners(theme),
          child: InkWell(
            borderRadius: MediaDesign.panelCorners(theme), onTap: action,
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(mainAxisAlignment: _compactSidebar ? MainAxisAlignment.center : MainAxisAlignment.start,
                children: [
                  Icon(icon, size: 22, color: selected ? colors.primary : colors.onSurfaceVariant),
                  if (!_compactSidebar) ...[
                    const SizedBox(width: 12),
                    Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: selected ? colors.onSurface : colors.onSurfaceVariant))),
                  ],
                ]),
            ),
          ),
        );
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Semantics(
          selected: selected,
          label: _compactSidebar ? label : null,
          child: _compactSidebar ? Tooltip(message: label, child: tile) : tile,
        ),
      );
    }
    return ColoredBox(color: theme.colorScheme.surface, child: Column(children: [
      Align(alignment: Alignment.centerRight, child: IconButton(
        tooltip: _compactSidebar ? _accountLabel('Expand navigation', 'Déployer la navigation') : _accountLabel('Collapse navigation', 'Réduire la navigation'),
        onPressed: () => setState(() => _compactSidebar = !_compactSidebar),
        icon: Icon(_compactSidebar ? Icons.menu_open : Icons.menu),
      )),
      Expanded(child: ListView(children: [
        if (!_compactSidebar) Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
          child: Text(_accountLabel('DISCOVER', 'DÉCOUVRIR'),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant, letterSpacing: 1.1)),
        ),
        for (final index in _visibleUniverses)
          entry(_universeLabel(index), _universes[index].$2,
            _tab == 0 && _universe == index, () => _selectUniverse(index)),
        if (_hasMovies || _hasSeries) ...[
          entry(_universeLabel(7), Icons.bookmark_border, _tab == 0 && _universe == 7, () => _selectUniverse(7)),
          entry(_universeLabel(8), Icons.favorite_border, _tab == 0 && _universe == 8, () => _selectUniverse(8)),
        ],
        if (_hasPrivate) entry(_universeLabel(9), Icons.lock_outline, _tab == 0 && _universe == 9, () => _selectUniverse(9)),
        entry(_accountLabel('Libraries', 'Bibliothèques'), Icons.video_library_outlined,
          _tab == 5, () => _openArea(5)),
      ])),
      const Divider(indent: 12, endIndent: 12, height: 24),
      entry(_accountLabel('Account settings', 'Réglages du compte'),
        Icons.person_outline, _tab == 1, () => _openArea(1)),
      entry(_accountLabel('Lock profile', 'Verrouiller le profil'),
        Icons.lock_outline, false, widget.onLock),
      const SizedBox(height: MediaDesign.space3),
    ]));
  }

  Map<String, Object?>? get _activeProfile => widget.profileId == null
    ? null : _ownProfiles.where((p) => p['id'] == widget.profileId).firstOrNull;

  String get _activeProfileName => _activeProfile?['name']?.toString() ?? widget.profileName;

  Widget _activeAvatar(ThemeData theme, {double size = 40}) {
    final active = _activeProfile;
    final avatar = active == null ? widget.profileAvatar : active['avatar'];
    final fill = ProfileAvatars.color(avatar) ?? theme.colorScheme.primary;
    return Container(
      width: size, height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(
          _appearance.avatarRadius.clamp(0, size / 2).toDouble()),
      ),
      child: Text(ProfileAvatars.symbol(avatar, _activeProfileName),
        style: TextStyle(fontSize: size * .48,
          color: ServerAppearance.readable(fill, theme.colorScheme.onPrimary))),
    );
  }

  Future<void> _loadOwnProfiles() async {
    if (_loadingProfiles) return;
    setState(() { _loadingProfiles = true; _profilesError = null; });
    try {
      final result = await widget.transport.request('GET', '/api/v1/profiles', session: widget.session);
      if (!mounted) return;
      final body = result['body'];
      if (result['status'] == 200 && body is List) {
        setState(() => _ownProfiles = body.whereType<Map<Object?, Object?>>().map((p) => Map<String, Object?>.from(p)).toList());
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
    setState(() {
      _loadingAccounts = true;
      _accountsError = null;
      if (!more) _accounts = [];
    });
    try {
      final path = more ? '/api/v1/accounts?after=${Uri.encodeQueryComponent(_accountCursor!)}' : '/api/v1/accounts';
      final result = await widget.transport.request('GET', path,
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final body = result['body'];
      if (result['status'] == 200 && body is Map && body['accounts'] is List) {
        final page = (body['accounts'] as List).whereType<Map<Object?, Object?>>().map((a) => Map<String, Object?>.from(a)).toList();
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

  Future<void> _issuePairingTicket(Map<String, Object?> account) async {
    final id = account['id'];
    if (!_authorized || _loadingAccounts || _managingAccount ||
        id is! String || id.isEmpty || account['status'] != 'active') return;
    setState(() { _managingAccount = true; _accountsError = null; });
    try {
      final seconds = await showDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(_accountLabel('Pair a device', 'Associer un appareil')),
          children: [
            Padding(padding: const EdgeInsets.all(MediaDesign.space5),
              child: Text(_accountLabel(
                'This single-use ticket binds the new device to the selected account. Share it privately.',
                'Ce ticket à usage unique associe le nouvel appareil au compte sélectionné. Transmettez-le en privé.'))),
            for (final duration in [
              (3600, _accountLabel('1 hour', '1 heure')),
              (86400, _accountLabel('24 hours', '24 heures')),
              (604800, _accountLabel('7 days', '7 jours')),
            ])
              SimpleDialogOption(onPressed: () => Navigator.pop(context, duration.$1),
                child: Text(duration.$2)),
            SimpleDialogOption(onPressed: () => Navigator.pop(context),
              child: Text(_accountLabel('Cancel', 'Annuler'))),
          ],
        ),
      );
      if (!mounted || seconds == null) return;
      final response = await widget.transport.request('POST', '/api/v1/tickets',
        session: widget.session, unlock: widget.unlock,
        body: jsonEncode({'account_id': id, 'expires_in': seconds}));
      if (!mounted) return;
      final body = response['body'];
      if (response['status'] != 201 || body is! Map ||
          body['ticket'] is! String || (body['ticket'] as String).isEmpty) {
        setState(() => _accountsError = _accountLabel(
          'Unable to create pairing ticket. Check permissions and server availability.',
          'Impossible de créer le ticket. Vérifiez les autorisations et la disponibilité du serveur.'));
        return;
      }
      final ticket = body['ticket'] as String;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_accountLabel('Pairing ticket', 'Ticket d’appairage')),
          content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(account['display_name']?.toString() ?? ''),
              Text('${_accountLabel('Expires', 'Expiration')} : ${body['expires_at'] ?? '—'}'),
              const SizedBox(height: MediaDesign.space4),
              Text(_accountLabel('This secret is shown only once.', 'Ce secret ne sera affiché qu’une seule fois.')),
              const SizedBox(height: MediaDesign.space4),
              SelectableText(ticket),
            ],
          ))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context),
              child: Text(_accountLabel('Close', 'Fermer'))),
            FilledButton(onPressed: () async {
              await Clipboard.setData(ClipboardData(text: ticket));
              if (context.mounted) Navigator.pop(context);
            }, child: Text(_accountLabel('Copy and close', 'Copier et fermer'))),
          ],
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _accountsError = _accountLabel(
        'Pairing ticket creation failed.', 'La création du ticket a échoué.'));
    } finally {
      if (mounted) setState(() => _managingAccount = false);
    }
  }

  void _selectAdminSection(int index) {
    setState(() => _adminSection = index);
    if (index == 4) _loadAccounts();
  }

  Future<void> _loadOwnSessions() async {
    if (_loadingOwnSessions) return;
    setState(() { _loadingOwnSessions = true; _ownSessionsError = null; });
    try {
      final result = await widget.transport.request('GET', '/api/v1/account/sessions',
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      final data = result['body'];
      setState(() {
        if (result['status'] == 200 && data is Map && data['sessions'] is List) {
          _ownSessions = (data['sessions'] as List).whereType<Map<Object?, Object?>>().toList();
        } else {
          _ownSessions = [];
          _ownSessionsError = result['status'] == 403
            ? _accountLabel('Unlock your main profile to manage devices.', 'Déverrouillez votre profil principal pour gérer les appareils.')
            : _accountLabel('Unable to load sessions.', 'Impossible de charger les sessions.');
        }
      });
    } catch (_) {
      if (mounted) setState(() {
        _ownSessions = [];
        _ownSessionsError = _accountLabel('Unable to reach the server.', 'Serveur inaccessible.');
      });
    } finally {
      if (mounted) setState(() => _loadingOwnSessions = false);
    }
  }

  Future<void> _revokeOwnSession(Map<Object?, Object?> session) async {
    if (_revokingOwnSession || _loadingOwnSessions || session['current'] == true) return;
    final id = session['id'];
    if (id is! String || !RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(id)) return;
    setState(() => _revokingOwnSession = true);
    try {
      final confirmed = await showDialog<bool>(context: context,
        builder: (context) => AlertDialog(
          title: Text(_accountLabel('Sign out this session?', 'Déconnecter cette session ?')),
          content: Text(_accountLabel(
            'This session will lose access. The device remains approved and can sign in again.',
            'Cette session perdra son accès. L’appareil restera autorisé et pourra se reconnecter.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
            FilledButton(onPressed: () => Navigator.pop(context, true),
              child: Text(_accountLabel('Sign out', 'Déconnecter'))),
          ],
        ));
      if (!mounted || confirmed != true) return;
      final result = await widget.transport.request('DELETE', '/api/v1/account/sessions/$id',
        session: widget.session, unlock: widget.unlock);
      if (!mounted) return;
      if (result['status'] == 204) {
        await _loadOwnSessions();
      } else {
        setState(() => _ownSessionsError = _accountLabel(
          'Revocation denied or unavailable. Refresh before retrying.',
          'Déconnexion refusée ou indisponible. Actualisez avant de réessayer.'));
      }
    } catch (_) {
      if (mounted) setState(() => _ownSessionsError = _accountLabel(
        'Session revocation failed. Refresh before retrying.',
        'Échec de la déconnexion. Actualisez avant de réessayer.'));
    } finally {
      if (mounted) setState(() => _revokingOwnSession = false);
    }
  }

  Widget _personalDevices() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(_accountLabel('Active sessions', 'Sessions actives'))),
        IconButton(onPressed: _loadingOwnSessions || _revokingOwnSession ? null : _loadOwnSessions,
          tooltip: _accountLabel('Refresh', 'Actualiser'), icon: const Icon(Icons.refresh)),
      ]),
      if (_loadingOwnSessions || _revokingOwnSession) const LinearProgressIndicator(),
      if (_ownSessionsError != null) Text(_ownSessionsError!),
      for (final session in _ownSessions)
        Card(child: ListTile(
          leading: const Icon(Icons.devices_outlined),
          title: Text(session['device_name']?.toString() ?? ''),
          subtitle: Text([
            session['platform']?.toString() ?? '',
            if (session['current'] == true) _accountLabel('Current session', 'Session actuelle'),
            if (DateTime.tryParse(session['expires_at']?.toString() ?? '') case final DateTime expiry)
              '${_accountLabel('Expires', 'Expiration')} : ${MaterialLocalizations.of(context).formatCompactDate(expiry.toLocal())}',
          ].join(' · ')),
          trailing: session['current'] == true ? null : IconButton(
            tooltip: _accountLabel('Sign out session', 'Déconnecter la session'),
            onPressed: _loadingOwnSessions || _revokingOwnSession || _ownSessionsError != null
              ? null : () => _revokeOwnSession(session),
            icon: const Icon(Icons.logout)),
        )),
      if (!_loadingOwnSessions && _ownSessionsError == null && _ownSessions.isEmpty)
        Text(_accountLabel('No active sessions to display.', 'Aucune session active à afficher.')),
      const SizedBox(height: MediaDesign.space5),
      ListTile(leading: const Icon(Icons.logout),
        title: Text(_accountLabel('Sign out on this device', 'Déconnecter cet appareil')),
        onTap: _signingOut || _revokingOwnSession ? null : _signOut),
      if (_signingOut) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
    ],
  );

  Future<void> _changePassword() async {
    final changed = await showDialog<bool>(
      context: context, barrierDismissible: false,
      builder: (_) => ChangePasswordDialog(
        transport: widget.transport, session: widget.session, unlock: widget.unlock,
        language: _appearance.string('default_language', 'en')),
    );
    if (!mounted || changed != true) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_accountLabel(
      'Password changed. Other sessions were signed out.',
      'Mot de passe modifié. Les autres sessions ont été déconnectées.'))));
    await _loadOwnSessions();
  }

  String _accountLabel(String en, String fr) =>
      _effectiveLanguage == 'fr' ? fr : en;

  Widget _account(ThemeData theme) {
    final sections = [
      (_accountLabel('Profile', 'Profil'), Icons.person_outline),
      (_accountLabel('Profiles', 'Profils'), Icons.group_outlined),
      (_accountLabel('Security', 'Sécurité'), Icons.shield_outlined),
      (_accountLabel('Preferences', 'Préférences'), Icons.tune),
      (_accountLabel('Playback', 'Lecture'), Icons.play_circle_outline),
      (_accountLabel('Devices', 'Appareils'), Icons.devices_outlined),
      (_accountLabel('Notifications', 'Notifications'), Icons.notifications_outlined),
    ];
    Widget unavailable(String title, String subtitle, IconData icon) =>
        ListTile(leading: Icon(icon), title: Text(title), subtitle: Text(subtitle),
          enabled: false);
    final pending = _accountLabel('Not available yet', 'Pas encore disponible');
    final content = switch (_accountSection) {
      1 => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(_accountLabel('My profiles', 'Mes profils'), style: theme.textTheme.titleLarge)),
        IconButton(onPressed: _loadingProfiles ? null : _loadOwnProfiles, icon: const Icon(Icons.refresh), tooltip: _accountLabel('Refresh profiles', 'Actualiser les profils')),
      ]),
      if (_loadingProfiles || _savingAvatar || _creatingProfile) const LinearProgressIndicator(),
      Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
        onPressed: _loadingProfiles || _savingAvatar || _creatingProfile || _ownProfiles.length >= 10 ? null : () => _createProfile(),
        icon: const Icon(Icons.person_add_outlined), label: Text(_accountLabel('Add profile', 'Ajouter un profil')),
      )),
      if (_profilesError != null) Text(_profilesError!),
      if (_canManagePrivate) _privateProfileSettings(theme),
      for (final profile in _ownProfiles)
        Card(child: ListTile(
          leading: CircleAvatar(
            backgroundColor: ProfileAvatars.color(profile['avatar']),
            child: Text(ProfileAvatars.symbol(profile['avatar'], profile['name']?.toString() ?? 'Profile'),
              style: const TextStyle(fontSize: 24)),
          ),
          title: Text(profile['name']?.toString() ?? 'Profile'),
          subtitle: Text(profile['is_main'] == true ? _accountLabel('Main profile', 'Profil principal') : _accountLabel('Secondary profile', 'Profil secondaire')),
          trailing: profile['is_main'] == true
            ? IconButton(icon: const Icon(Icons.edit_outlined), tooltip: _accountLabel('Change avatar', 'Changer l’avatar'),
                onPressed: _savingAvatar || _loadingProfiles || _creatingProfile ? null : () => _changeAvatar(profile))
            : PopupMenuButton<String>(
                enabled: !_savingAvatar && !_loadingProfiles && !_creatingProfile,
                onSelected: (action) {
                  if (action == 'edit') _createProfile(profile);
                  if (action == 'delete') _deleteProfile(profile);
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'edit', child: Text(_accountLabel('Edit profile', 'Modifier le profil'))),
                  PopupMenuItem(value: 'delete', child: Text(_accountLabel('Delete profile', 'Supprimer le profil'))),
                ],
              ),
        )),

      ]),
      2 => Column(children: [
        ListTile(leading: const Icon(Icons.password),
          title: Text(_accountLabel('Change password', 'Modifier le mot de passe')),
          subtitle: Text(_accountLabel('Requires the unlocked main profile', 'Nécessite le profil principal déverrouillé')),
          trailing: const Icon(Icons.chevron_right),
          onTap: _signingOut ? null : _changePassword),
        ListTile(leading: const Icon(Icons.lock_outline),
          title: Text(_accountLabel('Lock profile', 'Verrouiller le profil')),
          onTap: _signingOut ? null : widget.onLock),
        ListTile(leading: const Icon(Icons.logout),
          title: Text(_accountLabel('Sign out', 'Se déconnecter')),
          onTap: _signingOut ? null : _signOut),
        if (_signingOut) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
      ]),
      3 => Column(children: [
        ListTile(leading: const Icon(Icons.language),
          title: Text(_accountLabel('Server default language', 'Langue par défaut du serveur')),
          subtitle: Text(_languages[_appearance.string('default_language', 'en')] ?? 'English')),
        ListTile(leading: const Icon(Icons.translate),
          title: Text(_accountLabel('Personal language', 'Langue personnelle')),
          subtitle: DropdownButton<String>(
            value: _personalLanguage,
            isExpanded: true,
            items: [
              DropdownMenuItem(value: '', child: Text(_accountLabel('Use server default', 'Utiliser la langue du serveur'))),
              for (final entry in _languages.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: !_profileLanguageReady || _savingPersonalLanguage ? null : (value) {
              if (value != null) _savePersonalLanguage(value);
            },
          )),
        if (_personalLanguageMessage != null) Text(_personalLanguageMessage!),
        unavailable(_accountLabel('Personal appearance', 'Apparence personnelle'), pending, Icons.palette_outlined),
        ListTile(leading: const Icon(Icons.dashboard_outlined),
          title: Text(_accountLabel('Home sections', 'Sections de l’accueil')),
          onTap: _homePreferencesBusy ? null : _customizeHome),
        ListTile(leading: const Icon(Icons.bookmark_border),
          title: Text(_accountLabel('Watchlist', 'Liste à regarder')), onTap: () => _selectUniverse(7)),
        ListTile(leading: const Icon(Icons.favorite_border),
          title: Text(_accountLabel('Favorites', 'Favoris')), onTap: () => _selectUniverse(8)),
      ]),
      4 => Column(children: [
        unavailable(_accountLabel('Audio language', 'Langue audio'), pending, Icons.audiotrack),
        unavailable(_accountLabel('Subtitles', 'Sous-titres'), pending, Icons.subtitles_outlined),
        unavailable(_accountLabel('Playback quality', 'Qualité de lecture'), pending, Icons.high_quality),
        unavailable(_accountLabel('Autoplay next episode', 'Lecture automatique de l’épisode suivant'), pending, Icons.skip_next),
        unavailable(_accountLabel('Resume playback', 'Reprendre la lecture'), pending, Icons.play_circle_outline),
        unavailable(_accountLabel('Download quality', 'Qualité des téléchargements'), pending, Icons.download_outlined),
      ]),
      5 => _personalDevices(),
      6 => _notificationPreferences(theme),
      _ => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Card(child: Padding(padding: const EdgeInsets.all(MediaDesign.space6),
          child: Row(children: [
            _activeAvatar(theme, size: 64),
            const SizedBox(width: MediaDesign.space5),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_activeProfileName, style: theme.textTheme.titleLarge),
              const SizedBox(height: MediaDesign.space2),
              Text(widget.email),
            ])),
          ]))),
        const SizedBox(height: MediaDesign.space5),
        ListTile(leading: const Icon(Icons.group_outlined),
          title: Text(_accountLabel('Manage profiles', 'Gérer les profils')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () { setState(() => _accountSection = 1); _loadOwnProfiles(); }),
        if (!_authorized && !_loading)
          TextButton(onPressed: _loadDevices, child: Text(_accountLabel('Retry server permission check', 'Revérifier les autorisations'))),
      ]),
    };
    void select(int value) {
      setState(() => _accountSection = value);
      if (value == 1) _loadOwnProfiles();
      if (value == 5) _loadOwnSessions();
    }
    return MediaSettingsLayout(
      title: _accountLabel('Account', 'Compte'),
      sections: sections,
      selected: _accountSection,
      onSelected: select,
      content: content,
    );
  }

  Future<void> _applyPublishedAppearance(ServerAppearance result) async {
    if (!mounted) return;
    setState(() => _appearance = result);
    final logo = await _assets.load(result.values['logo_asset']);
    final background = await _assets.load(result.values['background_asset']);
    if (!mounted || _appearance.values['revision'] != result.values['revision']) return;
    setState(() { _logo = logo; _background = background; });
    await _syncNativeBranding();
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

  void _selectManagedAccount(Map<String, Object?>? account) {
    final id = account?['id'];
    _managedProfileGeneration++;
    setState(() {
      _managedAccountId = id is String ? id : null;
      _managedProfiles = [];
      _managedProfilesError = null;
      _loadingManagedProfiles = false;
    });
    if (id is String) unawaited(_loadManagedProfiles(id));
  }

  Future<void> _loadManagedProfiles(String accountId) async {
    if (!_authorized || _managedAccountId != accountId || _loadingManagedProfiles) return;
    final generation = ++_managedProfileGeneration;
    setState(() {
      _loadingManagedProfiles = true;
      _managedProfilesError = null;
    });
    try {
      final result = await widget.transport.request(
        'GET', '/api/v1/accounts/${Uri.encodeComponent(accountId)}/profiles',
        session: widget.session, unlock: widget.unlock);
      if (!mounted || generation != _managedProfileGeneration ||
          _managedAccountId != accountId) return;
      final body = result['body'];
      setState(() {
        if (result['status'] == 200 && body is List) {
          _managedProfiles = body.whereType<Map<Object?, Object?>>()
            .map((p) => Map<String, Object?>.from(p)).toList();
        } else {
          _managedProfiles = [];
          _managedProfilesError = switch (result['status']) {
            404 || 405 || 501 => _accountLabel('Update the server to manage other accounts’ profiles.',
              'Mettez le serveur à jour pour gérer les profils des autres comptes.'),
            401 || 403 => _accountLabel('Administrator authorization or main-profile unlock required.',
              'Autorisation administrateur et profil principal déverrouillé requis.'),
            _ => _accountLabel('Unable to load profiles.', 'Impossible de charger les profils.'),
          };
        }
      });
    } catch (_) {
      if (mounted && generation == _managedProfileGeneration) setState(() {
        _managedProfiles = [];
        _managedProfilesError = _accountLabel('Unable to reach the server.', 'Impossible de joindre le serveur.');
      });
    } finally {
      if (mounted && generation == _managedProfileGeneration) {
        setState(() => _loadingManagedProfiles = false);
      }
    }
  }

  Future<void> _editManagedAge(Map<String, Object?> account, Map<String, Object?> profile) async {
    final accountId = account['id'];
    final profileId = profile['id'];
    if (!_authorized || _savingManagedProfile || _loadingManagedProfiles ||
        account['is_admin'] == true || profile['is_main'] == true ||
        accountId is! String || profileId is! String ||
        _managedAccountId != accountId) return;
    final existing = profile['max_age'];
    final choices = <int>{-1, 0, 6, 10, 12, 16, 18, 21,
      if (existing is int && existing >= 0 && existing <= 21) existing}.toList()..sort();
    final selected = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(_accountLabel('Age restriction', 'Restriction d’âge')),
        children: [
          Padding(padding: const EdgeInsets.all(MediaDesign.space5), child: Text(
            _accountLabel('Changing this restriction revokes the profile’s current unlock. Restricted discovery may be blocked until classification filtering is available.',
              'Modifier cette restriction invalide le déverrouillage actuel du profil. La découverte peut être bloquée tant que le filtrage par classification n’est pas disponible.'))),
          for (final age in choices)
            SimpleDialogOption(onPressed: () => Navigator.pop(context, age),
              child: Text(age == -1 ? _accountLabel('No age restriction', 'Aucune restriction d’âge')
                : _accountLabel('Maximum rating age: $age', 'Classification maximale : $age ans'))),
          SimpleDialogOption(onPressed: () => Navigator.pop(context),
            child: Text(_accountLabel('Cancel', 'Annuler'))),
        ],
      ),
    );
    if (!mounted || selected == null || _managedAccountId != accountId) return;
    final age = selected == -1 ? null : selected;
    if (age == existing) return;
    setState(() { _savingManagedProfile = true; _managedProfilesError = null; });
    try {
      final result = await widget.transport.request('PATCH',
        '/api/v1/accounts/${Uri.encodeComponent(accountId)}/profiles/${Uri.encodeComponent(profileId)}/restriction',
        session: widget.session, unlock: widget.unlock,
        body: jsonEncode({'max_age': age}));
      if (!mounted || _managedAccountId != accountId) return;
      if (result['status'] == 204) {
        await _loadManagedProfiles(accountId);
      } else {
        setState(() => _managedProfilesError = _accountLabel(
          'Restriction not saved. Check server version and administrator permissions.',
          'Restriction non enregistrée. Vérifiez la version du serveur et les autorisations administrateur.'));
      }
    } catch (_) {
      if (mounted && _managedAccountId == accountId) setState(() =>
        _managedProfilesError = _accountLabel('Unable to save the restriction.', 'Impossible d’enregistrer la restriction.'));
    } finally {
      if (mounted) setState(() => _savingManagedProfile = false);
    }
  }

  Widget _managedAccountDetails(ThemeData theme, Map<String, Object?> account) {
    final id = account['id'];
    final devices = _devices.where((d) =>
      id is String && d['locked_account_id'] == id).toList();
    final pending = _accountLabel('Server support not available yet', 'Non pris en charge par le serveur');
    final admin = account['is_admin'] == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(alignment: Alignment.centerLeft, child: TextButton.icon(
        onPressed: _savingManagedProfile ? null : () => _selectManagedAccount(null),
        icon: const Icon(Icons.arrow_back),
        label: Text(_accountLabel('All users', 'Tous les utilisateurs')),
      )),
      Text(account['display_name']?.toString() ?? _accountLabel('Account', 'Compte'),
        style: theme.textTheme.headlineMedium),
      Text(account['email']?.toString() ?? ''),
      const SizedBox(height: MediaDesign.space6),
      Text(_accountLabel('Account and security', 'Compte et sécurité'), style: theme.textTheme.titleLarge),
      Card(child: Column(children: [
        ListTile(title: Text(_accountLabel('Role', 'Rôle')),
          subtitle: Text(admin ? _accountLabel('Administrator', 'Administrateur') : _accountLabel('User', 'Utilisateur'))),
        ListTile(title: Text(_accountLabel('Status', 'État')),
          subtitle: Text(switch (account['status']) {
            'active' => _accountLabel('Active', 'Actif'),
            'disabled' => _accountLabel('Suspended', 'Suspendu'),
            'expired' => _accountLabel('Expired', 'Expiré'),
            _ => _accountLabel('Unknown', 'Inconnu'),
          })),
        ListTile(title: Text(_accountLabel('Approve own devices', 'Approuver ses appareils')),
          subtitle: Text(account['can_approve_devices'] == true
            ? _accountLabel('Allowed', 'Autorisé') : _accountLabel('Not allowed', 'Non autorisé'))),
        ListTile(title: Text(_accountLabel('Expiration', 'Expiration')),
          subtitle: Text(DateTime.tryParse(account['expires_at']?.toString() ?? '')?.toLocal().toString()
            ?? _accountLabel('No expiration', 'Sans expiration'))),
        ListTile(leading: const Icon(Icons.edit_outlined),
          title: Text(_accountLabel('Edit account settings', 'Modifier les paramètres du compte')),
          enabled: !admin && !_managingAccount && !_loadingAccounts,
          onTap: admin || _managingAccount || _loadingAccounts ? null : () => _manageAccount(account)),
      ])),
      if (_accountsError != null) Text(_accountsError!),
      const SizedBox(height: MediaDesign.space6),
      Row(children: [
        Expanded(child: Text(_accountLabel('Profiles', 'Profils'), style: theme.textTheme.titleLarge)),
        IconButton(onPressed: _loadingManagedProfiles || _savingManagedProfile || id is! String
          ? null : () => _loadManagedProfiles(id),
          tooltip: _accountLabel('Refresh', 'Actualiser'), icon: const Icon(Icons.refresh)),
      ]),
      if (_loadingManagedProfiles || _savingManagedProfile) const LinearProgressIndicator(),
      Card(child: Column(children: [
        ListTile(leading: const Icon(Icons.group_outlined),
          title: Text(_accountLabel('Number of profiles', 'Nombre de profils')),
          subtitle: Text(account['profile_count']?.toString() ?? '—')),
        for (final profile in _managedProfiles)
          ListTile(
            leading: CircleAvatar(
              backgroundColor: ProfileAvatars.color(profile['avatar']) ?? theme.colorScheme.primaryContainer,
              child: Text(ProfileAvatars.symbol(profile['avatar'], profile['name']?.toString() ?? '')),
            ),
            title: Text(profile['name']?.toString() ?? ''),
            subtitle: Text([
              profile['is_main'] == true ? _accountLabel('Main profile', 'Profil principal')
                : _accountLabel('Secondary profile', 'Profil secondaire'),
              if (profile['pin_required'] == true) _accountLabel('PIN required', 'PIN requis'),
              profile['max_age'] is int ? _accountLabel('Maximum age: ${profile['max_age']}', 'Âge maximal : ${profile['max_age']} ans')
                : _accountLabel('No age restriction', 'Sans restriction d’âge'),
            ].join(' · ')),
            trailing: admin || profile['is_main'] == true ? null : IconButton(
              tooltip: _accountLabel('Edit age restriction', 'Modifier la restriction d’âge'),
              icon: const Icon(Icons.edit_outlined),
              onPressed: _savingManagedProfile || _loadingManagedProfiles ? null
                : () => _editManagedAge(account, profile)),
          ),
      ])),
      if (_managedProfilesError != null) Padding(
        padding: const EdgeInsets.all(MediaDesign.space3),
        child: Text(_managedProfilesError!)),
      const SizedBox(height: MediaDesign.space6),
      Text(_accountLabel('Library access', 'Accès aux bibliothèques'), style: theme.textTheme.titleLarge),
      Card(child: ListTile(leading: const Icon(Icons.lock_outline),
        title: Text(_accountLabel('Library permissions', 'Autorisations des bibliothèques')),
        subtitle: Text(pending), enabled: false)),
      if (id is String) Card(child: PrivateAccountGrant(key: ValueKey(id),
        transport: widget.transport, session: widget.session, unlock: widget.unlock,
        accountId: id, language: _effectiveLanguage, onChanged: _loadPrivateAccess)),
      const SizedBox(height: MediaDesign.space6),
      Row(children: [
        Expanded(child: Text(_accountLabel('Devices linked to this account', 'Appareils liés à ce compte'),
          style: theme.textTheme.titleLarge)),
        IconButton(onPressed: _loading ? null : _loadDevices,
          tooltip: _accountLabel('Refresh', 'Actualiser'), icon: const Icon(Icons.refresh)),
      ]),
      Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
        onPressed: _managingAccount || _loadingAccounts || account['status'] != 'active'
          ? null : () => _issuePairingTicket(account),
        icon: const Icon(Icons.add_link),
        label: Text(_accountLabel('Pair a new device', 'Associer un nouvel appareil')),
      )),
      const SizedBox(height: MediaDesign.space4),
      if (_loading || _mutatingDevice || _managingAccount) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (_deviceMessage != null) Text(_deviceMessage!),
      if (!_loading && _error == null && devices.isEmpty)
        Text(_accountLabel('No devices explicitly linked to this account.',
          'Aucun appareil explicitement lié à ce compte.')),
      for (final device in devices) _deviceCard(device),
      const SizedBox(height: MediaDesign.space3),
      Text(_accountLabel('Shared or unlocked devices may not appear in this list.',
        'Les appareils partagés ou sans compte assigné peuvent ne pas apparaître ici.'),
        style: theme.textTheme.bodySmall),
    ]);
  }

  Widget _administration(ThemeData theme) {
    final sections = [
      (_accountLabel('Dashboard', 'Tableau de bord'), Icons.dashboard_outlined),
      (_accountLabel('Devices', 'Appareils'), Icons.devices_outlined),
      (_accountLabel('Appearance', 'Apparence'), Icons.palette_outlined),
      (_accountLabel('Languages', 'Langues'), Icons.language),
      (_accountLabel('Users', 'Utilisateurs'), Icons.people_outline),
      (_accountLabel('Metadata providers', 'Métadonnées'), Icons.storage_outlined),
      (_accountLabel('External integrations', 'Intégrations'), Icons.extension_outlined),
      (_accountLabel('About', 'À propos'), Icons.info_outline),
      (_accountLabel('Libraries', 'Bibliothèques'), Icons.video_library_outlined),
      (_accountLabel('Downloads', 'Téléchargements'), Icons.download_outlined),
    ];
    Widget content;
    if (_adminSection == 9) {
      content = DownloadSettings(transport: widget.transport, session: widget.session,
        unlock: widget.unlock, language: _effectiveLanguage);
    } else if (_adminSection == 8) {
      content = LibrariesPanel(
        key: const ValueKey('admin-libraries'),
        transport: widget.transport, session: widget.session, unlock: widget.unlock,
        language: _appearance.string('default_language', 'en'), admin: true,
      );
    } else if (_adminSection == 1) {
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
    } else if (_adminSection == 5 || _adminSection == 6) {
      final metadata = _adminSection == 5;
      final entries = metadata
          ? const [
              ('TMDB', 'Movies and TV shows · free non-commercial API'),
              ('Fanart.tv', 'Artwork · free personal key'),
              ('MusicBrainz', 'Music metadata · no API key'),
              ('Open Library', 'Books · no API key'),
              ('TPDB', 'Artwork · official free API access not yet verified'),
            ]
          : const [
              ('Sonarr', 'TV series'),
              ('Radarr', 'Movies'),
              ('Lidarr', 'Music'),
              ('Prowlarr', 'Indexer management'),
              ('Bazarr', 'Subtitles'),
            ];
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(metadata ? 'Metadata providers' : 'External integrations',
          style: theme.textTheme.headlineSmall),
        const SizedBox(height: 12),
        Text(metadata
          ? 'Free access only. Your own credentials will be stored on the server.'
          : 'Connect your existing self-hosted services using their API credentials.'),
        const SizedBox(height: 16),
        if (metadata) ...[
          for (final provider in const [
            ('tmdb', 'TMDB', 'Movies and TV shows'),
            ('fanart', 'Fanart.tv', 'Artwork and logos'),
            ('stashdb', 'StashDB', 'Private metadata · connection test only'),
          ])
            ProviderCredentialCard(
              key: ValueKey(provider.$1),
              provider: provider.$1, name: provider.$2,
              description: provider.$3, transport: widget.transport,
              session: widget.session, unlock: widget.unlock,
            ),
          const SizedBox(height: 8),
        ] else
          ArrIntegrations(transport: widget.transport, session: widget.session,
            unlock: widget.unlock, language: _appearance.string('default_language', 'en')),
        for (final entry in entries.where((entry) => metadata
          ? entry.$1 != 'TMDB' && entry.$1 != 'Fanart.tv'
          : !const ['Prowlarr', 'Sonarr', 'Radarr'].contains(entry.$1)))
          Card(child: ListTile(
            leading: Icon(metadata ? Icons.storage_outlined : Icons.extension_outlined),
            title: Text(entry.$1),
            subtitle: Text(entry.$2),
            trailing: const Icon(Icons.lock_clock_outlined),
          )),
      ]);
    } else if (_adminSection == 7) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_accountLabel('About Lartheca', 'À propos de Lartheca'),
          style: theme.textTheme.headlineSmall),
        const SizedBox(height: MediaDesign.space6),
        Card(child: Padding(padding: const EdgeInsets.all(MediaDesign.space6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_appearance.name, style: theme.textTheme.titleLarge),
            const SizedBox(height: MediaDesign.space3),
            Text(_accountLabel('Powered by Lartheca · Development alpha',
              'Propulsé par Lartheca · Alpha de développement')),
          ]))),
        const SizedBox(height: MediaDesign.space6),
        ServerHealthCard(transport: widget.transport, language: _appearance.string('default_language', 'en')),
        const SizedBox(height: MediaDesign.space6),
        Text(_accountLabel('Metadata and contributions', 'Métadonnées et contributions'),
          style: theme.textTheme.titleLarge),
        const SizedBox(height: MediaDesign.space3),
        Text(_accountLabel('This product uses the TMDB API but is not endorsed or certified by TMDB.',
          'Ce produit utilise l’API TMDB, mais n’est ni approuvé ni certifié par TMDB.')),
        const SizedBox(height: MediaDesign.space3),
        Text(_accountLabel('Optional artwork provider: Fanart.tv.',
          'Fournisseur facultatif d’illustrations : Fanart.tv.')),
      ]);
    } else if (_adminSection == 4) {
      final selectedAccount = _loadingAccounts
        ? null : _accounts.where((a) => a['id'] == _managedAccountId).firstOrNull;
      content = selectedAccount != null ? _managedAccountDetails(theme, selectedAccount) : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(_accountLabel('Users', 'Utilisateurs'), style: theme.textTheme.headlineSmall)),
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
            onTap: _managingAccount || _loadingAccounts || _savingManagedProfile ? null : () => _selectManagedAccount(account),
          )),
        if (_accountCursor != null) TextButton(onPressed: _loadingAccounts ? null : () => _loadAccounts(more: true), child: Text(_accountLabel('Load more', 'Charger plus'))),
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
        Text(_accountLabel('Appearance', 'Apparence'), style: theme.textTheme.headlineSmall),
        const SizedBox(height: MediaDesign.space5),
        if (_appearanceAvailable)
          ThemeStudio(initial: _appearance, transport: widget.transport,
            session: widget.session, unlock: widget.unlock,
            onPublished: (result) => unawaited(_applyPublishedAppearance(result)))
        else ...[
          Text(_accountLabel('Appearance API unavailable', 'Service d’apparence indisponible')),
          TextButton(onPressed: _fetchingAppearance ? null : _loadAppearance,
            child: Text(_accountLabel('Retry', 'Réessayer'))),
        ],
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
    return MediaSettingsLayout(
      title: _accountLabel('Server administration', 'Administration serveur'),
      sections: sections,
      selected: _adminSection,
      onSelected: _selectAdminSection,
      content: content,
      showSectionTitle: false,
    );
  }

  Widget _notificationPreferences(ThemeData theme) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(_accountLabel('Notification preferences are not yet supported by the server.',
        'Les préférences de notification ne sont pas encore prises en charge par le serveur.'),
        style: theme.textTheme.bodyMedium),
      const SizedBox(height: MediaDesign.space5),
      for (final option in [
        (_accountLabel('New episodes', 'Nouveaux épisodes'), Icons.tv),
        (_accountLabel('New seasons', 'Nouvelles saisons'), Icons.video_library_outlined),
        (_accountLabel('Requested title available', 'Contenu demandé disponible'), Icons.movie_outlined),
        (_accountLabel('Download completed', 'Téléchargement terminé'), Icons.download_outlined),
        (_accountLabel('Security alerts', 'Alertes de sécurité'), Icons.shield_outlined),
      ])
        ListTile(leading: Icon(option.$2), title: Text(option.$1),
          trailing: const Switch(value: false, onChanged: null), enabled: false),
    ],
  );

  Widget _notifications(ThemeData theme) => ListView(
    padding: const EdgeInsets.all(MediaDesign.space6),
    children: [
      Text(_accountLabel('Notifications', 'Notifications'), style: theme.textTheme.headlineMedium),
      const SizedBox(height: MediaDesign.space7),
      Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(children: [
          Icon(Icons.notifications_none, size: 56, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(height: MediaDesign.space5),
          Text(_accountLabel('Notification service unavailable', 'Service de notifications indisponible'),
            style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: MediaDesign.space3),
          Text(_accountLabel('New episodes, seasons and requested media will appear here when the server supports notifications.',
            'Les nouveaux épisodes, saisons et contenus demandés apparaîtront ici lorsque le serveur prendra en charge les notifications.'),
            textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
          const SizedBox(height: MediaDesign.space5),
          OutlinedButton(onPressed: () {
            setState(() => _accountSection = 6);
            _openArea(1);
          }, child: Text(_accountLabel('Notification settings', 'Réglages des notifications'))),
        ]),
      )),
    ],
  );

  Widget _navigation({required bool vertical}) {
    final entries = [
      (0, _accountLabel('Media', 'Médias'), Icons.play_circle_outline),
      (5, _accountLabel('Libraries', 'Bibliothèques'), Icons.video_library_outlined),
      (1, _accountLabel('Account', 'Compte'), Icons.person_outline),
    ];
    final children = [
      for (final entry in entries)
        Padding(
          padding: const EdgeInsets.all(MediaDesign.space2),
          child: Semantics(
            selected: _tab == entry.$1,
            child: TextButton.icon(
              icon: Icon(entry.$3, size: 20),
              label: Text(entry.$2),
              style: TextButton.styleFrom(
                foregroundColor: _tab == entry.$1
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.onSurface,
              ),
              onPressed: () => _openArea(entry.$1),
            ),
          ),
        ),
    ];
    return vertical
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)
        : Wrap(alignment: WrapAlignment.center, children: children);
  }

  @override
  Widget build(BuildContext context) {
    final theme = MediaDesign.components(_appearance.theme(Theme.of(context)),
      controlRadius: _appearance.radius);
    return Theme(
      data: theme,
      child: Builder(builder: (context) {
        final narrow = MediaQuery.sizeOf(context).width < 700;
        final preferred = _appearance.string(narrow ? 'navigation_mobile' : 'navigation', 'adaptive');
        final placement = preferred == 'adaptive' ? (narrow ? 'bottom' : 'left') :
            preferred == 'left' && narrow ? 'bottom' : preferred;
        final page = switch (_tab) {
          1 => _account(theme),
          2 when _authorized => _administration(theme),
          4 => _notifications(theme),
          5 => ListView(
            padding: EdgeInsets.all(MediaDesign.pageInset(MediaQuery.sizeOf(context).width)),
            children: [LibrariesPanel(
              key: const ValueKey('profile-libraries'),
              transport: widget.transport, session: widget.session, unlock: widget.unlock,
              language: _appearance.string('default_language', 'en'),
            )],
          ),
          _ => _streaming(theme, sidebar: placement == 'left'),
        };
        return Scaffold(
          appBar: AppBar(
            leading: _tab == 0 ? null : IconButton(
              tooltip: _accountLabel('Back to media', 'Retour aux médias'),
              onPressed: () => _openArea(0), icon: const Icon(Icons.arrow_back)),
            automaticallyImplyLeading: false,
            toolbarHeight: (_appearance.logoHeight + 16).clamp(64.0, 76.0).toDouble(),
            titleSpacing: MediaDesign.space5,
            title: Row(children: [
              if (_logo != null)
                Image.memory(_logo!, height: _appearance.logoHeight,
                  width: narrow ? 36 : _appearance.logoWidth, fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(Icons.play_circle_outline)),
              if (_logo == null || (!narrow && _appearance.flag('show_service_name', true)))
                Flexible(flex: 2, child: Padding(
                  padding: const EdgeInsets.only(right: MediaDesign.space5),
                  child: Text(_appearance.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)))),
              if (_tab == 0 && _universe != 9) ...[
                if (!narrow) const SizedBox(width: MediaDesign.space5),
                Expanded(flex: 4, child: Align(alignment: Alignment.centerRight,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: SizedBox(height: MediaDesign.controlHeight,
                      child: TextField(
                        controller: _globalSearch,
                        maxLength: 100,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: _hasMovies && _hasSeries ? _accountLabel('Search movies and series…', 'Rechercher films et séries…')
                            : _hasSeries ? _accountLabel('Search series…', 'Rechercher des séries…')
                            : _accountLabel('Search movies…', 'Rechercher des films…'),
                          prefixIcon: const Icon(Icons.search, size: 20),
                          counterText: '',
                          suffixIcon: ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _globalSearch,
                            builder: (_, value, __) => value.text.isEmpty
                              ? const SizedBox.shrink()
                              : IconButton(tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                                  onPressed: _globalSearch.clear, icon: const Icon(Icons.close, size: 18)),
                          ),
                        ),
                      ),
                    ),
                  ),
                )),
              ],
            ]),
            actions: [
              if (_tab == 0) IconButton(
                tooltip: _accountLabel('Notifications', 'Notifications'),
                icon: const Icon(Icons.notifications_none),
                onPressed: () => _openArea(4),
              ),
              PopupMenuButton<int>(
                tooltip: _activeProfileName,
                enabled: !_signingOut,
                onSelected: _openArea,
                itemBuilder: (_) => [
                  PopupMenuItem<int>(enabled: false, child: Row(children: [
                    _activeAvatar(theme, size: 32),
                    const SizedBox(width: MediaDesign.space3),
                    Expanded(child: Text(_activeProfileName)),
                  ])),
                  const PopupMenuDivider(),
                  PopupMenuItem(value: 0, child: Text(_accountLabel('Media', 'Médias'))),
                  PopupMenuItem(value: 1, child: Text(_accountLabel('Account settings', 'Réglages du compte'))),
                  if (_authorized) PopupMenuItem(value: 2,
                    child: Text(_accountLabel('Server administration', 'Administration serveur'))),
                  const PopupMenuDivider(),
                  PopupMenuItem(value: 3, child: Text(_accountLabel('Switch profile', 'Changer de profil'))),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: MediaDesign.space5),
                  child: _activeAvatar(theme),
                ),
              ),
            ],
          ),
          body: Stack(fit: StackFit.expand, children: [
            if (_background != null)
              IgnorePointer(child: Opacity(opacity: 0.12, child: Image.memory(
                _background!, fit: BoxFit.cover, errorBuilder: (context, error, stackTrace) => const SizedBox.shrink()))),
            placement == 'left' && (_tab == 0 || _tab == 5)
            ? Row(children: [
                SizedBox(width: _compactSidebar ? 72 : 224, child: _desktopSidebar(theme)),
                const VerticalDivider(width: 1),
                Expanded(child: page),
              ])
            : Column(children: [
                if (placement != 'bottom' && (_tab == 0 || _tab == 5)) _navigation(vertical: false),
                Expanded(child: page),
                if (placement == 'bottom' && _tab != 2)
                  SafeArea(top: false, child: _navigation(vertical: false)),
              ]),
          ]),
        );
      }),
    );
  }
}
