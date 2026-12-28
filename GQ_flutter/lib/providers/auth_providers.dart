import 'dart:async';
import 'dart:developer' as developer;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:image_picker/image_picker.dart';

import '../models/user_profile.dart';
import '../repositories/auth_repository.dart';
import '../repositories/user_repository.dart';
import '../services/account_writes.dart';
import '../services/cloudinary_service.dart';
import '../services/notification_service.dart';

final firebaseAuthProvider =
    Provider<FirebaseAuth>((ref) => FirebaseAuth.instance);

final firestoreProvider =
    Provider<FirebaseFirestore>((ref) => FirebaseFirestore.instance);

final googleSignInProvider =
    Provider<GoogleSignIn>((ref) => GoogleSignIn.instance);

final accountWritesProvider = Provider<AccountWrites>((ref) {
  return AccountWrites(
    ref.watch(firebaseAuthProvider),
    ref.watch(firestoreProvider),
  );
});

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService(
    ref.watch(firestoreProvider),
    ref.watch(accountWritesProvider),
  );
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    auth: ref.watch(firebaseAuthProvider),
    googleSignIn: ref.watch(googleSignInProvider),
    beforeSignOut: ref.watch(notificationServiceProvider).unregister,
  );
});

final userRepositoryProvider = Provider<UserRepository>((ref) {
  return UserRepository(
    firestore: ref.watch(firestoreProvider),
    writes: ref.watch(accountWritesProvider),
  );
});

final cloudinaryServiceProvider =
    Provider<CloudinaryService>((ref) => CloudinaryService());

/// Live stream of the signed-in Firebase user (null when signed out).
final authStateChangesProvider = StreamProvider<User?>((ref) {
  return ref.watch(authRepositoryProvider).authStateChanges();
});

/// The signed-in user's uid, or null when signed out. Anything scoped to the
/// current account must watch this rather than [firebaseAuthProvider], which
/// is a singleton that never notifies when the account changes.
final currentUidProvider = Provider<String?>((ref) {
  final authState = ref.watch(authStateChangesProvider);
  // Before the first event, use what FirebaseAuth already knows so a cold
  // start with a signed-in user doesn't flash through a signed-out state.
  if (!authState.hasValue) {
    return ref.watch(firebaseAuthProvider).currentUser?.uid;
  }
  return authState.value?.uid;
});

/// Mirrors the Kotlin app's LoginUiState / SignUpUiState.
class AuthFormState {
  const AuthFormState({this.loading = false, this.error});

  final bool loading;
  final String? error;
}

/// Saves a UserProfile for a brand-new Google sign-in, fire-and-forget —
/// matches the Kotlin app, which calls onSuccess() (navigates) before the
/// profile write resolves.
Future<void> _saveGoogleProfileIfNewUser(
  Ref ref,
  UserCredential credential,
) async {
  if (credential.additionalUserInfo?.isNewUser != true) return;
  final user = credential.user;
  if (user == null) return;

  final displayName = user.displayName ?? '';
  final nameParts = displayName.split(' ').where((p) => p.isNotEmpty);
  final nickname = nameParts.isNotEmpty ? nameParts.first : '';
  final notifications = ref.read(notificationServiceProvider);

  unawaited(
    ref
        .read(userRepositoryProvider)
        .saveUser(
          UserProfile(
            uid: user.uid,
            name: displayName,
            nickname: nickname,
            email: user.email ?? '',
            photoUrl: user.photoURL,
          ),
        )
        // The device token is only saved once there is a profile.
        .then((_) => notifications.registerIfNeeded())
        .catchError((_) {}),
  );
}

String _authErrorMessage(Object error) {
  if (error is FirebaseAuthException) {
    return error.message ?? 'Authentication failed';
  }
  if (error is GoogleSignInException) {
    return 'Google sign-in failed: ${error.description ?? error.code.name}';
  }
  return error.toString();
}

class LoginController extends Notifier<AuthFormState> {
  @override
  AuthFormState build() => const AuthFormState();

  Future<bool> signIn(String email, String password) async {
    state = const AuthFormState(loading: true);
    try {
      await ref.read(authRepositoryProvider).signIn(email, password);
      state = const AuthFormState();
      return true;
    } catch (e) {
      state = AuthFormState(error: _authErrorMessage(e));
      return false;
    }
  }

  Future<bool> signInWithGoogle() async {
    state = const AuthFormState(loading: true);
    try {
      final credential =
          await ref.read(authRepositoryProvider).signInWithGoogle();
      state = const AuthFormState();
      await _saveGoogleProfileIfNewUser(ref, credential);
      return true;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        state = const AuthFormState();
        return false;
      }
      state = AuthFormState(error: _authErrorMessage(e));
      return false;
    } catch (e) {
      state = AuthFormState(error: _authErrorMessage(e));
      return false;
    }
  }

  /// Matches Kotlin's LoginViewModel.reset(): failures are swallowed.
  Future<void> sendPasswordReset(String email) async {
    try {
      await ref.read(authRepositoryProvider).sendPasswordReset(email);
    } catch (_) {
      // intentionally ignored
    }
  }
}

final loginControllerProvider =
    NotifierProvider<LoginController, AuthFormState>(LoginController.new);

enum SignUpResult {
  /// The reason is in [AuthFormState.error].
  failed,
  done,

  /// The account is ready, but its photo couldn't be saved.
  doneWithoutPhoto,
}

/// The email belongs to an account with another password, or without one.
class _EmailTakenException implements Exception {
  const _EmailTakenException();
}

class SignUpController extends Notifier<AuthFormState> {
  @override
  AuthFormState build() => const AuthFormState();

  /// Longest wait for a profile write.
  static const _saveLimit = Duration(seconds: 15);
  static const _uploadLimit = Duration(seconds: 30);

  /// Creates the login, then the profile straight away, and only then uploads
  /// the photo: whatever goes wrong with it, the account is complete.
  Future<SignUpResult> signUp({
    required String name,
    required String nickname,
    required String email,
    required String password,
    XFile? photo,
  }) async {
    state = const AuthFormState(loading: true);
    final auth = ref.read(authRepositoryProvider);
    final users = ref.read(userRepositoryProvider);
    try {
      final isNew = await _createLogin(auth, email, password);
      final uid = auth.uid;
      if (uid == null) throw Exception('Signed up, but no UID');
      final profile = UserProfile(
        uid: uid,
        name: name,
        nickname: nickname,
        email: email,
      );

      if (isNew) {
        await _saveProfile(users, profile);
      } else {
        final created = await users
            .createIfMissing(profile)
            .timeout(_saveLimit);
        if (!created) {
          state = const AuthFormState();
          return SignUpResult.done;
        }
        _registerDevice();
      }

      final photoSaved =
          photo == null || await _savePhoto(users, uid, photo);
      state = const AuthFormState();
      return photoSaved ? SignUpResult.done : SignUpResult.doneWithoutPhoto;
    } on _EmailTakenException {
      state = const AuthFormState(
        error: 'This email already has an account. Log in instead.',
      );
    } on TimeoutException {
      state = const AuthFormState(
        error: "Couldn't connect. Check your internet and try again.",
      );
    } catch (e) {
      state = AuthFormState(error: _authErrorMessage(e));
    }
    return SignUpResult.failed;
  }

  /// Returns false when the login existed already, probably from a sign-up that
  /// was cut short, and is now signed in with the same password.
  Future<bool> _createLogin(
    AuthRepository auth,
    String email,
    String password,
  ) async {
    try {
      await auth.signUp(email, password);
      return true;
    } on FirebaseAuthException catch (e) {
      if (e.code != 'email-already-in-use') rethrow;
    }
    try {
      await auth.signIn(email, password);
      return false;
    } on FirebaseAuthException catch (e) {
      const wrongPassword = {
        'wrong-password',
        'invalid-credential',
        'invalid-login-credentials',
      };
      if (wrongPassword.contains(e.code)) throw const _EmailTakenException();
      rethrow;
    }
  }

  Future<void> _saveProfile(UserRepository users, UserProfile profile) async {
    final save = users.saveUser(profile);
    // Even when the save only gets through after the time limit.
    save.then((_) => _registerDevice()).ignore();
    try {
      await save.timeout(_saveLimit);
    } on TimeoutException {
      // Firestore has it queued, and the app already sees it.
      developer.log('Profile save is still pending', name: 'GiftQuest');
    }
  }

  /// The device token is only saved once there is a profile.
  void _registerDevice() =>
      ref.read(notificationServiceProvider).registerIfNeeded().ignore();

  /// Never throws. Returns whether the photo is on the profile.
  Future<bool> _savePhoto(UserRepository users, String uid, XFile photo) async {
    try {
      final url = await ref
          .read(cloudinaryServiceProvider)
          .uploadImage(photo)
          .timeout(_uploadLimit);
      if (url == null) return false;
      await users
          .setPhotoUrl(uid, url)
          // Queued by Firestore, like the profile.
          .timeout(_saveLimit, onTimeout: () {});
      return true;
    } catch (e) {
      developer.log('Saving the profile photo failed: $e', name: 'GiftQuest');
      return false;
    }
  }

  Future<bool> signInWithGoogle() async {
    state = const AuthFormState(loading: true);
    try {
      final credential =
          await ref.read(authRepositoryProvider).signInWithGoogle();
      state = const AuthFormState();
      await _saveGoogleProfileIfNewUser(ref, credential);
      return true;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        state = const AuthFormState();
        return false;
      }
      state = AuthFormState(error: _authErrorMessage(e));
      return false;
    } catch (e) {
      state = AuthFormState(error: _authErrorMessage(e));
      return false;
    }
  }
}

final signUpControllerProvider =
    NotifierProvider<SignUpController, AuthFormState>(SignUpController.new);
