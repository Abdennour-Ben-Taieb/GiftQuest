import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/user_profile.dart';
import '../services/account_writes.dart';

class UserRepository {
  UserRepository({
    required FirebaseFirestore firestore,
    required this._writes,
  }) : _fs = firestore;

  final FirebaseFirestore _fs;
  final AccountWrites _writes;

  Future<void> saveUser(UserProfile profile) async {
    await _writes.run(
      () => _fs.collection('users').doc(profile.uid).set(profile.toFirestore()),
    );
  }

  /// Creates the profile unless the server already has one, which is never
  /// changed. Returns whether it was created. Unlike [saveUser], this isn't
  /// queued when offline: it fails.
  Future<bool> createIfMissing(UserProfile profile) {
    final doc = _fs.collection('users').doc(profile.uid);
    return _writes.run(
      () => _fs.runTransaction((tx) async {
        if ((await tx.get(doc)).exists) return false;
        tx.set(doc, profile.toFirestore());
        return true;
      }),
    );
  }

  Future<void> setPhotoUrl(String uid, String photoUrl) async {
    await _writes.run(
      () => _fs.collection('users').doc(uid).update({'photoUrl': photoUrl}),
    );
  }

  Future<void> setNotificationsOn(String uid, bool on) async {
    await _writes.run(
      () => _fs.collection('users').doc(uid).update({'notificationsOn': on}),
    );
  }
}
