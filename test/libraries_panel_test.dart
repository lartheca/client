import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/libraries_panel.dart';

class _LibraryTransport extends NativeTransport {
  final List<String> calls = [];
  Map<String, Object?>? library;

  @override
  Future<Map<String, Object?>> request(
    String method,
    String path, {
    String body = '',
    String session = '',
    String unlock = '',
  }) async {
    expect(session, 'session-test');
    expect(unlock, 'unlock-test');
    final uri = Uri.parse(path);
    calls.add('$method ${uri.path}');
    switch ((method, uri.path)) {
      case ('GET', '/api/v1/admin/libraries'):
        return {'status': 200, 'body': [if (library != null) library]};
      case ('POST', '/api/v1/admin/libraries'):
        final draft = Map<String, Object?>.from(jsonDecode(body) as Map);
        expect(draft['paths'], ['/media/movies']);
        expect(draft['media_type'], 'movies');
        library = {...draft, 'id': 'library-1', 'is_restricted': false};
        return {'status': 201, 'body': library};
      case ('GET', '/api/v1/libraries'):
        return {'status': 200, 'body': [
          {'id': 'library-1', 'name': 'Films', 'media_type': 'movies'},
        ]};
      case ('GET', '/api/v1/libraries/library-1/items'):
        return {'status': 200, 'body': {'items': [
          {'id': 'item-1', 'title': 'Film de test', 'kind': 'movie', 'available': true},
        ]}};
      case ('POST', '/api/v1/admin/libraries/library-1/scan'):
        return {'status': 200, 'body': {
          'added': 1, 'updated': 0, 'unchanged': 0, 'missing': 0, 'skipped': 0, 'errors': 0,
        }};
      case ('PUT', '/api/v1/admin/libraries/library-1'):
        library = {...library!, ...Map<String, Object?>.from(jsonDecode(body) as Map)};
        return {'status': 204};
      case ('PUT', '/api/v1/admin/libraries/library-1/enabled'):
        library = {...library!, ...Map<String, Object?>.from(jsonDecode(body) as Map)};
        return {'status': 204};
      case ('DELETE', '/api/v1/admin/libraries/library-1'):
        return {'status': 409};
      default:
        return {'status': 404};
    }
  }
}

Widget _app(_LibraryTransport transport, {bool admin = false}) => MaterialApp(
  home: Scaffold(body: ListView(padding: const EdgeInsets.all(24), children: [
    LibrariesPanel(transport: transport, session: 'session-test', unlock: 'unlock-test',
      language: 'fr', admin: admin),
  ])),
);

void main() {
  testWidgets('personal library reads only the visible catalogue', (tester) async {
    final transport = _LibraryTransport();
    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    expect(find.text('Créer une bibliothèque'), findsNothing);
    await tester.tap(find.text('Films').first);
    await tester.pumpAndSettle();
    expect(find.text('Film de test'), findsOneWidget);
    expect(find.text('Modifier'), findsNothing);
    expect(find.text('Supprimer la bibliothèque'), findsNothing);
    expect(transport.calls, ['GET /api/v1/libraries', 'GET /api/v1/libraries/library-1/items']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('administrator creates and scans library using real route contract', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transport = _LibraryTransport();
    await tester.pumpWidget(_app(transport, admin: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Créer une bibliothèque'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Ma vidéothèque');
    await tester.enterText(fields.at(1), '/media/movies');
    await tester.ensureVisible(find.text('Enregistrer'));
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(transport.library?['name'], 'Ma vidéothèque');
    await tester.tap(find.text('Ma vidéothèque'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Analyser / ajouter du contenu'));
    await tester.tap(find.text('Analyser / ajouter du contenu'));
    await tester.pumpAndSettle();
    expect(find.text('Ajoutés : 1'), findsOneWidget);
    expect(find.text('Film de test'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
