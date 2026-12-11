import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/core/appearance/server_appearance.dart';
import 'package:lartheca/core/design/media_design.dart';
import 'package:lartheca/features/home/native_home_screen.dart';

class _TestTransport extends NativeTransport {
  _TestTransport({this.admin = false, this.libraryTypes = const ['movies', 'series'], this.personalLanguage = ''});

  final bool admin;
  final List<String> libraryTypes;
  final String personalLanguage;
  final List<Uri> discoveryRequests = [];
  int? managedAge;
  int unlockStatus = 204;
  int unlockChecks = 0;
  int unlockRenewals = 0;
  static const managedAccount = '11111111-1111-4111-8111-111111111111';
  static const managedProfile = '22222222-2222-4222-8222-222222222222';

  @override
  Future<void> applyBranding(String name, Uint8List? logo) async {}

  @override
  Future<Map<String, Object?>> request(
    String method,
    String path, {
    String body = '',
    String session = '',
    String unlock = '',
  }) async {
    final uri = Uri.parse(path);
    if (uri.path == '/api/v1/profile/unlock') {
      if (method == 'POST') {
        unlockRenewals++;
        return {'status': unlockStatus == 204 ? 200 : unlockStatus};
      }
      unlockChecks++;
      return {'status': unlockStatus};
    }
    if (uri.path == '/api/v1/devices') {
      return admin
          ? {'status': 200, 'body': <Object?>[]}
          : {'status': 403};
    }
    if (uri.path == '/api/v1/appearance') {
      return {
        'status': 200,
        'body': <String, Object?>{
          'schema_version': 1,
          'revision': 1,
          'name': 'Lartheca',
          'default_language': 'fr',
          'show_hero': false,
          'theme_mode': 'light',
          'primary': '#2468AC',
          'visual_style': 'minimal',
          'motion': 'none',
        },
      };
    }
    if (uri.path == '/api/v1/libraries') {
      return {'status': 200, 'body': [
        for (final type in libraryTypes)
          {'id': type, 'name': type, 'universe': 'video', 'media_type': type, 'is_restricted': false},
      ]};
    }
    if (uri.path == '/api/v1/profile/language') {
      return {'status': 200, 'body': {'language': personalLanguage}};
    }
    if (uri.path == '/api/v1/profiles') {
      return {'status': 200, 'body': <Map<String, Object?>>[
        {'id': 'active-profile', 'name': 'Alex', 'avatar': 'cat', 'is_main': true},
      ]};
    }
    if (uri.path == '/api/v1/accounts' && admin) {
      return {'status': 200, 'body': <String, Object?>{
        'accounts': <Map<String, Object?>>[
          {'id': managedAccount, 'display_name': 'Compte test',
            'email': 'test@example.invalid', 'is_admin': false,
            'status': 'active', 'profile_count': 1, 'can_approve_devices': false},
        ],
        'next_cursor': null,
      }};
    }
    if (uri.path == '/api/v1/accounts/$managedAccount/profiles' && admin) {
      expect(session, 'test-session');
      expect(unlock, 'test-unlock');
      return {'status': 200, 'body': <Map<String, Object?>>[
        {'id': managedProfile, 'name': 'Profil test', 'avatar': 'fox',
          'is_main': false, 'pin_required': true, 'max_age': managedAge},
      ]};
    }
    if (uri.path == '/api/v1/accounts/$managedAccount/profiles/$managedProfile/restriction' && admin) {
      expect(method, 'PATCH');
      expect(session, 'test-session');
      expect(unlock, 'test-unlock');
      expect(body, '{"max_age":12}');
      managedAge = 12;
      return {'status': 204};
    }
    if (uri.path == '/api/v1/discovery') {
      expect(method, 'GET');
      expect(session, 'test-session');
      expect(unlock, 'test-unlock');
      discoveryRequests.add(uri);
      final kind = uri.queryParameters['kind'];
      expect(kind, anyOf('movie', 'series'));
      return {
        'status': 200,
        'body': <String, Object?>{
          'items': <Map<String, Object?>>[
            {
              'kind': kind,
              'tmdb_id': kind == 'movie' ? 1 : 2,
              'title': kind == 'movie' ? 'Film de test' : 'Série de test',
              'overview': 'Un synopsis de test.',
            },
          ],
          'total_pages': 1,
        },
      };
    }
    if (uri.path.startsWith('/api/v1/discovery/movie/')) {
      return {
        'status': 200,
        'body': <String, Object?>{
          'overview': 'Le synopsis complet du film.',
          'runtime': 110,
          'genres': <String>['Action'],
        },
      };
    }
    return {'status': 404};
  }
}

Widget _home(_TestTransport transport, {VoidCallback? onLock}) => MaterialApp(
  home: NativeHomeScreen(
    transport: transport,
    session: 'test-session',
    unlock: 'test-unlock',
    profileName: 'Alex',
    profileId: 'active-profile',
    profileAvatar: 'dog',
    email: 'alex@example.invalid',
    onLock: onLock ?? () {},
    onSignOut: () async {},
  ),
);

void main() {
  test('shared design retains configured colors and shapes', () {
    final appearance = ServerAppearance({
      'theme_mode': 'light',
      'primary': '#2468AC',
      'visual_style': 'brutalist',
      'button_shape': 'pill',
    });
    final base = appearance.theme(ThemeData.light());
    final theme = MediaDesign.components(base,
      controlRadius: appearance.radius);

    expect(theme.colorScheme, base.colorScheme);
    expect(theme.textTheme, base.textTheme);
    expect(theme.filledButtonTheme, base.filledButtonTheme);
    expect(MediaDesign.panelCorners(theme), BorderRadius.circular(12));
    final border = theme.inputDecorationTheme.border! as OutlineInputBorder;
    expect(border.borderRadius, BorderRadius.circular(32));
  });

  test('legacy visual styles no longer change the rendered appearance', () {
    final base = ThemeData.light();
    final standard = ServerAppearance({'theme_mode': 'light'});
    for (final legacy in ['cinema', 'glassmorphism', 'brutalist', 'neumorphism', 'cyberpunk']) {
      final appearance = ServerAppearance({'theme_mode': 'light', 'visual_style': legacy});
      final theme = appearance.theme(base);
      expect(appearance.panelRadius, standard.panelRadius);
      expect(appearance.panelDecoration(theme.colorScheme),
        standard.panelDecoration(theme.colorScheme));
      expect(theme.cardTheme.shape, standard.theme(base).cardTheme.shape);
    }
  });

  testWidgets('disabled and hidden actions cannot invoke a handler',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Wrap(children: [
          MediaAction(label: 'Ready', icon: Icons.play_arrow,
            state: MediaActionState.available, primary: true,
            onPressed: () => calls++),
          MediaAction(label: 'Unavailable', icon: Icons.download,
            state: MediaActionState.notImplemented,
            reason: 'Not available yet', onPressed: () => calls++),
          MediaAction(label: 'Private action', icon: Icons.lock,
            state: MediaActionState.hidden,
            reason: 'Private reason', onPressed: () => calls++),
        ])),
      ));

      expect(find.text('Private action'), findsNothing);
      expect(find.byTooltip('Private reason'), findsNothing);
      expect(find.byTooltip('Not available yet'), findsNothing);
      final disabled = tester.widget<OutlinedButton>(
        find.ancestor(of: find.text('Unavailable'),
          matching: find.byWidgetPredicate((widget) => widget is OutlinedButton)),
      );
      expect(disabled.onPressed, isNull);
      await tester.tap(find.text('Unavailable'));
      expect(calls, 0);
      await tester.tap(find.text('Ready'));
      expect(calls, 1);
    },
  );

  testWidgets('settings shell selects sections on desktop and narrow windows',
    (tester) async {
      var selected = 0;
      Future<void> render(double width) async {
        await tester.binding.setSurfaceSize(Size(width, 720));
        await tester.pumpWidget(MaterialApp(home: Scaffold(
          body: StatefulBuilder(builder: (context, setState) =>
            MediaSettingsLayout(
              title: 'Compte',
              sections: const [
                ('Profil', Icons.person),
                ('Sécurité', Icons.lock),
              ],
              selected: selected,
              onSelected: (index) => setState(() => selected = index),
              content: Text('Section $selected'),
            )),
        )));
        await tester.pumpAndSettle();
      }
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await render(1100);
      await tester.tap(find.text('Sécurité'));
      await tester.pumpAndSettle();
      expect(find.text('Section 1'), findsOneWidget);
      await render(360);
      expect(find.byType(DropdownButton<int>), findsOneWidget);
      expect(find.text('Section 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('home honors hidden hero and groups search by available media',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final transport = _TestTransport();
      await tester.pumpWidget(_home(transport));
      await tester.pumpAndSettle();

      expect(find.text('À LA UNE'), findsNothing);
      expect(find.text('Films populaires'), findsOneWidget);
      expect(find.text('Séries populaires'), findsOneWidget);
      expect(find.text('Administration serveur'), findsNothing);
      expect(transport.discoveryRequests.map((uri) => uri.queryParameters['kind']),
        containsAll(['movie', 'series']));

      await tester.enterText(find.byType(TextField), 'Batman');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('Résultats de recherche'), findsOneWidget);
      final searched = transport.discoveryRequests
        .where((uri) => uri.queryParameters['q'] == 'Batman')
        .map((uri) => uri.queryParameters['kind']);
      expect(searched, containsAll(['movie', 'series']));
      expect(find.text('Film de test'), findsOneWidget);
      expect(find.text('Série de test'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byType(PopupMenuButton<int>));
      await tester.pumpAndSettle();
      expect(find.text('Administration serveur'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('profile unlock renews on input and locks only on confirmed denial', (tester) async {
    final transport = _TestTransport();
    var locks = 0;
    await tester.pumpWidget(_home(transport, onLock: () => locks++));
    await tester.pumpAndSettle();
    expect(transport.unlockChecks, 1);
    expect(transport.unlockRenewals, 0);
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(transport.unlockRenewals, 1);
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(transport.unlockRenewals, 1);
    transport.unlockStatus = 503;
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(locks, 0);
    transport.unlockStatus = 403;
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(locks, 1);
    expect(transport.unlockRenewals, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('series are omitted without a visible series library and search uses personal language',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final transport = _TestTransport(libraryTypes: const ['movies'], personalLanguage: 'de');
      await tester.pumpWidget(_home(transport));
      await tester.pumpAndSettle();
      expect(find.text('Popular movies'), findsOneWidget);
      expect(find.text('Popular series'), findsNothing);
      expect(find.text('Series'), findsNothing);
      expect(transport.discoveryRequests, isNotEmpty);
      expect(transport.discoveryRequests.every((uri) => uri.queryParameters['kind'] == 'movie'), isTrue);
      expect(transport.discoveryRequests.last.queryParameters['language'], 'de');
      await tester.enterText(find.byType(TextField), 'Batman');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(transport.discoveryRequests.every((uri) => uri.queryParameters['kind'] == 'movie'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('current avatar is refreshed and notification screen reports unavailable service',
    (tester) async {
      final transport = _TestTransport();
      await tester.pumpWidget(_home(transport));
      await tester.pumpAndSettle();
      expect(find.text('🐱'), findsOneWidget);
      expect(find.text('🐶'), findsNothing);
      expect(find.textContaining('Ce produit utilise'), findsNothing);
      await tester.tap(find.byTooltip('Notifications'));
      await tester.pumpAndSettle();
      expect(find.text('Service de notifications indisponible'), findsOneWidget);
      await tester.tap(find.text('Réglages des notifications'));
      await tester.pumpAndSettle();
      expect(find.text('Nouveaux épisodes'), findsOneWidget);
      for (final toggle in tester.widgetList<Switch>(find.byType(Switch))) {
        expect(toggle.onChanged, isNull);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('admin can inspect account profiles and persist a restriction through API',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final transport = _TestTransport(admin: true);
      await tester.pumpWidget(_home(transport));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Administration serveur'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Utilisateurs').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compte test'));
      await tester.pumpAndSettle();
      expect(find.text('Profil test'), findsOneWidget);
      final edit = find.byTooltip('Modifier la restriction d’âge');
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      final age = find.text('Classification maximale : 12 ans');
      await tester.ensureVisible(age);
      await tester.tap(age);
      await tester.pumpAndSettle();
      expect(transport.managedAge, 12);
      expect(find.textContaining('Âge maximal : 12 ans'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('authorized administration has a separate entry in profile menu',
    (tester) async {
      final transport = _TestTransport(admin: true);
      await tester.pumpWidget(_home(transport));
      await tester.pumpAndSettle();

      expect(find.text('Administration serveur'), findsNothing);
      await tester.tap(find.byType(PopupMenuButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Administration serveur'));
      await tester.pumpAndSettle();
      expect(find.text('Tableau de bord'), findsOneWidget);
      await tester.tap(find.byTooltip('Retour aux médias'));
      await tester.pumpAndSettle();
      expect(find.text('Films populaires'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
