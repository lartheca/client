import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';
import '../../core/appearance/server_appearance.dart';

class ThemeStudio extends StatefulWidget {
  const ThemeStudio({
    super.key,
    required this.initial,
    required this.transport,
    required this.session,
    required this.unlock,
  });

  final ServerAppearance initial;
  final NativeTransport transport;
  final String session;
  final String unlock;

  @override
  State<ThemeStudio> createState() => _ThemeStudioState();
}

class _ThemeStudioState extends State<ThemeStudio> {
  late Map<String, Object?> _draft = Map.of(widget.initial.values);
  final _form = GlobalKey<FormState>();
  int _generation = 0;
  bool _publishing = false;
  String? _message;

  static const _palettes = {
    'Cinema': ['#E50914', '#101010', '#252525', '#FFFFFF'],
    'Midnight': ['#AD83FF', '#100D1C', '#302346', '#FFFFFF'],
    'Ocean': ['#45A5FF', '#08192B', '#193B56', '#FFFFFF'],
    'Forest': ['#51D9A2', '#0B1C17', '#204437', '#FFFFFF'],
    'Ivory': ['#766047', '#F4F2ED', '#DCD7CD', '#222222'],
    'Obsidian': ['#E8E8E8', '#080808', '#232323', '#FFFFFF'],
  };

  void _change(String key, Object? value) {
    setState(() {
      _draft[key] = value;
      _message = null;
    });
  }

  void _preset(String name) {
    final colors = _palettes[name]!;
    setState(() {
      _draft.addAll({
        'primary': colors[0], 'background': colors[1],
        'surface': colors[2], 'text': colors[3],
        'theme_mode': name == 'Ivory' ? 'light' : 'dark',
      });
      _generation++;
      _message = null;
    });
  }

  void _reset() {
    setState(() {
      _draft = {...ServerAppearance.defaults().values,
        'revision': widget.initial.values['revision']};
      _generation++;
      _message = null;
    });
  }

  Future<void> _publish() async {
    if (_publishing || !(_form.currentState?.validate() ?? false)) return;
    setState(() { _publishing = true; _message = null; });
    try {
      final result = await widget.transport.request(
        'PUT', '/api/v1/appearance', body: jsonEncode(_draft),
        session: widget.session, unlock: widget.unlock,
      );
      if (!mounted) return;
      final published = ServerAppearance.parse(result['body']);
      if (result['status'] == 200 && published != null) {
        Navigator.of(context).pop(published);
        return;
      }
      setState(() => _message = switch (result['status']) {
        403 => 'Administrator permission and a current main-profile unlock are required.',
        409 => 'Another administrator changed the theme. Close the editor and reload before publishing.',
        400 => 'The server rejected these settings.',
        401 => 'Your session is no longer valid.',
        _ => 'Publication failed. Your draft is still here.',
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Publication failed. Your draft is still here.');
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  Widget _text(String key, String title, int limit, {bool color = false, bool required = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        key: ValueKey('$key-$_generation'),
        initialValue: _draft[key]?.toString() ?? '',
        enabled: !_publishing,
        maxLength: limit,
        decoration: InputDecoration(labelText: title, border: const OutlineInputBorder(),
          hintText: color ? '#RRGGBB (empty = default)' : null),
        validator: (value) {
          final text = value ?? '';
          if (required && text.trim().isEmpty) return 'Required';
          if (color && text.isNotEmpty && !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(text)) {
            return 'Use #RRGGBB';
          }
          return null;
        },
        onChanged: (value) {
          if (color && value.isEmpty) {
            setState(() => _draft.remove(key));
          } else {
            _change(key, value);
          }
        },
      ),
    );
  }

  Future<void> _pickColor(String key) async {
    final initial = ServerAppearance(_draft).color(key, const Color(0xFF8B83FF));
    var hsv = HSVColor.fromColor(initial);
    final selected = await showDialog<Color>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, update) =>
        AlertDialog(
          title: Text('Choose $key color'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(height: 64, color: hsv.toColor()),
                const Text('Hue'),
                Slider(value: hsv.hue, max: 360,
                  onChanged: (value) => update(() => hsv = hsv.withHue(value))),
                const Text('Saturation'),
                Slider(value: hsv.saturation,
                  onChanged: (value) => update(() => hsv = hsv.withSaturation(value))),
                const Text('Brightness'),
                Slider(value: hsv.value,
                  onChanged: (value) => update(() => hsv = hsv.withValue(value))),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final color in [
                    Colors.red, Colors.orange, Colors.amber, Colors.green,
                    Colors.teal, Colors.blue, Colors.indigo, Colors.purple,
                    Colors.pink, Colors.white, Colors.black,
                  ])
                    Semantics(
                      button: true,
                      label: 'Color swatch',
                      child: InkWell(
                        onTap: () => update(() => hsv = HSVColor.fromColor(color)),
                        child: Container(width: 32, height: 32,
                          decoration: BoxDecoration(color: color,
                            border: Border.all(color: Theme.of(context).colorScheme.outline),
                            borderRadius: BorderRadius.circular(6))),
                      ),
                    ),
                ]),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, hsv.toColor()),
              child: const Text('Use color')),
          ],
        ),
      ),
    );
    if (!mounted || selected == null) return;
    final hex = (selected.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
    setState(() {
      _draft[key] = '#$hex';
      _generation++;
      _message = null;
    });
  }

  Widget _colorField(String key) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: _text(key, key, 7, color: true)),
      const SizedBox(width: 8),
      IconButton(
        tooltip: 'Choose $key color',
        onPressed: _publishing ? null : () => _pickColor(key),
        icon: Container(width: 28, height: 28,
          decoration: BoxDecoration(
            color: ServerAppearance(_draft).color(key, const Color(0xFF8B83FF)),
            border: Border.all(color: Theme.of(context).colorScheme.outline),
            borderRadius: BorderRadius.circular(6),
          )),
      ),
    ],
  );

  Widget _universeEditor() {
    final order = ServerAppearance(_draft).universeOrder;
    const labels = {
      'home': 'For you', 'movies': 'Movies', 'series': 'Series',
      'music': 'Music', 'books': 'Books', 'comics': 'Comics & manga',
      'audiobooks': 'Audiobooks',
    };
    void move(int from, int to) {
      if (_publishing || to < 0 || to >= order.length) return;
      final next = List<String>.of(order);
      next.insert(to, next.removeAt(from));
      _change('universe_order', next);
    }
    return ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorder: (from, to) => move(from, to > from ? to - 1 : to),
      children: [
        for (var i = 0; i < order.length; i++)
          ListTile(
            key: ValueKey(order[i]),
            leading: _publishing ? const Icon(Icons.drag_handle) :
              ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
            title: Text(labels[order[i]] ?? order[i]),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: 'Move up', icon: const Icon(Icons.arrow_upward),
                onPressed: _publishing || i == 0 ? null : () => move(i, i - 1)),
              IconButton(tooltip: 'Move down', icon: const Icon(Icons.arrow_downward),
                onPressed: _publishing || i == order.length - 1 ? null : () => move(i, i + 1)),
            ]),
          ),
      ],
    );
  }

  Widget _choice(String key, String label, List<String> options, String fallback) {
    final value = _draft[key];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: options.contains(value) ? value as String : fallback,
            isExpanded: true,
            items: [for (final option in options) DropdownMenuItem(value: option, child: Text(option))],
            onChanged: _publishing ? null : (value) => _change(key, value),
          ),
        ),
      ),
    );
  }

  Widget _preview() {
    final appearance = ServerAppearance(_draft);
    final theme = appearance.theme(Theme.of(context));
    return Theme(
      data: theme,
      child: Builder(builder: (context) => Material(
        color: theme.scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(appearance.name, style: theme.textTheme.headlineSmall?.copyWith(
                color: ServerAppearance.readable(theme.scaffoldBackgroundColor, theme.colorScheme.primary))),
              const SizedBox(height: 12),
              Wrap(spacing: 8, children: [
                for (final title in ['Streaming', 'Account', 'Server'])
                  Chip(label: Text(title)),
              ]),
              if (appearance.flag('show_hero', true))
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  constraints: BoxConstraints(minHeight: switch (appearance.string('hero_height', 'medium')) {
                    'small' => 80, 'large' => 180, _ => 120,
                  }),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(appearance.radius)),
                  child: Text(appearance.string('tagline', 'Your personal media collection'),
                    style: theme.textTheme.titleLarge?.copyWith(color: theme.colorScheme.onPrimaryContainer)),
                ),
              FilledButton(onPressed: () {}, child: const Text('Button preview')),
              const SizedBox(height: 12),
              Text('Navigation: ${appearance.string('navigation', 'adaptive')}', style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      )),
    );
  }

  Widget _editor() => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Presets', style: Theme.of(context).textTheme.titleLarge),
        Wrap(spacing: 8, children: [
          for (final name in _palettes.keys)
            ActionChip(label: Text(name), onPressed: _publishing ? null : () => _preset(name)),
        ]),
        const SizedBox(height: 20),
        Text('Identity', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        _text('name', 'Service name', 64, required: true),
        _text('tagline', 'Tagline', 160),
        _text('welcome_message', 'Profile welcome message', 240),
        Text('Typography and profiles', style: Theme.of(context).textTheme.titleLarge),
        _choice('font_family', 'Font family', ['system', 'sans', 'serif', 'rounded', 'mono'], 'system'),
        _choice('font_weight', 'Font weight', ['regular', 'medium', 'bold'], 'regular'),
        Text('Text size: ${(ServerAppearance(_draft).textScale * 100).round()}%'),
        Slider(value: ServerAppearance(_draft).textScale, min: 0.9, max: 1.3, divisions: 8,
          onChanged: _publishing ? null : (value) => _change('text_scale', value)),
        _choice('avatar_shape', 'Profile avatar shape', ['square', 'rounded', 'circle'], 'rounded'),
        _choice('avatar_size', 'Profile avatar size', ['small', 'medium', 'large'], 'medium'),
        _choice('motion', 'Animation intensity', ['none', 'subtle', 'full'], 'subtle'),
        Text('Colors', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        for (final key in ['primary', 'secondary', 'accent', 'background', 'surface', 'text'])
          _colorField(key),
        _choice('theme_mode', 'Theme mode', ['dark', 'light', 'system'], 'dark'),
        Text('Navigation and buttons', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        _choice('navigation', 'Desktop navigation', ['adaptive', 'top', 'left', 'bottom'], 'adaptive'),
        _choice('navigation_mobile', 'Mobile navigation', ['adaptive', 'top', 'bottom'], 'adaptive'),
        _choice('button_shape', 'Button shape', ['square', 'rounded', 'pill'], 'rounded'),
        _choice('button_size', 'Button size', ['compact', 'normal', 'large'], 'normal'),
        Text('Streaming home', style: Theme.of(context).textTheme.titleLarge),
        SwitchListTile(
          title: const Text('Show hero banner'),
          value: _draft['show_hero'] != false,
          onChanged: _publishing ? null : (value) => _change('show_hero', value),
        ),
        _choice('hero_height', 'Hero height', ['small', 'medium', 'large'], 'medium'),
        const SizedBox(height: 16),
        Text('Universe order', style: Theme.of(context).textTheme.titleLarge),
        const Text('Drag categories or use the arrows to change their order on connected clients.'),
        _universeEditor(),
        if (_message != null) Padding(padding: const EdgeInsets.all(12), child: Text(_message!)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_publishing,
    child: Scaffold(
      appBar: AppBar(title: const Text('Theme Studio')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text('Preview changes locally, then publish to connected clients.'),
          const SizedBox(height: 16),
          _preview(),
          const SizedBox(height: 24),
          _editor(),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(alignment: WrapAlignment.end, spacing: 12, runSpacing: 8, children: [
            OutlinedButton(onPressed: _publishing ? null : _reset, child: const Text('Reset draft')),
            OutlinedButton(onPressed: _publishing ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
            FilledButton(onPressed: _publishing ? null : _publish,
              child: Text(_publishing ? 'Publishing…' : 'Publish to server')),
          ]),
        ),
      ),
    ),
  );
}
