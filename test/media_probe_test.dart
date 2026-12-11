import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/media_probe.dart';

class _ProbeTransport extends NativeTransport {
  _ProbeTransport(this.status);
  final int status;
  int calls = 0;

  @override
  Future<Map<String, Object?>> request(
    String method, String path, {String body = '', String session = '', String unlock = ''}
  ) async {
    calls++;
    expect(method, 'GET');
    expect(path, '/api/v1/media/item-1/probe');
    expect(session, 'test-session');
    expect(unlock, 'test-unlock');
    return {'status': status, if (status == 200) 'body': {
      'container': 'matroska',
      'duration_ms': 3600000,
      'size_bytes': 1073741824,
      'streams': [
        {'kind': 'STREAM_KIND_VIDEO', 'codec': 'h264', 'width': 1920, 'height': 1080},
        {'kind': 'STREAM_KIND_AUDIO', 'codec': 'aac', 'channels': 2, 'language': 'fra'},
      ],
    }};
  }
}

Widget _app(_ProbeTransport transport) => MaterialApp(home: Scaffold(
  body: MediaProbe(transport: transport, session: 'test-session', unlock: 'test-unlock',
    itemId: 'item-1', language: 'fr'),
));

void main() {
  testWidgets('probe is requested only on demand and shows real tracks', (tester) async {
    final transport = _ProbeTransport(200);
    await tester.pumpWidget(_app(transport));
    expect(transport.calls, 0);
    await tester.tap(find.text('Analyser le fichier'));
    await tester.pumpAndSettle();
    expect(transport.calls, 1);
    expect(find.text('Vidéo · H264 · 1920 × 1080'), findsOneWidget);
    expect(find.text('Audio · AAC · 2 canaux · Français'), findsOneWidget);
    expect(find.text('1.00 Gio'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact probe automatically displays verified technical badges', (tester) async {
    final transport = _ProbeTransport(200);
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: MediaProbe(transport: transport, session: 'test-session', unlock: 'test-unlock',
        itemId: 'item-1', language: 'fr', autoLoad: true, compact: true),
    )));
    await tester.pumpAndSettle();
    expect(transport.calls, 1);
    expect(find.text('Full HD'), findsOneWidget);
    expect(find.text('MKV'), findsOneWidget);
    expect(find.text('Français'), findsOneWidget);
    expect(find.text('HDR'), findsNothing);
    expect(find.text('Dolby Vision'), findsNothing);
    await tester.tap(find.text('Afficher les pistes'));
    await tester.pumpAndSettle();
    expect(find.text('Audio · AAC · 2 canaux · Français'), findsOneWidget);
    expect(transport.calls, 1);
  });

  testWidgets('denied probe never shows invented media details', (tester) async {
    final transport = _ProbeTransport(403);
    await tester.pumpWidget(_app(transport));
    await tester.tap(find.text('Analyser le fichier'));
    await tester.pumpAndSettle();
    expect(find.text('Autorisation de lecture requise.'), findsOneWidget);
    expect(find.textContaining('H264'), findsNothing);
    expect(find.text('Réessayer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
