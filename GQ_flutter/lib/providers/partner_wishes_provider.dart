import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/game_result.dart';
import '../models/partner_wish.dart';
import '../services/ai_game_client.dart';
import 'auth_providers.dart';
import 'pairing_providers.dart';
import 'stream_retry.dart';

final aiGameClientProvider = Provider<AiGameClient>((ref) {
  return AiGameClient(ref.watch(firebaseAuthProvider));
});

/// Both accounts, so that neither signing in as someone else nor a new partner
/// can show an earlier list.
typedef PartnerWishesKey = ({String uid, String partnerUid});

/// The partner's wishes, in their order. Not live: invalidate it to reload.
/// Meanwhile, and if that fails, the last list stays available as `.value`.
/// Home keeps it alive while the accounts are paired.
///
/// Never reload this on a timer: the Worker allows 60 lists a minute.
final partnerWishesProvider = FutureProvider.autoDispose
    .family<List<PartnerWish>, PartnerWishesKey>((ref, key) async {
      // A new win, even one from another phone, adds the details to the list.
      ref.listen(gameResultsForOwnerProvider(key.partnerUid), (before, after) {
        final had = _wonIds(before);
        final has = _wonIds(after);
        if (had != null && has != null && !had.containsAll(has)) {
          ref.invalidateSelf();
        }
      });

      final (:ownerUid, :wishes) = await ref
          .read(aiGameClientProvider)
          .partnerWishes();
      if (ownerUid != key.partnerUid) throw AiGameException('not-allowed');
      if (!ref.mounted) return wishes;

      final now = DateTime.now();
      DateTime? next;
      for (final wish in wishes) {
        final unlockAt = wish.unlockAt;
        if (!wish.isLocked || unlockAt == null) continue;
        if (next == null || unlockAt.isBefore(next)) next = unlockAt;
      }
      if (next != null) {
        // A second late, so the Worker agrees that the date has passed.
        final timer = Timer(
          next.difference(now) + const Duration(seconds: 1),
          ref.invalidateSelf,
        );
        ref.onDispose(timer.cancel);
      }
      return wishes;
    }, retry: _retry);

/// Right after accepting a request, this phone can know about the pairing a
/// moment before the server does. Nothing else is retried by itself.
Duration? _retry(int retryCount, Object error) =>
    error is AiGameException && error.code == 'not-allowed'
    ? quickRetry(retryCount, error)
    : null;

Set<String>? _wonIds(AsyncValue<List<GameResult>>? results) => results?.value
    ?.where((r) => r.won)
    .map((r) => r.itemId)
    .toSet();
