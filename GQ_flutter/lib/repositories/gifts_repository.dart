import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/gift.dart';
import '../services/account_writes.dart';

class GiftsRepository {
  final FirebaseFirestore _fs;
  final AccountWrites _writes;

  GiftsRepository({
    required FirebaseFirestore firestore,
    required this._writes,
  }) : _fs = firestore;

  CollectionReference<Map<String, dynamic>> _itemsCol(String userId) =>
      _fs.collection('users').doc(userId).collection('items');

  /// Live stream of a user's gifts, ordered by position (matches Kotlin's
  /// itemsFlow behavior).
  Stream<List<Gift>> streamGifts(String userId) {
    return _itemsCol(userId)
        .orderBy('position')
        .snapshots()
        .map((snap) => snap.docs.map(Gift.fromFirestore).toList());
  }

  /// Returns the new wish's id.
  Future<String> addGift({
    required String userId,
    required String title,
    required String category,
    required double price,
    String currency = 'TND',
    required String link,
    required String hint,
    String? photoUrl,
    GiftVisibility visibility = GiftVisibility.onPairing,
    DateTime? unlockAt,
  }) async {
    final col = _itemsCol(userId);

    // Mirror Kotlin's "append to end" position logic
    final last = await col.orderBy('position', descending: true).limit(1).get();
    final nextPos = last.docs.isEmpty
        ? 0.0
        : ((last.docs.first.data()['position'] as num?)?.toDouble() ?? -1.0) + 1.0;

    final now = DateTime.now();
    final wish = {
      'title': title,
      'category': category,
      'price': price,
      'currency': currency,
      'link': link,
      'hint': hint,
      'position': nextPos,
      'createdAt': Timestamp.fromDate(now),
      'updatedAt': Timestamp.fromDate(now),
      'photoUrl': photoUrl,
      'visibility': visibility.value,
      'unlockAt': unlockAt == null ? null : Timestamp.fromDate(unlockAt),
      'revealedManually': false,
    };
    final doc = await _writes.run(() => col.add(wish));
    return doc.id;
  }

  Future<void> updateGift({
    required String userId,
    required String giftId,
    required String title,
    required String category,
    required double price,
    String currency = 'TND',
    required String link,
    required String hint,
    String? photoUrl,
    GiftVisibility visibility = GiftVisibility.onPairing,
    DateTime? unlockAt,
  }) async {
    final changes = {
      'title': title,
      'category': category,
      'price': price,
      'currency': currency,
      'link': link,
      'hint': hint,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
      'photoUrl': photoUrl,
      'visibility': visibility.value,
      'unlockAt': unlockAt == null ? null : Timestamp.fromDate(unlockAt),
    };
    await _writes.run(
      () => _itemsCol(userId).doc(giftId).update(changes),
    );
  }

  Future<void> deleteGift({required String userId, required String giftId}) async {
    await _writes.run(() => _itemsCol(userId).doc(giftId).delete());
  }

  /// Owner-side early reveal for a `manual`-visibility wish.
  Future<void> revealNow({required String userId, required String giftId}) async {
    await _writes.run(
      () => _itemsCol(userId).doc(giftId).update({'revealedManually': true}),
    );
  }

  Future<void> reorder({required String userId, required List<String> giftIdsInOrder}) async {
    final col = _itemsCol(userId);
    final batch = _fs.batch();

    for (var i = 0; i < giftIdsInOrder.length; i++) {
      batch.update(col.doc(giftIdsInOrder[i]), {
        'position': i.toDouble(),
        'updatedAt': Timestamp.fromDate(DateTime.now()),
      });
    }

    await _writes.run(batch.commit);
  }
}
