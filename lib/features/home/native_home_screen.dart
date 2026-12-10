import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';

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
  int _tab = 0;
  int _universe = 0;
  bool _authorized = false;
  bool _loading = true;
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

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    try {
      await widget.onSignOut();
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Widget _streaming() => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < _universes.length; i++)
            ChoiceChip(
              avatar: Icon(_universes[i].$2, size: 18),
              label: Text(_universes[i].$1),
              selected: _universe == i,
              onSelected: (_) => setState(() => _universe = i),
            ),
        ],
      ),
      const SizedBox(height: 24),
      Container(
        constraints: const BoxConstraints(minHeight: 220),
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [
            Theme.of(context).colorScheme.primaryContainer,
            Theme.of(context).colorScheme.surfaceContainerHighest,
          ]),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_universes[_universe].$2, size: 44),
            const SizedBox(height: 16),
            Text(_universe == 0 ? 'Welcome, ${widget.profileName}' : _universes[_universe].$1,
              style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 12),
            const Text('Your personal media collection'),
          ],
        ),
      ),
      const SizedBox(height: 28),
      Text('Your library', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      const Text('The media catalog is not connected yet. No sample titles are displayed.'),
    ],
  );

  Widget _account() => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text('Account settings', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 16),
      ListTile(leading: const Icon(Icons.person_outline), title: Text(widget.profileName), subtitle: Text(widget.email)),
      ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Lock profile'), onTap: _signingOut ? null : widget.onLock),
      ListTile(leading: const Icon(Icons.logout), title: const Text('Sign out'), onTap: _signingOut ? null : _signOut),
      if (_signingOut) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (!_authorized && !_loading) TextButton(onPressed: _loadDevices, child: const Text('Retry server permission check')),
    ],
  );

  Widget _administration() => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text('Server administration', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 16),
      const ListTile(leading: Icon(Icons.check_circle_outline), title: Text('Connected via iroh')),
      Row(children: [
        Expanded(child: Text('Managed devices', style: Theme.of(context).textTheme.titleLarge)),
        IconButton(onPressed: _loading ? null : _loadDevices, icon: const Icon(Icons.refresh), tooltip: 'Refresh devices'),
      ]),
      if (_loading) const LinearProgressIndicator(),
      for (final device in _devices)
        ListTile(
          leading: const Icon(Icons.devices),
          title: Text(device['name']?.toString() ?? 'Device'),
          subtitle: Text(device['platform']?.toString() ?? ''),
          trailing: Text(device['status']?.toString() ?? ''),
        ),
      if (!_loading && _devices.isEmpty) const Text('No managed devices.'),
      const SizedBox(height: 24),
      const Text('Library configuration and further administration controls are not yet connected.'),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('LARTHECA', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 2)),
      actions: [
        IconButton(onPressed: _signingOut ? null : widget.onLock, icon: const Icon(Icons.lock_outline), tooltip: 'Lock profile'),
      ],
    ),
    body: Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            ChoiceChip(label: const Text('Streaming'), selected: _tab == 0, onSelected: (_) => setState(() => _tab = 0)),
            ChoiceChip(label: const Text('Account settings'), selected: _tab == 1, onSelected: (_) => setState(() => _tab = 1)),
            if (_authorized)
              ChoiceChip(label: const Text('Server administration'), selected: _tab == 2, onSelected: (_) => setState(() => _tab = 2)),
          ],
        ),
        const Divider(),
        Expanded(child: switch (_tab) {
          1 => _account(),
          2 when _authorized => _administration(),
          _ => _streaming(),
        }),
      ],
    ),
  );
}
