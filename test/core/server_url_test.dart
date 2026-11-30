import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/config/server_url.dart';

void main() {
  group('parseServerUrl', () {
    final valid = {
      '192.168.1.10:7700': 'http://192.168.1.10:7700',
      '  media.example.com  ': 'http://media.example.com',
      'https://example.com/lartheca/': 'https://example.com/lartheca',
      'http://nas.local:7700///': 'http://nas.local:7700',
      'HTTPS://Example.com': 'https://example.com',
    };
    valid.forEach((input, expected) {
      test('accepts "$input"', () {
        expect(parseServerUrl(input).toString(), expected);
      });
    });

    for (final input in [
      '',
      '   ',
      'ftp://example.com',
      'http://',
      'http://example.com/?x=1',
      'http://example.com/#frag',
      'http://user:pass@example.com',
    ]) {
      test('rejects "$input"', () {
        expect(() => parseServerUrl(input), throwsFormatException);
      });
    }
  });
}
