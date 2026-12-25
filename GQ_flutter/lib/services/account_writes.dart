import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Every Firestore write in the app goes through [run], so that deleting the
/// account can stop them all: a late write would leave data behind that
/// nobody can remove any more.
class AccountWrites {
  AccountWrites(this._auth, this._fs);

  final FirebaseAuth _auth;
  final FirebaseFirestore _fs;

  String? _closedFor;
  final _running = <Future<void>>{};

  /// Whether the account is being deleted, or has been, and no other account
  /// has signed in since.
  bool get closed {
    if (_closedFor == null) return false;
    final uid = _auth.currentUser?.uid;
    return uid == null || uid == _closedFor;
  }

  void close(String uid) => _closedFor = uid;

  /// Call on every sign-in.
  void signedIn(String uid) {
    if (uid != _closedFor) _closedFor = null;
  }

  /// Only once it is certain that the account still exists.
  void reopen() => _closedFor = null;

  Future<T> run<T>(Future<T> Function() write) async {
    if (closed) throw const AccountClosedException();
    final running = write();
    _running.add(running);
    try {
      return await running;
    } finally {
      _running.remove(running);
    }
  }

  /// Waits for the writes that started before [close], including any queued
  /// while the phone was offline. Throws a TimeoutException if they can't be
  /// sent.
  Future<void> settle() async {
    await Future.wait([
      _fs.waitForPendingWrites(),
      for (final write in _running) write.then((_) {}, onError: (Object _) {}),
    ]).timeout(const Duration(seconds: 15));
  }
}

class AccountClosedException implements Exception {
  const AccountClosedException();

  @override
  String toString() => 'This account is being deleted.';
}
