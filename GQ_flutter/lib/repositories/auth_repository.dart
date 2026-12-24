import 'dart:developer' as developer;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../config/app_config.dart';

/// Wraps firebase_auth (email/password) and google_sign_in (Google),
/// mirroring the Kotlin app's AuthRepository + SignUpViewModel Google flow.
class AuthRepository {
  AuthRepository({
    FirebaseAuth? auth,
    GoogleSignIn? googleSignIn,
    required this.beforeSignOut,
  }) : _auth = auth ?? FirebaseAuth.instance,
       _googleSignIn = googleSignIn ?? GoogleSignIn.instance;

  /// Cleanup that needs the account to still be signed in. Must not throw,
  /// and must limit its own time.
  final Future<void> Function() beforeSignOut;

  final FirebaseAuth _auth;
  final GoogleSignIn _googleSignIn;
  Future<void>? _googleSignInInit;

  User? get currentUser => _auth.currentUser;
  String? get uid => _auth.currentUser?.uid;

  Stream<User?> authStateChanges() => _auth.authStateChanges();

  Future<void> signIn(String email, String password) async {
    await _auth.signInWithEmailAndPassword(email: email, password: password);
  }

  Future<void> signUp(String email, String password) async {
    await _auth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    );
  }

  /// google_sign_in 7.x requires initialize() to complete before any other
  /// call. Runs it once; a failed attempt is forgotten so the next can retry.
  Future<void> _ensureGoogleInitialized() async {
    final init = _googleSignInInit ??= _googleSignIn.initialize(
      serverClientId: AppConfig.webClientId,
    );
    try {
      await init;
    } catch (_) {
      _googleSignInInit = null;
      rethrow;
    }
  }

  /// Takes this phone off the account's notifications, signs out of
  /// Firebase, then best-effort out of Google. The Google half
  /// only clears the remembered account choice, so neither a failure nor a
  /// hang there may keep the caller from navigating to Login.
  Future<void> signOut() async {
    await beforeSignOut();
    await _auth.signOut();
    try {
      await _signOutOfGoogle().timeout(const Duration(seconds: 3));
    } catch (e) {
      developer.log('Google sign-out failed: $e', name: 'GiftQuest');
    }
  }

  Future<void> _signOutOfGoogle() async {
    await _ensureGoogleInitialized();
    await _googleSignIn.signOut();
  }

  Future<void> sendPasswordReset(String email) async {
    await _auth.sendPasswordResetEmail(email: email);
  }

  /// Signs in with Google via Credential Manager (Android/iOS) and exchanges
  /// the ID token for a Firebase credential.
  Future<UserCredential> signInWithGoogle() async {
    await _ensureGoogleInitialized();

    final GoogleSignInAccount account = await _googleSignIn.authenticate();
    final String? idToken = account.authentication.idToken;
    if (idToken == null) {
      throw Exception('Google sign-in did not return an ID token');
    }

    final credential = GoogleAuthProvider.credential(idToken: idToken);
    return _auth.signInWithCredential(credential);
  }
}
