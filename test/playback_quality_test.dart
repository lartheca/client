import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/features/home/playback_screen.dart';

void main() {
  test('original playback rejects remux and transcoded grants', () {
    expect(acceptsPlaybackMode('direct_play', 'direct_play'), isTrue);
    expect(acceptsPlaybackMode('direct_play', 'direct_stream'), isFalse);
    expect(acceptsPlaybackMode('direct_play', 'hls'), isFalse);
  });
  test('explicit conversion matches the requested mode', () {
    expect(acceptsPlaybackMode('direct_stream', 'direct_stream'), isTrue);
    expect(acceptsPlaybackMode('direct_stream', 'hls'), isFalse);
    expect(acceptsPlaybackMode('hls', 'hls'), isTrue);
    expect(acceptsPlaybackMode('hls', 'direct_play'), isFalse);
  });
  test('automatic permits valid modes only', () {
    for (final mode in ['direct_play', 'direct_stream', 'hls']) {
      expect(acceptsPlaybackMode('auto', mode), isTrue);
    }
    expect(acceptsPlaybackMode('auto', 'unknown'), isFalse);
    expect(acceptsPlaybackMode('auto', null), isFalse);
  });
}
