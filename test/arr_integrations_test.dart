import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/arr_integrations.dart';

class _IntegrationTransport extends NativeTransport {
  bool saved = false;
  bool managed = false;
  int tests = 0;
  Object? submitted;

  @override
  Future<Map<String, Object?>> request(
    String method, String path, {
    String body = '', String session = '', String unlock = '',
  }) async {
    expect(session, 'session-test');
    expect(unlock, 'unlock-test');
    if (path.endsWith('/status')) {
      final configured = saved && path.contains('/qbittorrent/');
      return {'status': 200, 'body': {
        'configured': configured, 'connected': configured,
        'can_request': false, if (configured) 'download_speed': 1048576,
      }};
    }
    if (method == 'GET' && path.endsWith('/configuration')) {
      return {'status': 200, 'body': {
        'configured': saved || managed, 'managed_by_environment': managed,
      }};
    }
    if (method == 'POST' && path.endsWith('/test')) {
      tests++;
      submitted = jsonDecode(body);
      return {'status': 204};
    }
    if (method == 'PUT' && path.endsWith('/configuration')) {
      saved = true;
      submitted = jsonDecode(body);
      return {'status': 204};
    }
    if (method == 'DELETE' && path.endsWith('/configuration')) {
      saved = false;
      return {'status': 204};
    }
    fail('Unexpected integration request: $method $path');
  }
}

Widget _app(_IntegrationTransport transport) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: ArrIntegrations(
    transport: transport, session: 'session-test', unlock: 'unlock-test',
    language: 'fr',
  ))),
);

void main() {
  testWidgets('qBittorrent test does not save; save updates status', (tester) async {
    final transport = _IntegrationTransport();
    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    await tester.tap(find.text('qBittorrent'));
    await tester.pumpAndSettle();
    expect(find.text('Connecter qBittorrent'), findsOneWidget);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'http://127.0.0.1:8080');
    await tester.enterText(fields.at(1), 'admin');
    await tester.enterText(fields.at(2), 'test-password');
    await tester.tap(find.text('Tester la connexion'));
    await tester.pumpAndSettle();
    expect(transport.tests, 1);
    expect(transport.saved, false);
    expect(find.text('Connexion réussie.'), findsOneWidget);
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(transport.saved, true);
    expect(transport.submitted, {
      'url': 'http://127.0.0.1:8080', 'username': 'admin',
      'credential': 'test-password', 'allow_private_http': false,
    });
    expect(find.textContaining('1.00 MiB/s'), findsOneWidget);
    await tester.tap(find.text('qBittorrent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await tester.pumpAndSettle();
    expect(transport.saved, false);
  });

  testWidgets('environment-managed connection cannot be overwritten', (tester) async {
    final transport = _IntegrationTransport()..managed = true;
    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Radarr'));
    await tester.pumpAndSettle();
    expect(find.textContaining('variables d’environnement'), findsOneWidget);
    expect(find.text('Enregistrer'), findsNothing);
    expect(find.byType(TextFormField), findsNothing);
  });
}
