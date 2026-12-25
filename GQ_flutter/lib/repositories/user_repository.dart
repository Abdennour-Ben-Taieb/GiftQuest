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

  Future<void> setNotificationsOn(String uid, bool on) async {
    await _writes.run(
      () => _fs.collection('users').doc(uid).update({'notificationsOn': on}),
    );
  }
}
