import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/server_health_card.dart';

class _HealthTransport extends NativeTransport {
  int calls = 0;
  @override
  Future<Map<String,Object?>> request(String method,String path,{String body='',String session='',String unlock=''}) async {
    expect(method,'GET');
    expect(path,'/api/v1/health');
    calls++;
    return calls == 1
      ? {'status':503,'body':{'status':'degraded','version':'test-version','engine':'down'}}
      : {'status':200,'body':{'status':'ok','version':'test-version','engine':'up'}};
  }
}
void main() {
  testWidgets('health reports degraded engine and refreshes real status', (tester) async {
    final transport = _HealthTransport();
    await tester.pumpWidget(MaterialApp(home:Scaffold(
      body:SingleChildScrollView(child:ServerHealthCard(transport:transport,language:'fr')))));
    await tester.pumpAndSettle();
    expect(find.text('Dégradé'),findsOneWidget);
    expect(find.text('Indisponible'),findsOneWidget);
    expect(find.text('test-version'),findsOneWidget);
    await tester.tap(find.byTooltip('Actualiser'));
    await tester.pumpAndSettle();
    expect(find.text('Opérationnel'),findsOneWidget);
    expect(find.text('Disponible'),findsOneWidget);
    expect(transport.calls,2);
  });
}
