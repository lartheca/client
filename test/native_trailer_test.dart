import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lartheca/iroh');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('valid trailer opens the internal native player with locale', () async {
    expect(await const NativeTransport().openTrailer('abcdefghijk', language: 'fr'), isTrue);
    expect(calls.single.method, 'openTrailer');
    expect(calls.single.arguments, {'key': 'abcdefghijk', 'language': 'fr'});
  });

  test('invalid video keys never reach the native player', () async {
    for (final key in ['https://youtube.com/watch?v=abcdefghijk', 'abcdefghij/', 'short']) {
      expect(await const NativeTransport().openTrailer(key), isFalse);
    }
    expect(calls, isEmpty);
  });
}
