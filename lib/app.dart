import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'features/home/home_screen.dart';
import 'features/server_setup/native_setup_screen.dart';
import 'features/server_setup/server_setup_screen.dart';

GoRouter buildRouter({bool native = true}) => GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, __) => native ? const NativeSetupScreen() : const ServerSetupScreen()),
        GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
      ],
    );

class LarthecaApp extends StatefulWidget {
  const LarthecaApp({super.key, this.native = true});

  final bool native;

  @override
  State<LarthecaApp> createState() => _LarthecaAppState();
}

class _LarthecaAppState extends State<LarthecaApp> {
  late final GoRouter _router = buildRouter(native: widget.native);

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF3B5BDB);
    return MaterialApp.router(
      title: 'Lartheca',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      routerConfig: _router,
    );
  }
}
