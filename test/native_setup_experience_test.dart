import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/server_setup/native_setup_screen.dart';

class _SetupTransport extends NativeTransport {
  _SetupTransport({this.savedSession = false});

  final bool savedSession;
  final List<String> connections = [];
  final List<String> unlockIds = [];
  bool cleared = false;

  @override
  Future<Map<String, String>?> restore() async => savedSession
    ? {'session': 'test-session', 'email': 'alex@example.invalid'}
    : null;

  @override
  Future<bool> connect(String ticket) async {
    connections.add(ticket);
    return true;
  }

  @override
  Future<void> remember(String session, String email) async {
    expect(session, 'test-session');
    expect(email, 'alex@example.invalid');
  }

  @override
  Future<void> clearSession() async {
    cleared = true;
  }

  @override
  Future<Map<String, Object?>> request(
    String method,
    String path, {
    String body = '',
    String session = '',
    String unlock = '',
  }) async {
    if (method == 'POST' && path == '/api/v1/session') {
      expect(jsonDecode(body), {
        'email': 'alex@example.invalid',
        'password': 'test-password',
      });
      return {
        'status': 201,
        'body': {'session_token': 'test-session'},
      };
    }
    expect(session, 'test-session');
    if (path == '/api/v1/profiles') {
      return {
        'status': 200,
        'body': <Map<String, Object?>>[
          {'id': 'alex', 'name': 'Alex', 'pin_required': true, 'avatar': 'default'},
          {'id': 'sam', 'name': 'Sam', 'pin_required': false, 'avatar': 'cat'},
        ],
      };
    }
    if (path == '/api/v1/appearance') {
      return {
        'status': 200,
        'body': <String, Object?>{
          'schema_version': 1,
          'revision': 1,
          'name': 'Lartheca',
          'default_language': 'en',
          'theme_mode': 'light',
          'avatar_size': 'large',
        },
      };
    }
    if (method == 'POST' && path.endsWith('/unlock')) {
      unlockIds.add(path);
      expect(jsonDecode(body), {'pin': '1234'});
      return {'status': 403};
    }
    if (method == 'DELETE' && path == '/api/v1/session') {
      return {'status': 204};
    }
    return {'status': 404};
  }
}

Widget _app(_SetupTransport transport) => MaterialApp(
  home: NativeSetupScreen(transport: transport),
);

void main() {
  testWidgets('pairing and sign-in preserve native API flow', (tester) async {
    final transport = _SetupTransport();
    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    expect(find.text('Connect to your server'), findsOneWidget);
    final ticket = find.byType(TextField);
    expect(tester.widget<TextField>(ticket).obscureText, isTrue);
    await tester.enterText(ticket, 'test-ticket');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(transport.connections, ['test-ticket']);
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));
    expect(tester.widget<TextField>(fields.at(1)).obscureText, isTrue);
    await tester.enterText(fields.at(0), 'alex@example.invalid');
    await tester.enterText(fields.at(1), 'test-password');
    final signIn = find.text('Sign in').last;
    await tester.ensureVisible(signIn);
    await tester.tap(signIn);
    await tester.pumpAndSettle();
    expect(find.text('Who is watching?'), findsOneWidget);
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('Sam'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('restored profile needs server unlock and PIN is cleared on failure',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transport = _SetupTransport(savedSession: true);
    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    expect(find.text('Who is watching?'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.ensureVisible(find.text('Alex'));
    await tester.tap(find.text('Alex'));
    await tester.pumpAndSettle();
    final pin = find.byType(TextField);
    await tester.ensureVisible(pin);
    expect(tester.widget<TextField>(pin).obscureText, isTrue);
    await tester.enterText(pin, '1234');
    final button = find.text('Continue');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(transport.unlockIds, ['/api/v1/profiles/alex/unlock']);
    expect(tester.widget<TextField>(pin).controller!.text, isEmpty);
    expect(find.text('Profile unlock failed. Check your PIN.'), findsOneWidget);
    expect(find.text('Who is watching?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
