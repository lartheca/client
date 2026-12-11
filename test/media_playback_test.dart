import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/media_playback.dart';
import 'package:lartheca/features/home/playback_screen.dart';

class _PlayerTransport extends NativeTransport {
  int calls = 0;
  Object? options;
  int status = 403;
  int stops = 0;

  @override
  Future<void> stopPlayback() async { stops++; }

  @override
  Future<Map<String, Object?>> request(String method, String path, {String body = '', String session = '', String unlock = ''}) async {
    expect(method, 'GET');
    expect(session, 'session-test');
    expect(unlock, 'unlock-test');
    if (path.endsWith('/progress')) return {'status': 200, 'body': {'position': 120000, 'completed': false}};
    if (path.endsWith('/probe')) return {'status': 200, 'body': {'duration_ms': 3600000, 'streams': [
      {'index': 0, 'kind': 'STREAM_KIND_VIDEO', 'codec': 'h264', 'height': 1080},
      {'index': 3, 'kind': 'STREAM_KIND_AUDIO', 'codec': 'aac', 'language': 'fra'},
      {'index': 5, 'kind': 'STREAM_KIND_SUBTITLE', 'codec': 'subrip', 'language': 'fra'},
      {'index': 6, 'kind': 'STREAM_KIND_SUBTITLE', 'codec': 'hdmv_pgs_subtitle'},
    ]}};
    return {'status': 404};
  }

  @override
  Future<Map<String, Object?>> startPlayback({
    required String itemId,
    required String options,
    required String session,
    required String unlock,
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
  home: Scaffold(body: SingleChildScrollView(child: MediaPlayback(
    transport: transport, itemId: 'item-1', title: 'Film',
    session: 'session-test', unlock: 'unlock-test', language: 'fr',
    allowed: allowed, nativeSupported: true,
  ))),
);

void main() {
  test('only private session asset URLs are accepted', () {
    const root = 'http://127.0.0.1:12345/0123456789abcdef0123456789abcdef/';
    expect(playbackLoopbackUri(root+'file'), isNotNull);
    expect(playbackLoopbackUri(root+'index.m3u8'), isNotNull);
    expect(playbackLoopbackUri(root+'subtitles.vtt', subtitle: true), isNotNull);
    expect(playbackLoopbackUri(root+'file?token=secret'), isNull);
    expect(playbackLoopbackUri('http://example.org:12345/0123456789abcdef0123456789abcdef/file'), isNull);
    expect(playbackLoopbackUri(root+'../file'), isNull);
  });
  test('quality options conform to REST mode-specific validation', () {
    expect(playbackOptions('direct_play'), {'mode': 'direct_play'});
    expect(playbackOptions('direct_stream'), {'mode': 'direct_stream'});
    expect(playbackOptions('1080'), {'mode': 'hls', 'max_height': 1080, 'video_codec': 'h264'});
    final auto = playbackOptions('auto');
    expect(auto['mode'], 'auto');
    final caps = auto['capabilities'] as Map;
    expect(caps['hdr'], false);
    expect(caps['video_codecs'], containsAll(['h264', 'hevc', 'av1']));
    expect(caps['containers'], contains('matroska'));
    expect(caps['audio_codecs'], contains('dts'));
    expect(caps['max_height'], 4320);
    expect(caps['hls'], true);
    expect(playbackOptions('hevc1080', audioIndex: 3, startMs: 120000, bitrate: 6000000),
      {'mode': 'hls', 'max_height': 1080, 'video_codec': 'hevc', 'audio_stream_index': 3,
       'start_position_ms': 120000, 'max_bitrate_bps': 6000000});
    expect(playbackOptions('direct_stream', subtitleIndex: 5), {'mode': 'direct_stream', 'subtitle_stream_index': 5});
    expect(playbackOptions('direct_play', startMs: 120000), {'mode': 'direct_play'});
    expect(playbackOptions('auto', subtitleIndex: 5, startMs: 120000)['start_position_ms'], 120000);
    expect(playbackOptions('adaptive720', bitrate: 3000000, audioIndex: 3, subtitleIndex: 5, startMs: 120000),
      {'mode': 'hls', 'max_height': 720, 'video_codec': 'h264', 'adaptive': true,
       'max_bitrate_bps': 3000000, 'audio_stream_index': 3, 'subtitle_stream_index': 5,
       'start_position_ms': 120000});
    expect(playbackOptions('adaptivehevc1080', bitrate: 6000000),
      {'mode': 'hls', 'max_height': 1080, 'video_codec': 'hevc', 'adaptive': true,
       'max_bitrate_bps': 6000000});
    expect(playbackOptions('1080', subtitleIndex: 6, burnSubtitle: true),
      {'mode': 'hls', 'max_height': 1080, 'video_codec': 'h264',
       'subtitle_stream_index': 6, 'subtitle_mode': 'burn'});
    expect(() => playbackOptions('adaptive720', subtitleIndex: 6, burnSubtitle: true), throwsArgumentError);
    expect(() => playbackOptions('hevc720', subtitleIndex: 6, burnSubtitle: true, startMs: 1000), throwsArgumentError);
    expect(() => playbackOptions('auto', subtitleIndex: 6, burnSubtitle: true), throwsArgumentError);
    expect(() => playbackOptions('720', burnSubtitle: true), throwsArgumentError);
    expect(() => playbackOptions('adaptive720', bitrate: 800000), throwsArgumentError);
    expect(() => playbackOptions('direct_play', audioIndex: 3), throwsArgumentError);
    expect(() => playbackOptions('direct_stream', startMs: 1000), throwsArgumentError);
    expect(() => playbackOptions('unknown'), throwsArgumentError);
    expect(parsePlaybackPosition('01:02:03'), 3723000);
    expect(parsePlaybackPosition('00:60:00'), isNull);
  });

  testWidgets('denied media has disabled watch action and no native call', (tester) async {
    final transport = _PlayerTransport();
    await tester.pumpWidget(_app(transport, allowed: false));
    final button = tester.widget<FilledButton>(find.ancestor(of: find.text('Regarder'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton)));
    expect(button.onPressed, isNull);
    expect(transport.calls, 0);
  });

  testWidgets('watch uses authorized native original playback by default and handles denial', (tester) async {
    final transport = _PlayerTransport()..status = 403;
    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Regarder'));
    await tester.pumpAndSettle();
    expect(transport.calls, 1);
    expect(transport.options, playbackOptions('direct_play'));
    expect(find.textContaining('Autorisation de lecture requise'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('default resume attempts original stream without server offset', (tester) async {
    final transport = _PlayerTransport();
    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reprendre à 00:02:00'));
    await tester.pumpAndSettle();
    expect(transport.calls, 1);
    expect((transport.options as Map).containsKey('start_position_ms'), false);
    expect(transport.stops, 1);
    expect(tester.takeException(), isNull);
  });
}
