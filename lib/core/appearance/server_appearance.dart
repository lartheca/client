import 'package:flutter/material.dart';

class ServerAppearance {
  ServerAppearance(Map<String, Object?> values)
      : values = Map.unmodifiable(values);
  factory ServerAppearance.defaults() => ServerAppearance(
    {'schema_version': 1, 'revision': 0, 'name': 'Lartheca'},
  );
  final Map<String, Object?> values;

  static ServerAppearance? parse(Object? body) {
    if (body is! Map || body['schema_version'] != 1 ||
        body['revision'] is! int || body['name'] is! String) return null;
    return ServerAppearance(Map<String, Object?>.from(body));
  }

  String string(String key, String fallback) {
    final value = values[key];
    return value is String && value.isNotEmpty ? value : fallback;
  }

  bool flag(String key, bool fallback) {
    final value = values[key];
    return value is bool ? value : fallback;
  }

  Color color(String key, Color fallback) {
    final value = values[key];
    if (value is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
      return fallback;
    }
    return Color(0xFF000000 | int.parse(value.substring(1), radix: 16));
  }

  String get name => string('name', 'Lartheca');
  double get radius => switch (string('button_shape', 'rounded')) {
    'square' => 0, 'pill' => 32, _ => 12,
  };
  double get avatarRadius => switch (string('avatar_shape', 'rounded')) {
    'square' => 0, 'circle' => 100, _ => 14,
  };
  double get avatarSize => switch (string('avatar_size', 'medium')) {
    'small' => 80, 'large' => 144, _ => 112,
  };

  static Color readable(Color background, Color desired) {
    final a = background.computeLuminance();
    final b = desired.computeLuminance();
    final ratio = a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
    if (ratio >= 4.5) return desired;
    return a > .179 ? Colors.black : Colors.white;
  }

  ThemeData theme(ThemeData base) {
    final brightness = switch (string('theme_mode', 'dark')) {
      'light' => Brightness.light,
      'system' => base.brightness,
      _ => Brightness.dark,
    };
    final primary = color('primary', const Color(0xFF8B83FF));
    final seed = ColorScheme.fromSeed(seedColor: primary, brightness: brightness);
    final background = color('background', brightness == Brightness.dark
        ? const Color(0xFF101014) : seed.surface);
    final surface = color('surface', background);
    final secondary = color('secondary', seed.secondary);
    final accent = color('accent', seed.tertiary);
    final text = color('text', seed.onSurface);
    final scheme = seed.copyWith(
      primary: primary, onPrimary: readable(primary, seed.onPrimary),
      secondary: secondary, onSecondary: readable(secondary, seed.onSecondary),
      tertiary: accent, onTertiary: readable(accent, seed.onTertiary),
      surface: surface, onSurface: readable(surface, text),
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    final padding = switch (string('button_size', 'normal')) {
      'compact' => const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      'large' => const EdgeInsets.symmetric(horizontal: 28, vertical: 18),
      _ => const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    };
    return ThemeData(
      colorScheme: scheme, scaffoldBackgroundColor: background,
      useMaterial3: true,
      appBarTheme: AppBarTheme(backgroundColor: background, foregroundColor: readable(background, text)),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: shape, padding: padding)),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: shape, padding: padding)),
      chipTheme: ChipThemeData(shape: shape),
    );
  }
}
