import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/download_settings.dart';

class _LanguageTransport extends NativeTransport {
  final saved = <String, Map<String, Object?>>{};

  @override
  Future<Map<String, Object?>> request(String method, String path, {
    String body = '', String session = '', String unlock = '',
  }) async {
    final service = path.contains('/radarr/') ? 'radarr' : 'sonarr';
    if (path.endsWith('/sizes')) return {'status': 200, 'body': <Object?>[]};
    if (method == 'PUT') {
      saved[service] = Map<String, Object?>.from(jsonDecode(body) as Map<Object?, Object?>);
      return {'status': 204};
    }
    return {'status': 200, 'body': {
      'enabled': true, 'max_resolution': 0,
      'language_policy': {
        'audio': 'auto', 'prefer_multi': true, 'required': service == 'sonarr',
        'priority': 'resolution', 'subtitles': ['en'],
      },
    }};
  }
}

void main() {
  testWidgets('audio policy and subtitles are independently saved for each service', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transport = _LanguageTransport();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: DownloadSettings(transport: transport, session: 'session', unlock: 'unlock', language: 'fr'),
    ))));
    await tester.pumpAndSettle();
    final movies = find.ancestor(of: find.text('Films · Radarr'), matching: find.byType(Card));
    final required = find.descendant(of: movies, matching: find.widgetWithText(SwitchListTile, 'Langue préférée obligatoire'));
    expect(tester.widget<SwitchListTile>(required).value, isFalse);
    await tester.ensureVisible(required);
    await tester.tap(required);
    final french = find.descendant(of: movies, matching: find.widgetWithText(FilterChip, 'Français'));
    await tester.ensureVisible(french);
    await tester.tap(french);
    await tester.pumpAndSettle();
    final save = find.descendant(of: movies, matching: find.text('Enregistrer les règles'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(transport.saved.keys, ['radarr']);
    expect(transport.saved['radarr']?['language_policy'], {
      'audio': 'auto', 'prefer_multi': true, 'required': true,
      'priority': 'resolution', 'subtitles': ['en', 'fr'],
    });
  });
}
