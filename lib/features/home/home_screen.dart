import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';

/// Placeholder until libraries are listed (needs authentication).
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(currentServerProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Lartheca')),
      body: Center(
        child: Text(
          server == null ? 'Not connected' : 'Connected to ${server.authority}',
          key: const Key('home-status'),
        ),
      ),
    );
  }
}
