import 'dart:developer' as developer;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../config/app_config.dart';

/// Whether the signed-in user's login still exists on the server.
enum LoginStatus { exists, gone, unknown }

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
  final Future<void> Function({bool accountDeleted}) beforeSignOut;

  final FirebaseAuth _auth;
  final GoogleSignIn _googleSignIn;
  Future<void>? _googleSignInInit;

  bool _signOutRequested = false;

  /// Whether the sign-out that just happened was the user's own, whose button
  /// opens Login itself. Resets, so call it once per sign-out.
  bool takeSignOutRequest() {
    final requested = _signOutRequested;
    _signOutRequested = false;
    return requested;
  }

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
  ///
  /// With [accountDeleted] nothing is written to Firestore.
  Future<void> signOut({bool accountDeleted = false}) async {
    _signOutRequested = !accountDeleted && _auth.currentUser != null;
    try {
      await beforeSignOut(accountDeleted: accountDeleted);
      await _auth.signOut();
    } catch (_) {
      _signOutRequested = false;
      rethrow;
    }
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
    return _auth.signInWithCredential(await _askGoogle());
  }

  Future<OAuthCredential> _askGoogle() async {
    await _ensureGoogleInitialized();

    final GoogleSignInAccount account = await _googleSignIn.authenticate();
    final String? idToken = account.authentication.idToken;
    if (idToken == null) {
      throw Exception('Google sign-in did not return an ID token');
    }

    return GoogleAuthProvider.credential(idToken: idToken);
  }

  bool get hasPassword => _provider(EmailAuthProvider.PROVIDER_ID) != null;
  bool get hasGoogle => _provider(GoogleAuthProvider.PROVIDER_ID) != null;

  UserInfo? _provider(String id) {
    for (final info in _auth.currentUser?.providerData ?? const <UserInfo>[]) {
      if (info.providerId == id) return info;
    }
    return null;
  }

  /// Confirms that the signed-in user is the one holding the phone, with
  /// [password] or else with Google, and fetches an ID token that says so.
  /// Unlike a new sign-in this can't switch accounts: Firebase refuses
  /// another account's credential.
  Future<void> reauthenticate({String? password}) async {
    final user = _auth.currentUser;
    if (user == null) throw FirebaseAuthException(code: 'no-current-user');
    final AuthCredential credential;
    if (password != null) {
      final email = _provider(EmailAuthProvider.PROVIDER_ID)?.email;
      credential = EmailAuthProvider.credential(
        email: email ?? user.email ?? '',
        password: password,
      );
    } else {
      credential = await _askGoogle();
    }
    const limit = Duration(seconds: 30);
    await user.reauthenticateWithCredential(credential).timeout(limit);
    await user.getIdToken(true).timeout(limit);
  }

  /// Asks the server; never throws.
  Future<LoginStatus> checkLogin() async {
    final user = _auth.currentUser;
    // Firebase signs out by itself when it finds the login gone.
    if (user == null) return LoginStatus.gone;
    try {
      await user.reload().timeout(const Duration(seconds: 10));
      return LoginStatus.exists;
    } on FirebaseAuthException catch (e) {
      developer.log('Login check: ${e.code}', name: 'GiftQuest');
      return switch (e.code) {
        'user-not-found' || 'no-current-user' => LoginStatus.gone,
        _ => LoginStatus.unknown,
      };
    } catch (e) {
      developer.log('Login check failed: $e', name: 'GiftQuest');
      return LoginStatus.unknown;
    }
  }
}
