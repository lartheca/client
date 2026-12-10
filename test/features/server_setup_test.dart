import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/app.dart';
import 'package:lartheca/core/api/lartheca_api.dart';
import 'package:lartheca/core/providers.dart';

import '../fakes.dart';

Widget appWith(FakeAdapter adapter) => ProviderScope(
      overrides: [
        apiFactoryProvider.overrideWithValue(
          (url) => LarthecaApi(url, dio: fakeDio(adapter)),
        ),
      ],
      child: const LarthecaApp(native: false),
    );

Future<void> connect(WidgetTester tester, String address) async {
  await tester.enterText(find.byKey(const Key('server-url')), address);
  await tester.tap(find.byKey(const Key('connect')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('connects and opens home', (tester) async {
    await tester.pumpWidget(appWith(FakeAdapter.respond(200, healthJson())));
    await connect(tester, '192.168.1.10:7700');

    expect(find.byKey(const Key('home-status')), findsOneWidget);
    expect(find.text('Connected to 192.168.1.10:7700'), findsOneWidget);
  });

  testWidgets('invalid address shows an error and stays', (tester) async {
    await tester.pumpWidget(appWith(FakeAdapter.respond(200, healthJson())));
    await connect(tester, 'ftp://nas');

    expect(find.text('Use an http:// or https:// address.'), findsOneWidget);
    expect(find.byKey(const Key('home-status')), findsNothing);
  });

  testWidgets('unreachable server shows the reason', (tester) async {
    await tester.pumpWidget(appWith(FakeAdapter.unreachable()));
    await connect(tester, 'nas.local:7700');

    expect(find.textContaining('Cannot reach the server'), findsOneWidget);
    expect(find.byKey(const Key('home-status')), findsNothing);
  });

  testWidgets('engine down is reported, not accepted', (tester) async {
    await tester.pumpWidget(
      appWith(FakeAdapter.respond(503, healthJson(status: 'degraded', engine: 'down'))),
    );
    await connect(tester, 'nas.local:7700');

    expect(find.textContaining('media engine is not running'), findsOneWidget);
    expect(find.byKey(const Key('home-status')), findsNothing);
  });
}
