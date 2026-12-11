import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/discovery_panel.dart';

class _TrackingTransport extends NativeTransport {
  int checks = 0;
  int status = 200;
  String stage = 'downloading';
  double progress = 0.75;
  int eta = 120;

  @override
  Future<Map<String, Object?>> request(String method, String path, {
    String body = '', String session = '', String unlock = '',
  }) async {
    expect(method, 'GET');
    expect(session, 'session-test');
    expect(unlock, 'unlock-test');
    final uri = Uri.parse(path);
    if (uri.path == '/api/v1/discovery/movie/42') {
      return {'status': 200, 'body': {'title': 'Film test', 'can_request': true}};
    }
    if (uri.path == '/api/v1/acquisition/movie/42') {
      checks++;
      return {'status': status, 'body': {
        'status': stage == 'file_present' ? 'file_present' : 'already_managed',
        'stage': stage, 'service': 'radarr',
        if (stage == 'downloading') ...{
          'progress': progress, 'size_bytes': 4000000,
          'remaining_bytes': 4000000 * (1 - progress), 'eta_seconds': eta,
        },
      }};
    }
    return {'status': 404};
  }
}

void main() {
  testWidgets('title tracking polls, shows progress, retains stale warning and exposes indexing', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transport = _TrackingTransport();
    await tester.pumpWidget(MaterialApp(home: DiscoveryPanel(
      transport: transport, session: 'session-test', unlock: 'unlock-test',
      language: 'fr', kind: 'movie',
      detailItem: const {'kind': 'movie', 'tmdb_id': 42, 'title': 'Film test'},
    )));
    await tester.pumpAndSettle();
    expect(transport.checks, 1);
    expect(find.text('Téléchargement en cours'), findsOneWidget);
    expect(find.text('75 %'), findsOneWidget);
    expect(find.textContaining('2 min restantes'), findsOneWidget);

    transport.progress = 0.8;
    transport.eta = 505110 * 60;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(transport.checks, 2);
    expect(find.text('80 %'), findsOneWidget);
    expect(find.textContaining('Temps restant indéterminé'), findsOneWidget);
    expect(find.textContaining('505110'), findsNothing);

    transport.status = 503;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.textContaining('valeurs affichées peuvent être anciennes'), findsOneWidget);
    transport.status = 200;
    transport.stage = 'file_present';
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.text('Indexer la bibliothèque'), findsOneWidget);
    expect(find.text('80 %'), findsNothing);
    final checks = transport.checks;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
    expect(transport.checks, checks);
  });
}
