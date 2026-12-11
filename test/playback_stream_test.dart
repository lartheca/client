import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/features/home/playback_screen.dart';

void main() {
  test('direct playback checks a bounded range, not the entire movie', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? range;
    server.listen((request) async {
      range = request.headers.value(HttpHeaders.rangeHeader);
      request.response
        ..statusCode = 206
        ..contentLength = 4
        ..headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-3/4')
        ..add([0x1a, 0x45, 0xdf, 0xa3]);
      await request.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:'+server.port.toString()+'/file');
    expect(await checkPlaybackStream(url, direct: true), isNull);
    expect(range, 'bytes=0-4095');
  });

  test('denied range is reported without exposing private URL', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.statusCode = 404;
      await request.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:'+server.port.toString()+'/private/file');
    expect(await checkPlaybackStream(url, direct: true), 'HTTP 404');
  });

  test('HLS playlist check rejects non-playlist body', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('not a playlist');
      await request.response.close();
    });
    final url = Uri.parse('http://127.0.0.1:'+server.port.toString()+'/index.m3u8');
    expect(await checkPlaybackStream(url, direct: false), 'invalid HLS playlist');
  });

  test('native diagnostics expose categories, never stream URLs', () {
    expect(playbackErrorCategory('HTTP error 404 http://127.0.0.1:1234/private/file'), 'HTTP 404');
    expect(playbackErrorCategory('Failed to open http://127.0.0.1:1234/private/file'), 'media open failed');
    expect(playbackErrorCategory('Connection refused'), 'connection refused');
    expect(playbackErrorCategory('secret-token'), 'native player error');
    expect(playbackErrorCategory('Unable to load playlist /private/tmp/test.m3u'), 'internal playlist rejected');
    expect(playbackErrorCategory('VideoToolbox video output failed'), 'video output error');
    expect(redactPlaybackLog('Failed to open http://127.0.0.1:1234/0123456789abcdef0123456789abcdef/file'), 'Failed to open [url]');
    expect(redactPlaybackLog('Unable to load playlist /private/tmp/test.m3u'), 'Unable to load playlist [path]');
    expect(redactPlaybackLog('Authorization: Bearer secret'), 'Authorization: [credential]');
  });
}
