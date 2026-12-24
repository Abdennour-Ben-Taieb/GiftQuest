import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/play.dart';

/// Read-only: games in progress are written by the AI Worker.
class PlaysRepository {
  PlaysRepository({required FirebaseFirestore firestore}) : _fs = firestore;

  final FirebaseFirestore _fs;

  CollectionReference<Map<String, dynamic>> _playsCol(String guesserUid) =>
      _fs.collection('users').doc(guesserUid).collection('plays');

  /// Live list of every game [guesserUid] has in progress.
  Stream<List<Play>> streamPlays(String guesserUid) {
    return _playsCol(guesserUid).snapshots().map(
      (snap) => snap.docs.map(Play.fromFirestore).toList(),
    );
  }

  /// The game in progress for a single wish, or null if there is none.
  Future<Play?> getPlay({
    required String guesserUid,
    required String ownerUid,
    required String itemId,
  }) async {
    final id = Play.idFor(ownerUid: ownerUid, itemId: itemId);
    final doc = await _playsCol(guesserUid).doc(id).get();
    return doc.exists ? Play.fromFirestore(doc) : null;
  }
}
