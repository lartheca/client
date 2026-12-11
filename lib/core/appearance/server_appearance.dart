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

  double number(String key, double fallback, double min, double max) {
    final value = values[key];
    return value is num && value.isFinite
        ? value.toDouble().clamp(min, max).toDouble()
        : fallback;
  }

  double get logoWidth => number('logo_width', 72, 32, 160);
  double get logoHeight => number('logo_height', 36, 20, 56);
  double get backgroundDimming => number('background_dimming', 0.65, 0.55, 0.95);

  MainAxisAlignment get logoAlignment => switch (string('logo_alignment', 'start')) {
    'center' => MainAxisAlignment.center,
    'end' => MainAxisAlignment.end,
    _ => MainAxisAlignment.start,
  };

  BoxFit get backgroundFit => switch (string('background_fit', 'cover')) {
    'contain' => BoxFit.contain,
    'fill' => BoxFit.fill,
    _ => BoxFit.cover,
  };

  Alignment get backgroundAlignment => switch (string('background_alignment', 'center')) {
    'top' => Alignment.topCenter,
    'bottom' => Alignment.bottomCenter,
    'left' => Alignment.centerLeft,
    'right' => Alignment.centerRight,
    _ => Alignment.center,
  };

  DecorationImage backgroundImage(ImageProvider image) => DecorationImage(
    image: image,
    fit: backgroundFit,
    alignment: backgroundAlignment,
    colorFilter: ColorFilter.mode(
      Colors.black.withValues(alpha: backgroundDimming), BlendMode.srcOver,
    ),
  );

  String get name => string('name', 'Lartheca');
  // One visual language: Flat Design 2.0 with restrained translucent
  // surfaces. Legacy visual_style values remain in the wire map for
  // compatibility with existing servers, but never affect rendering.
  double get panelRadius => 12;

  BoxDecoration panelDecoration(ColorScheme colors) => BoxDecoration(
    color: colors.surface.withValues(alpha: .94),
    borderRadius: BorderRadius.circular(panelRadius),
    border: Border.all(color: colors.outlineVariant.withValues(alpha: .55)),
  );

  double get radius => switch (string('button_shape', 'rounded')) {
    'square' => 0, 'pill' => 32, _ => panelRadius.clamp(4, 24).toDouble(),
  };
  double get avatarRadius => switch (string('avatar_shape', 'rounded')) {
    'square' => 0, 'circle' => 100, _ => 14,
  };
  double get avatarSize => switch (string('avatar_size', 'medium')) {
    'small' => 80, 'large' => 144, _ => 112,
  };

  static const universeKeys = ['home', 'movies', 'series', 'music', 'books', 'comics', 'audiobooks'];

  List<String> get universeOrder {
    final raw = values['universe_order'];
    if (raw is! List) return List.of(universeKeys);
    return <String>{
      ...raw.whereType<String>().where(universeKeys.contains),
      ...universeKeys,
    }.toList();
  }

  double get textScale => number('text_scale', 1, 0.9, 1.3);

  Duration motionDuration(bool reduceMotion) => reduceMotion
      ? Duration.zero
      : switch (string('motion', 'subtle')) {
          'none' => Duration.zero,
          'full' => const Duration(milliseconds: 320),
          _ => const Duration(milliseconds: 180),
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
    final primary = color('primary', const Color(0xFF8B5CF6));
    final seed = ColorScheme.fromSeed(seedColor: primary, brightness: brightness);
    final background = color('background', brightness == Brightness.dark
        ? const Color(0xFF09090B) : seed.surface);
    final surface = color('surface', brightness == Brightness.dark
        ? const Color(0xFF141418) : seed.surface);
    final secondary = color('secondary', seed.secondary);
    final accent = color('accent', seed.tertiary);
    final text = color('text', seed.onSurface);
    final scheme = seed.copyWith(
      primary: primary, onPrimary: readable(primary, seed.onPrimary),
      secondary: secondary, onSecondary: readable(secondary, seed.onSecondary),
      tertiary: accent, onTertiary: readable(accent, seed.onTertiary),
      surface: surface, onSurface: readable(surface, text),
      surfaceContainerHigh: brightness == Brightness.dark
          ? Color.alphaBlend(primary.withValues(alpha: 0.04), surface)
          : seed.surfaceContainerHigh,
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    final padding = switch (string('button_size', 'normal')) {
      'compact' => const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      'large' => const EdgeInsets.symmetric(horizontal: 28, vertical: 18),
      _ => const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    };
    final family = switch (string('font_family', 'system')) {
      'sans' => 'sans-serif',
      'serif' => 'serif',
      'mono' => 'monospace',
      'rounded' => 'sans-serif-rounded',
      _ => null,
    };
    final weight = switch (string('font_weight', 'regular')) {
      'medium' => FontWeight.w500,
      'bold' => FontWeight.w700,
      _ => null,
    };
    final result = ThemeData(
      fontFamily: family,
      colorScheme: scheme, scaffoldBackgroundColor: background,
      useMaterial3: true,
      appBarTheme: AppBarTheme(
        backgroundColor: Color.alphaBlend(surface.withValues(alpha: .55), background),
        foregroundColor: readable(Color.alphaBlend(surface.withValues(alpha: .55), background), text),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: shape, padding: padding)),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: shape, padding: padding)),
      chipTheme: ChipThemeData(shape: shape),
      cardTheme: CardThemeData(
        elevation: 0,
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(panelRadius)),
      ),
    );
    final scaled = result.textTheme.apply(
      bodyColor: readable(background, text),
      displayColor: readable(background, text),
    );
    // Some platform typography entries intentionally have no font size.
    // Preserve inheritance instead of applying a factor to a null size.
    TextStyle? resize(TextStyle? style, {bool customWeight = false}) {
      if (style == null) return null;
      final size = style.fontSize;
      return style.copyWith(
        fontSize: size == null ? null : size * textScale,
        fontWeight: customWeight ? weight : null,
      );
    }

    return result.copyWith(textTheme: scaled.copyWith(
      displayLarge: resize(scaled.displayLarge),
      displayMedium: resize(scaled.displayMedium),
      displaySmall: resize(scaled.displaySmall),
      headlineLarge: resize(scaled.headlineLarge),
      headlineMedium: resize(scaled.headlineMedium, customWeight: true),
      headlineSmall: resize(scaled.headlineSmall),
      titleLarge: resize(scaled.titleLarge, customWeight: true),
      titleMedium: resize(scaled.titleMedium),
      titleSmall: resize(scaled.titleSmall),
      bodyLarge: resize(scaled.bodyLarge, customWeight: true),
      bodyMedium: resize(scaled.bodyMedium, customWeight: true),
      bodySmall: resize(scaled.bodySmall),
      labelLarge: resize(scaled.labelLarge),
      labelMedium: resize(scaled.labelMedium),
      labelSmall: resize(scaled.labelSmall),
    ));
  }
}
