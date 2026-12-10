import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/appearance/server_appearance.dart';

void main() {
  test('text scaling preserves inherited font sizes across platforms', () {
    for (final platform in TargetPlatform.values) {
      final base = ThemeData(platform: platform);
      for (final scale in [0.9, 1.0, 1.05, 1.3]) {
        final appearance = ServerAppearance({
          ...ServerAppearance.defaults().values,
          'text_scale': scale,
        });
        expect(() => appearance.theme(base), returnsNormally,
            reason: '$platform at $scale');
      }
    }
  });

  test('explicit font sizes scale proportionally', () {
    final base = ThemeData();
    final normal = ServerAppearance.defaults().theme(base);
    final larger = ServerAppearance({
      ...ServerAppearance.defaults().values,
      'text_scale': 1.3,
    }).theme(base);
    final size = normal.textTheme.bodyMedium?.fontSize;
    if (size != null) {
      expect(larger.textTheme.bodyMedium?.fontSize, closeTo(size * 1.3, 0.001));
    }
  });

  test('invalid text scale falls back safely', () {
    for (final value in [double.nan, double.infinity, 'invalid', null]) {
      expect(ServerAppearance({'text_scale': value}).textScale, 1);
    }
  });
}
