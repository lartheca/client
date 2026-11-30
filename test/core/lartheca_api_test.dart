import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/health.dart';
import 'package:lartheca/core/api/lartheca_api.dart';

import '../fakes.dart';

void main() {
  final base = Uri.parse('http://nas.local:7700');

  LarthecaApi api(FakeAdapter a) => LarthecaApi(base, dio: fakeDio(a));

  test('calls /api/v1/health on the server', () async {
    final adapter = FakeAdapter.respond(200, healthJson());
    await api(adapter).health();
    expect(adapter.requestedPaths, ['http://nas.local:7700/api/v1/health']);
  });

  test('healthy server', () async {
    final result = await api(FakeAdapter.respond(200, healthJson())).check();
    expect(result, isA<ServerReachable>());
    final health = (result as ServerReachable).health;
    expect(health.isOk, isTrue);
    expect(health.version, '0.1.0');
  });

  test('503 degraded is still a Lartheca server', () async {
    final result = await api(
      FakeAdapter.respond(503, healthJson(status: 'degraded', engine: 'down')),
    ).check();
    expect(result, isA<ServerReachable>());
    expect((result as ServerReachable).health.engineUp, isFalse);
  });

  test('another web server is rejected', () async {
    final result = await api(
      FakeAdapter.respond(200, '<html>router login</html>', contentType: 'text/html'),
    ).check();
    expect(result, isA<ServerUnreachable>());
    expect((result as ServerUnreachable).reason, contains('not a Lartheca server'));
  });

  test('404 means no server at this address', () async {
    final result = await api(FakeAdapter.respond(404, '')).check();
    expect((result as ServerUnreachable).reason, contains('No Lartheca server'));
  });

  test('connection refused', () async {
    final result = await api(FakeAdapter.unreachable()).check();
    expect((result as ServerUnreachable).reason, contains('Cannot reach'));
  });

  test('Health.fromJson rejects wrong types', () {
    expect(
      () => Health.fromJson({'status': 1, 'version': 'x', 'engine': 'up'}),
      throwsFormatException,
    );
  });
}
