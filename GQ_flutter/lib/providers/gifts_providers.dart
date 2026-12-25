import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/gift.dart';
import '../repositories/gifts_repository.dart';
import 'auth_providers.dart';
import 'stream_retry.dart';

final giftsRepositoryProvider = Provider<GiftsRepository>((ref) {
  return GiftsRepository(
    firestore: ref.watch(firestoreProvider),
    writes: ref.watch(accountWritesProvider),
  );
});

/// Live gifts for the given uid, ordered by position.
final giftsStreamProvider =
    StreamProvider.family<List<Gift>, String>((ref, uid) {
  // Firestore ends a listener whose account signs out, so reopen it on every
  // account change.
  ref.watch(currentUidProvider);
  return ref.watch(giftsRepositoryProvider).streamGifts(uid);
}, retry: quickRetry);
