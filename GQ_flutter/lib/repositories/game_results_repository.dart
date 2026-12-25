import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/game_result.dart';
import '../services/account_writes.dart';

class GameResultsRepository {
  final FirebaseFirestore _fs;
  final AccountWrites _writes;

  GameResultsRepository({
    required FirebaseFirestore firestore,
    required this._writes,
  }) : _fs = firestore;

  /// The guesser's win for a single item, or null if it hasn't been won.
  Future<GameResult?> getWin({
    required String itemOwnerId,
    required String itemId,
    required String guesserUid,
  }) async {
    final snap = await _fs
        .collection('users')
        .doc(itemOwnerId)
        .collection('gameResults')
        .where('itemId', isEqualTo: itemId)
        .where('guesserUid', isEqualTo: guesserUid)
        .where('won', isEqualTo: true)
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return null;
    return GameResult.fromFirestore(snap.docs.first);
  }

  /// Live list of [guesserUid]'s results for [itemOwnerId]'s gifts — used to
  /// mark the won ones in the partner list.
  Stream<List<GameResult>> streamResults({
    required String itemOwnerId,
    required String guesserUid,
  }) {
    return _fs
        .collection('users')
        .doc(itemOwnerId)
        .collection('gameResults')
        .where('guesserUid', isEqualTo: guesserUid)
        .snapshots()
        .map((snap) => snap.docs.map(GameResult.fromFirestore).toList());
  }

  /// Live list of every result recorded against [ownerUid]'s own gifts,
  /// regardless of who guessed — used only to badge the owner's own Home
  /// list with "gifted".
  Stream<List<GameResult>> streamAllResultsForOwner(String ownerUid) {
    return _fs
        .collection('users')
        .doc(ownerUid)
        .collection('gameResults')
        .snapshots()
        .map((snap) => snap.docs.map(GameResult.fromFirestore).toList());
  }

  /// Marks a result as gifted — guesser-driven, since they're the one who
  /// knows whether the physical gift actually changed hands.
  Future<void> markGifted({
    required String itemOwnerId,
    required String resultId,
  }) async {
    final result = _fs
        .collection('users')
        .doc(itemOwnerId)
        .collection('gameResults')
        .doc(resultId);
    await _writes.run(
      () => result.update({
        'gifted': true,
        'giftedAt': Timestamp.fromDate(DateTime.now()),
      }),
    );
  }
}
