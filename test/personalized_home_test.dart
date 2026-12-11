import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/personalized_home.dart';
import 'package:lartheca/features/home/home_preferences.dart';
import 'package:lartheca/core/design/media_design.dart';

const _video = <String,Object?>{
  'id':'movie-1','kind':'movie','title':'Film local',
  'available':true,'can_play':true,'position':120000,'completed':false,
};

class _HomeTransport extends NativeTransport {
  int calls = 0;
  bool supported = true;
  @override
  Future<Map<String,Object?>> request(String method,String path,{String body='',String session='',String unlock=''}) async {
    expect(method,'GET');
    expect(path, anyOf('/api/v1/home?limit=12', '/api/v1/home?limit=20'));
    expect(session,'session-test');
    expect(unlock,'unlock-test');
    calls++;
    return supported ? {'status':200,'body':{'resume':[_video],'recent':[_video],'watchlist':[_video],'favorites':[_video]}} : {'status':404};
  }
}
void main() {
  test('home preferences reject duplicate and unknown keys', () {
    const defaults = HomePreferences();
    expect(HomePreferences.parse(defaults.toJson())?.sections, defaults.sections);
    expect(HomePreferences.parse({...defaults.toJson(), 'sections': ['resume','resume','favorites','recent']}), isNull);
    expect(HomePreferences.parse({...defaults.toJson(), 'hidden': ['unknown']}), isNull);
    expect(MediaDesign.adaptivePosterWidth(1200), greaterThan(MediaDesign.adaptivePosterWidth(500)));
  });

  testWidgets('hidden shelves stay hidden and direct lists remain accessible', (tester) async {
    final transport = _HomeTransport();
    Widget panel({String? section}) => MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: PersonalizedHomePanel(key: ValueKey(section), transport: transport,
        session: 'session-test', unlock: 'unlock-test', language: 'fr', onLibraries: () {},
        onlySection: section, preferences: const HomePreferences(hidden: ['favorites','resume','recent'])),
    )));
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    expect(find.text('Ma liste'), findsOneWidget);
    expect(find.text('Favoris'), findsNothing);
    expect(find.text('Reprendre la lecture'), findsNothing);
    await tester.pumpWidget(panel(section: 'favorites'));
    await tester.pumpAndSettle();
    expect(find.text('Favoris'), findsOneWidget);
    expect(find.text('Film local'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('resume excludes completed, unavailable and duplicate rows', () {
    final rows = homeVideos([_video,_video,
      {..._video,'id':'finished','completed':true},
      {..._video,'id':'missing','available':false},
      {..._video,'id':'other','can_play':false},
      {..._video,'id':'not-started','position':0},
    ],resume:true);
    expect(rows.length,1);
    expect(rows.single['id'],'movie-1');
  });
  test('episode labels include the series and episode number', () {
    expect(homeVideoTitle({'kind':'episode','series_title':'Series','parent_index':1,'index_number':2,'title':'Pilot'}),
      'Series · S01E02 · Pilot');
  });
  testWidgets('home loads actual positions and clears old rows on unavailable API', (tester) async {
    final transport = _HomeTransport();
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(
      child:PersonalizedHomePanel(transport:transport,session:'session-test',unlock:'unlock-test',
        language:'fr',onLibraries:(){})))));
    await tester.pumpAndSettle();
    expect(find.text('Reprendre la lecture'),findsOneWidget);
    expect(find.text('Reprendre à 00:02:00'),findsOneWidget);
    expect(find.text('Derniers ajouts'),findsOneWidget);
    transport.supported=false;
    await tester.tap(find.byTooltip('Actualiser la bibliothèque'));
    await tester.pumpAndSettle();
    expect(find.text('Film local'),findsNothing);
    expect(find.text('L’accueil personnalisé nécessite une mise à jour du serveur.'),findsOneWidget);
    expect(transport.calls,2);
  });
}
