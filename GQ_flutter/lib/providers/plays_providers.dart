import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/play.dart';
import '../repositories/plays_repository.dart';
import 'auth_providers.dart';
import 'stream_retry.dart';

final playsRepositoryProvider = Provider<PlaysRepository>((ref) {
  return PlaysRepository(firestore: ref.watch(firestoreProvider));
});

/// The signed-in user's own games in progress, against any partner's wishes.
final myPlaysProvider = StreamProvider<List<Play>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(playsRepositoryProvider).streamPlays(uid);
}, retry: quickRetry);
