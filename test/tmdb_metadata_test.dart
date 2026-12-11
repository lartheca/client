import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/tmdb_metadata.dart';

class _MetadataTransport extends NativeTransport {
  int writes = 0;
  Object? saved;
  int writeStatus = 204;
  @override
  Future<Map<String,Object?>> request(String method,String path,{String body='',String session='',String unlock=''}) async {
    expect(session,'session-test');
    expect(unlock,'unlock-test');
    if (method=='GET' && path.startsWith('/api/v1/discovery?')) {
      expect(Uri.parse(path).queryParameters['kind'],'movie');
      return {'status':200,'body':{'items':[
        {'tmdb_id':335983,'kind':'movie','title':'Venom','date':'2018-10-03','overview':'Synopsis'},
        {'tmdb_id':1,'kind':'series','title':'Wrong type'},
      ]}};
    }
    expect(method,'PUT');
    expect(path,'/api/v1/admin/media/local-item/metadata/tmdb');
    writes++;
    saved=jsonDecode(body);
    return {'status':writeStatus};
  }
}

Widget _app(_MetadataTransport transport) => MaterialApp(home:Scaffold(
  body:TMDBAssociationDialog(item:const {'id':'local-item','kind':'movie','title':'Local title'},
    transport:transport,session:'session-test',unlock:'unlock-test',language:'fr')));

void main() {
  test('associated title is preferred without modifying local data', () {
    final item=<String,Object?>{'title':'Local title','tmdb':{'id':335983,'title':'Venom'}};
    expect(catalogueTitle(item),'Venom');
    expect(item['title'],'Local title');
    expect(catalogueTitle({'title':'Local title','tmdb':{'id':0,'title':'Invalid'}}),'Local title');
  });
  testWidgets('explicit search and selection do not write until association is confirmed', (tester) async {
    final transport=_MetadataTransport()..writeStatus=403;
    await tester.pumpWidget(_app(transport));
    await tester.tap(find.text('Rechercher dans TMDB'));
    await tester.pumpAndSettle();
    expect(transport.writes,0);
    expect(find.text('Wrong type'),findsNothing);
    await tester.tap(find.text('Venom'));
    await tester.pumpAndSettle();
    expect(transport.writes,0);
    await tester.tap(find.text('Associer'));
    await tester.pumpAndSettle();
    expect(transport.writes,1);
    expect(transport.saved,{'tmdb_id':335983,'language':'fr'});
    expect(find.text('Un profil administrateur autorisé est nécessaire.'),findsOneWidget);
  });
}
