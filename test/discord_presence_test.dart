import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/integrations/discord_presence.dart';

void main() {
  test('Unix socket paths normalize trailing separators and deduplicate', () {
    final paths = discordSocketPaths(['/tmp/', '/tmp', 'relative'], macOS: true);
    expect(paths.length, 10);
    expect(paths.first, '/tmp/discord-ipc-0');
    expect(paths.last, '/tmp/discord-ipc-9');
  });

  test('overlong and invalid Unix socket addresses are skipped', () {
    final longPath = '/'+List.filled(110, 'a').join();
    expect(discordSocketPaths([longPath, 'relative'], macOS: true), isEmpty);
    expect(discordSocketPaths(['/'], macOS: true).first, '/discord-ipc-0');
  });

  final now = DateTime.utc(2026, 12, 11, 12);

  test('private defaults omit media title and timestamps', () {
    final activity = discordActivity(playing: true, shareTitle: false,
      title: 'Private film title', shareProgress: false,
      positionMs: 120000, durationMs: 7200000, rate: 1,
      french: true, now: now);
    expect(activity['type'], 3);
    expect(activity['details'], 'Regarde un contenu');
    expect(activity.containsKey('timestamps'), false);
    expect(jsonEncode(activity), isNot(contains('Private film title')));
    expect(activity.containsKey('assets'), false);
    expect(activity.containsKey('secrets'), false);
  });

  test('progress uses absolute seconds and respects speed and pause', () {
    final playing = discordActivity(playing: true, shareTitle: true,
      title: 'Venom', shareProgress: true,
      positionMs: 120000, durationMs: 7200000, rate: 2,
      french: true, now: now);
    expect(playing['details'], 'Venom');
    expect(playing['state'], 'Lecture · 00:02:00 / 02:00:00');
    final epoch = now.millisecondsSinceEpoch ~/ 1000;
    expect(playing['timestamps'], {'start': epoch - 60, 'end': epoch + 3540});
    final paused = discordActivity(playing: false, shareTitle: true,
      title: 'Venom', shareProgress: true,
      positionMs: 120000, durationMs: 7200000, rate: 1,
      french: true, now: now);
    expect(paused['timestamps'], isNull);
    expect(paused['state'], 'Pause · 00:02:00 / 02:00:00');
  });

  test('handshake frame uses little endian length and application ID', () {
    final bytes = discordFrame(0, {'v': 1, 'client_id': discordApplicationId});
    final header = ByteData.sublistView(bytes, 0, 8);
    expect(header.getUint32(0, Endian.little), 0);
    expect(header.getUint32(4, Endian.little), bytes.length - 8);
    expect(jsonDecode(utf8.decode(bytes.sublist(8))),
      {'v': 1, 'client_id': '1580867339128414301'});
  });
}
