import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/integrations/discord_profile_presence.dart';

void main() {
  test('navigation activity never contains catalogue or profile data', () {
    final activity = discordBrowsingActivity(true);
    expect(activity['type'], 0);
    expect(activity['details'], 'Sur Lartheca');
    expect(activity.containsKey('timestamps'), false);
  });

  test('media kinds have accurate activity types and generic privacy defaults', () {
    Map<String, Object?> activity(DiscordMediaKind kind) => discordMediaActivity(
      kind: kind, shareTitle: false, title: 'Private title',
      shareProgress: false, playing: true, positionMs: 2000,
      durationMs: 60000, rate: 1, french: true, now: DateTime.utc(2026, 12, 11));
    expect(activity(DiscordMediaKind.video)['type'], 3);
    expect(activity(DiscordMediaKind.music)['type'], 2);
    expect(activity(DiscordMediaKind.audiobook)['details'], 'Écoute un contenu');
    expect(activity(DiscordMediaKind.book)['details'], 'Lit un contenu');
    expect(activity(DiscordMediaKind.comic)['type'], 0);
    for (final kind in DiscordMediaKind.values) {
      expect(activity(kind).values, isNot(contains('Private title')));
      expect(activity(kind).containsKey('timestamps'), false);
    }
  });
}
