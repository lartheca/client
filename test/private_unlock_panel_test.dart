import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/private_unlock_panel.dart';

class _PrivateTransport extends NativeTransport {
  final calls = <String>[];
  bool deny = false;

  @override
  Future<Map<String, Object?>> request(String method, String path, {
    String body = '', String session = '', String unlock = '',
  }) async {
    calls.add(path);
    expect(session, 'session');
    expect(unlock, 'profile');
    if (path.endsWith('/open')) {
      expect(jsonDecode(body), {'pin': '1234'});
      if (deny) return {'status': 403};
      return {'status': 200, 'body': {
        'token': 'private-token',
        'expires_at': DateTime.now().add(const Duration(minutes: 10)).toIso8601String(),
      }};
    }
    expect(jsonDecode(body), {'token': 'private-token'});
    return {'status': 204};
  }
}

void main() {
  testWidgets('private reauthentication and manual locking', (tester) async {
    final transport = _PrivateTransport();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PrivateUnlockPanel(
      transport: transport, session: 'session', unlock: 'profile', language: 'fr',
    ))));
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('Déverrouiller'));
    await tester.pumpAndSettle();
    expect(find.text('Verrouiller l’espace privé'), findsOneWidget);
    await tester.tap(find.text('Verrouiller l’espace privé'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    expect(transport.calls.last, '/api/v1/profile/private-unlock/lock');
  });

  testWidgets('denied PIN does not unlock the private space', (tester) async {
    final transport = _PrivateTransport()..deny = true;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PrivateUnlockPanel(
      transport: transport, session: 'session', unlock: 'profile', language: 'fr',
    ))));
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('Déverrouiller'));
    await tester.pumpAndSettle();
    expect(find.text('Accès privé refusé ou indisponible.'), findsOneWidget);
    expect(find.text('Verrouiller l’espace privé'), findsNothing);
  });
}
