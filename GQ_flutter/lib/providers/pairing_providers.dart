import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/game_result.dart';
import '../repositories/game_results_repository.dart';
import '../repositories/pairing_repository.dart';
import 'auth_providers.dart';
import 'stream_retry.dart';

final gameResultsRepositoryProvider = Provider<GameResultsRepository>((ref) {
  return GameResultsRepository(
    firestore: ref.watch(firestoreProvider),
    writes: ref.watch(accountWritesProvider),
  );
});

final pairingRepositoryProvider = Provider<PairingRepository>((ref) {
  return PairingRepository(
    firestore: ref.watch(firestoreProvider),
    writes: ref.watch(accountWritesProvider),
  );
});

final _shareCodeProvider = FutureProvider.family<String, String>((ref, uid) {
  return ref.watch(pairingRepositoryProvider).ensureMyShareCode(uid);
});

/// The signed-in user's own share code, generating one on first read. Keyed
/// by uid underneath so a new account never sees the previous user's code
/// while its own is loading.
final myShareCodeProvider = Provider<AsyncValue<String>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return const AsyncData('');
  return ref.watch(_shareCodeProvider(uid));
});

/// The signed-in user's results for [itemOwnerId]'s gifts — used to mark the
/// won ones in the partner list. Games in progress are in `myPlaysProvider`.
final gameResultsForOwnerProvider =
    StreamProvider.family<List<GameResult>, String>((ref, itemOwnerId) {
  final guesserUid = ref.watch(currentUidProvider);
  if (guesserUid == null) return Stream.value(const []);
  return ref.watch(gameResultsRepositoryProvider).streamResults(
        itemOwnerId: itemOwnerId,
        guesserUid: guesserUid,
      );
}, retry: quickRetry);

/// Every result recorded against the signed-in user's own gifts (any
/// guesser) — used only to badge their own Home list with "gifted".
final myOwnGameResultsProvider = StreamProvider<List<GameResult>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(gameResultsRepositoryProvider).streamAllResultsForOwner(uid);
}, retry: quickRetry);

class PairingActionState {
  const PairingActionState({this.loading = false, this.error});

  final bool loading;
  final String? error;
}

class PairingController extends Notifier<PairingActionState> {
  @override
  PairingActionState build() => const PairingActionState();

  Future<bool> sendPairRequest(String code) async {
    final myUid = ref.read(firebaseAuthProvider).currentUser?.uid;
    if (myUid == null) return false;
    if (code.trim().isEmpty) {
      state = const PairingActionState(error: 'Enter a code first.');
      return false;
    }

    state = const PairingActionState(loading: true);
    try {
      await ref
          .read(pairingRepositoryProvider)
          .sendPairRequest(myUid: myUid, partnerCode: code.trim());
      state = const PairingActionState();
      return true;
    } catch (e) {
      state = PairingActionState(error: e.toString());
      return false;
    }
  }

  Future<void> acceptPairRequest(String requesterUid) async {
    final myUid = ref.read(firebaseAuthProvider).currentUser?.uid;
    if (myUid == null) return;
    state = const PairingActionState(loading: true);
    try {
      await ref
          .read(pairingRepositoryProvider)
          .acceptPairRequest(myUid: myUid, requesterUid: requesterUid);
      state = const PairingActionState();
    } catch (e) {
      state = PairingActionState(error: e.toString());
    }
  }

  Future<void> declinePairRequest(String requesterUid) async {
    final myUid = ref.read(firebaseAuthProvider).currentUser?.uid;
    if (myUid == null) return;
    state = const PairingActionState(loading: true);
    try {
      await ref
          .read(pairingRepositoryProvider)
          .declinePairRequest(myUid: myUid, requesterUid: requesterUid);
      state = const PairingActionState();
    } catch (e) {
      state = PairingActionState(error: e.toString());
    }
  }

  Future<void> cancelMyPendingRequest(String partnerUid) async {
    final myUid = ref.read(firebaseAuthProvider).currentUser?.uid;
    if (myUid == null) return;
    state = const PairingActionState(loading: true);
    try {
      await ref
          .read(pairingRepositoryProvider)
          .cancelMyPendingRequest(myUid: myUid, partnerUid: partnerUid);
      state = const PairingActionState();
    } catch (e) {
      state = PairingActionState(error: e.toString());
    }
  }

  Future<void> unlink() async {
    final myUid = ref.read(firebaseAuthProvider).currentUser?.uid;
    if (myUid == null) return;
    state = const PairingActionState(loading: true);
    try {
      await ref.read(pairingRepositoryProvider).unlinkMe(myUid);
      state = const PairingActionState();
    } catch (e) {
      state = PairingActionState(error: e.toString());
    }
  }
}

final pairingControllerProvider =
    NotifierProvider<PairingController, PairingActionState>(
  PairingController.new,
);
