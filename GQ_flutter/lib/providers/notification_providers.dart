import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_providers.dart';

/// Whether Android is blocking our notifications. Invalidate it whenever the
/// user may have been in the phone's settings.
final notificationsBlockedProvider = FutureProvider.autoDispose<bool>((ref) {
  return ref.watch(notificationServiceProvider).isBlocked();
});
