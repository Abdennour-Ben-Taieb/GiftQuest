import 'dart:async';
import 'dart:developer' as developer;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../repositories/auth_repository.dart';
import '../services/account_writes.dart';
import '../services/ai_game_client.dart';
import '../services/notification_service.dart';
import 'auth_providers.dart';
import 'partner_wishes_provider.dart';

enum DeletionStep {
  /// Waiting for the user, possibly after a failure.
  form,
  confirming,
  deleting,

  /// The connection was lost, so the account may or may not be gone.
  unclear,
}

class AccountDeletionState {
  const AccountDeletionState({this.step = DeletionStep.form, this.error});

  final DeletionStep step;
  final String? error;
}

/// Deletes the account. The Worker does the deleting; this proves who is
/// asking, keeps the app from writing anything meanwhile, and finds out how
/// it ended.
class AccountDeletionController extends Notifier<AccountDeletionState> {
  @override
  AccountDeletionState build() => const AccountDeletionState();

  // Read up front: this must finish even if the screen is gone.
  late final AuthRepository _auth = ref.read(authRepositoryProvider);
  late final AccountWrites _writes = ref.read(accountWritesProvider);
  late final AiGameClient _worker = ref.read(aiGameClientProvider);
  late final NotificationService _notifications = ref.read(
    notificationServiceProvider,
  );

  /// Whether the Worker was asked before. Being signed out then means that
  /// Firebase found the login gone.
  bool _asked = false;

  /// Confirms with [password], or with Google without one. Returns whether
  /// the account is gone and signed out here.
  Future<bool> delete({String? password}) async {
    if (state.step != DeletionStep.form) return false;
    final uid = _auth.uid;
    if (uid == null && !_asked) {
      _set(DeletionStep.form, "You're signed out. Log in and try again.");
      return false;
    }

    _set(DeletionStep.confirming);
    if (uid != null) _writes.close(uid);
    // Touch them all while `ref` is certainly usable.
    final worker = _worker;
    _notifications;

    // An earlier attempt may have finished after we gave up on it.
    if (await _auth.checkLogin() == LoginStatus.gone) {
      return _finish();
    }
    try {
      await _auth.reauthenticate(password: password);
      await _writes.settle();
    } catch (e) {
      developer.log('Confirming the deletion failed: $e', name: 'GiftQuest');
      return _fail(_confirmMessage(e, withPassword: password != null));
    }

    _set(DeletionStep.deleting);
    _asked = true;
    try {
      await worker.deleteAccount();
    } on AiGameException catch (e) {
      return _afterError(e.code);
    }
    return _finish();
  }

  /// For [DeletionStep.unclear].
  Future<bool> checkAgain() async {
    if (state.step != DeletionStep.unclear) return false;
    _set(DeletionStep.deleting);
    return _afterError('offline');
  }

  /// Errors that don't come from the Worker, so it may still be deleting, or
  /// be done.
  static const _noAnswer = {'timeout', 'offline', 'unknown'};

  Future<bool> _afterError(String code) async {
    final noAnswer = _noAnswer.contains(code);
    var login = await _auth.checkLogin();
    // The login goes last, so give a Worker that is still busy some time.
    for (var i = 0; noAnswer && login == LoginStatus.exists && i < 3; i++) {
      await Future<void>.delayed(const Duration(seconds: 3));
      login = await _auth.checkLogin();
    }
    if (login == LoginStatus.gone) return _finish();
    if (noAnswer && login == LoginStatus.unknown) {
      _set(DeletionStep.unclear); // writes stay closed
      return false;
    }
    return _fail(_deleteMessage(code));
  }

  Future<bool> _finish() async {
    try {
      await _auth.signOut(accountDeleted: true);
    } catch (e) {
      developer.log('Signing out failed: $e', name: 'GiftQuest');
    }
    return true;
  }

  bool _fail(String? message) {
    _writes.reopen();
    // The token may have changed while it couldn't be saved.
    _notifications.registerIfNeeded();
    _set(DeletionStep.form, message);
    return false;
  }

  void _set(DeletionStep step, [String? error]) {
    if (ref.mounted) state = AccountDeletionState(step: step, error: error);
  }

  /// Null when the user simply closed the Google dialog.
  static String? _confirmMessage(Object error, {required bool withPassword}) {
    const offline = "Couldn't connect. Check your internet and try again.";
    return switch (error) {
      GoogleSignInException(code: GoogleSignInExceptionCode.canceled) => null,
      TimeoutException() => offline,
      FirebaseAuthException(:final code) => switch (code) {
        'network-request-failed' => offline,
        'wrong-password' || 'invalid-credential' when withPassword =>
          "That password isn't right. Try again.",
        // Firebase says "not found" for a Google account it has never seen.
        'user-mismatch' || 'user-not-found' when !withPassword =>
          "That's a different Google account. Choose the one you use for "
              'GiftQuest.',
        'too-many-requests' =>
          'Too many attempts. Wait a few minutes, then try again.',
        _ => "Couldn't confirm it's you. Try again.",
      },
      _ => "Couldn't confirm it's you. Try again.",
    };
  }

  static String _deleteMessage(String code) => switch (code) {
    'sign-in-again' =>
      'Too much time passed since you confirmed. Please confirm again.',
    'photos' =>
      "Your photos couldn't be deleted, so we stopped there. Try again in a "
          'moment.',
    'no-index' || 'no-key' =>
      "Deleting accounts isn't working right now. Please try again later.",
    'slow-down' => 'Too many requests. Wait a minute, then try again.',
    'signed-out' || 'login-check' =>
      "Couldn't confirm it's you. Please try again.",
    _ =>
      "That didn't finish, and some of your data may already be gone. Try "
          'again to delete the rest.',
  };
}

final accountDeletionProvider =
    NotifierProvider.autoDispose<
      AccountDeletionController,
      AccountDeletionState
    >(AccountDeletionController.new);
