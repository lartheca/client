import 'package:flutter/material.dart';

class HomePreferences {
  const HomePreferences({
    this.sections = const ['resume', 'watchlist', 'favorites', 'recent'],
    this.hidden = const [],
    this.autoplayHero = false,
  });
  final List<String> sections, hidden;
  final bool autoplayHero;

  static HomePreferences? parse(Object? raw) {
    if (raw is! Map) return null;
    final sections = raw['sections'];
    final hidden = raw['hidden'];
    final autoplay = raw['autoplay_hero'];
    const keys = {'resume', 'watchlist', 'favorites', 'recent'};
    if (sections is! List || hidden is! List || autoplay is! bool ||
        sections.length != keys.length || sections.toSet().length != keys.length ||
        !sections.every(keys.contains) || !hidden.every(keys.contains) ||
        hidden.toSet().length != hidden.length) return null;
    return HomePreferences(sections: sections.cast<String>().toList(),
      hidden: hidden.cast<String>().toList(), autoplayHero: autoplay);
  }

  Map<String, Object?> toJson() => {
    'sections': sections, 'hidden': hidden, 'autoplay_hero': autoplayHero,
  };
}

String homeSectionLabel(String key, String language) => switch (key) {
  'resume' => language == 'fr' ? 'Reprendre la lecture' : 'Continue watching',
  'watchlist' => language == 'fr' ? 'Ma liste' : 'My list',
  'favorites' => language == 'fr' ? 'Favoris' : 'Favorites',
  _ => language == 'fr' ? 'Derniers ajouts' : 'Recently added',
};

Future<HomePreferences?> editHomePreferences(BuildContext context,
  HomePreferences value, String language) {
  final sections = value.sections.toList();
  final hidden = value.hidden.toSet();
  var autoplay = value.autoplayHero;
  String t(String en, String fr) => language == 'fr' ? fr : en;
  return showDialog<HomePreferences>(context: context, builder: (context) =>
    StatefulBuilder(builder: (context, setState) => AlertDialog(
      title: Text(t('Customize home', 'Personnaliser l’accueil')),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < sections.length; i++)
            Row(children: [
              Expanded(child: CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(homeSectionLabel(sections[i], language)),
                value: !hidden.contains(sections[i]),
                onChanged: (visible) => setState(() {
                  if (visible == true) {
                    hidden.remove(sections[i]);
                  } else {
                    hidden.add(sections[i]);
                  }
                }))),
              IconButton(tooltip: t('Move up', 'Monter'),
                onPressed: i == 0 ? null : () => setState(() {
                  final key = sections.removeAt(i);
                  sections.insert(i - 1, key);
                }), icon: const Icon(Icons.arrow_upward)),
              IconButton(tooltip: t('Move down', 'Descendre'),
                onPressed: i == sections.length - 1 ? null : () => setState(() {
                  final key = sections.removeAt(i);
                  sections.insert(i + 1, key);
                }), icon: const Icon(Icons.arrow_downward)),
            ]),
          const Divider(),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: autoplay,
            title: Text(t('Automatically rotate featured titles', 'Défilement automatique du bandeau')),
            subtitle: Text(t('Every 8 seconds, paused while interacting.', 'Toutes les 8 secondes, en pause pendant les interactions.')),
            onChanged: (next) => setState(() => autoplay = next)),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('Cancel', 'Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(context, HomePreferences(
          sections: sections.toList(), hidden: hidden.toList(), autoplayHero: autoplay)),
          child: Text(t('Save', 'Enregistrer'))),
      ],
    )));
}
