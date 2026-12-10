import 'package:flutter/material.dart';

class ProfileAvatars {
  static const catalog = <String, (String, String, Color)>{
    'default': ('Default', '', Color(0xFF525C80)),
    'cat': ('Cat', '🐱', Color(0xFF6250A1)),
    'dog': ('Dog', '🐶', Color(0xFF935C38)),
    'rabbit': ('Rabbit', '🐰', Color(0xFF914D79)),
    'bird': ('Bird', '🐦', Color(0xFF287A91)),
    'robot': ('Robot', '🤖', Color(0xFF405D80)),
    'fox': ('Fox', '🦊', Color(0xFF9A512F)),
    'bear': ('Bear', '🐻', Color(0xFF755540)),
    'owl': ('Owl', '🦉', Color(0xFF555B85)),
    'panda': ('Panda', '🐼', Color(0xFF377564)),
    'astronaut': ('Astronaut', '🧑‍🚀', Color(0xFF3E4F91)),
    'dinosaur': ('Dinosaur', '🦖', Color(0xFF427A48)),
  };

  static String symbol(Object? avatar, String name) {
    final entry = catalog[avatar];
    if (entry != null && entry.$2.isNotEmpty) return entry.$2;
    return name.isEmpty ? '?' : String.fromCharCode(name.runes.first).toUpperCase();
  }

  static Color? color(Object? avatar) =>
      avatar == null || avatar == 'default' ? null : catalog[avatar]?.$3;

  static Future<String?> pick(BuildContext context, Object? current, String name) =>
      showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Choose an avatar'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Wrap(spacing: 12, runSpacing: 12, children: [
                for (final entry in catalog.entries)
                  SizedBox(width: 92, child: Semantics(
                    selected: (current ?? 'default') == entry.key,
                    button: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => Navigator.pop(context, entry.key),
                      child: Column(children: [
                        Container(
                          width: 76, height: 76,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: entry.value.$3,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: (current ?? 'default') == entry.key
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                          child: Text(symbol(entry.key, name),
                            style: const TextStyle(fontSize: 36, color: Colors.white)),
                        ),
                        const SizedBox(height: 4),
                        Text(entry.value.$1),
                      ]),
                    ),
                  )),
              ]),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
        ),
      );
}
