import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api/lartheca_api.dart';

/// Builds an API client for a server address. Overridden in tests.
final apiFactoryProvider = Provider<LarthecaApi Function(Uri)>(
  (ref) => LarthecaApi.new,
);

/// The server the user connected to, or null before setup.
///
/// Kept in memory for now; persisted with Drift in a later change.
final currentServerProvider = StateProvider<Uri?>((ref) => null);
