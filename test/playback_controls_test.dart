import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/features/home/playback_controls.dart';

void main() {
  test('playback clock keeps hours and clamps negative time', () {
    expect(playbackClock(const Duration(hours: 2, minutes: 3, seconds: 4)), '02:03:04');
    expect(playbackClock(const Duration(seconds: -10)), '00:00:00');
  });

  test('skip commands never seek outside the known stream', () {
    const duration = Duration(seconds: 100);
    expect(relativePlaybackSeek(const Duration(seconds: 5), duration, -10), Duration.zero);
    expect(relativePlaybackSeek(const Duration(seconds: 95), duration, 10), duration);
    expect(relativePlaybackSeek(const Duration(seconds: 25), duration, 10),
      const Duration(seconds: 35));
    expect(relativePlaybackSeek(const Duration(seconds: 25), Duration.zero, 10),
      const Duration(seconds: 25));
  });
}
