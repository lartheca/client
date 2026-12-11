import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/media_playback.dart';

class _PlayerTransport extends NativeTransport {
  int calls = 0;
  Object? options;
  int status = 200;

  @override
  Future<Map<String, Object?>> playMedia({
    required String itemId,
    required String options,
    required String session,
    required String unlock,
    required String title,
    required String language,
  }) async {
    calls++;
    expect(itemId, 'item-1');
    expect(session, 'session-test');
    expect(unlock, 'unlock-test');
    this.options = jsonDecode(options);
    return {'status': status};
  }
}

Widget _app(_PlayerTransport transport, {bool allowed = true}) => MaterialApp(
  home: Scaffold(body: MediaPlayback(
    transport: transport, itemId: 'item-1', title: 'Film',
    session: 'session-test', unlock: 'unlock-test', language: 'fr',
    allowed: allowed, nativeSupported: true,
  )),
);

void main() {
  test('quality options conform to REST mode-specific validation', () {
    expect(playbackOptions('direct_play'), {'mode': 'direct_play'});
    expect(playbackOptions('direct_stream'), {'mode': 'direct_stream'});
    expect(playbackOptions('1080'), {'mode': 'hls', 'max_height': 1080, 'video_codec': 'h264'});
    final auto = playbackOptions('auto');
    expect(auto['mode'], 'auto');
    final caps = auto['capabilities'] as Map;
    expect(caps['hdr'], false);
    expect(caps['video_codecs'], ['h264']);
    expect(caps['hls'], true);
    expect(() => playbackOptions('unknown'), throwsArgumentError);
  });

  testWidgets('denied media has disabled watch action and no native call', (tester) async {
    final transport = _PlayerTransport();
    await tester.pumpWidget(_app(transport, allowed: false));
    final button = tester.widget<FilledButton>(find.ancestor(of: find.text('Regarder'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton)));
    expect(button.onPressed, isNull);
    expect(transport.calls, 0);
  });

  testWidgets('watch uses authorized native automatic playback and handles denial', (tester) async {
    final transport = _PlayerTransport()..status = 403;
    await tester.pumpWidget(_app(transport));
    await tester.tap(find.text('Regarder'));
    await tester.pumpAndSettle();
    expect(transport.calls, 1);
    expect(transport.options, playbackOptions('auto'));
    expect(find.textContaining('Autorisation de lecture requise'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
