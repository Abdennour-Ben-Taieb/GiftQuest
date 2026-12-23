import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/user_profile.dart';
import 'auth_providers.dart';
import 'stream_retry.dart';

/// Live document for any uid — used to watch both "my" profile (for
/// linkedWith/myShareCode) and the partner's profile (for their name).
final userProfileStreamProvider =
    StreamProvider.family<UserProfile?, String>((ref, uid) {
  // Firestore ends a listener whose account signs out, so reopen it on every
  // account change.
  ref.watch(currentUidProvider);
  return ref
      .watch(firestoreProvider)
      .collection('users')
      .doc(uid)
      .snapshots()
      .map((doc) => doc.exists ? UserProfile.fromFirestore(doc) : null);
}, retry: quickRetry);

/// The signed-in user's own profile. Delegates to the per-uid provider so
/// that switching accounts can't expose the previous user's profile: a single
/// StreamProvider would keep it as `.value` while the new one loads.
final myProfileStreamProvider = Provider<AsyncValue<UserProfile?>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return const AsyncData(null);
  return ref.watch(userProfileStreamProvider(uid));
});
