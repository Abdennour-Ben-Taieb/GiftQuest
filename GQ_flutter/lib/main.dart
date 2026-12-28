import 'dart:async';
import 'dart:developer' as developer;

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'models/user_profile.dart';
import 'providers/auth_providers.dart';
import 'providers/partner_wishes_provider.dart';
import 'providers/user_providers.dart';
import 'repositories/auth_repository.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/splash_screen.dart';
import 'services/missing_profile.dart';
import 'services/notification_service.dart';
import 'theme.dart';

/// The licenses of the bundled fonts, for Flutter's license page.
Stream<LicenseEntry> _fontLicenses() async* {
  yield LicenseEntryWithLineBreaks(
    ['Fredoka'],
    await rootBundle.loadString('assets/fonts/OFL-Fredoka.txt'),
  );
  yield LicenseEntryWithLineBreaks(
    ['Schibsted Grotesk'],
    await rootBundle.loadString('assets/fonts/OFL-SchibstedGrotesk.txt'),
  );
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(_fontLicenses);
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  final launchedBy = await NotificationService.launchedBy();
  runApp(
    ProviderScope(
      child: MyApp(launchedBy: launchedBy),
    ),
  );
}

/// The Home tab a notification is about.
int _tabFor(NotificationType? type) => switch (type) {
  NotificationType.wishAdded => HomeScreen.partnerTab,
  NotificationType.guessing || null => HomeScreen.myWishesTab,
};

/// Whether someone is signed in whose profile doesn't exist.
final _profileMissingProvider = Provider<bool>((ref) {
  if (ref.watch(currentUidProvider) == null) return false;
  final profile = ref.watch(myProfileStreamProvider);
  return profile.hasValue && !profile.isLoading && profile.value == null;
});

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key, this.launchedBy});

  /// The notification that was tapped to open the app from closed.
  final NotificationType? launchedBy;

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  late final AppLifecycleListener _lifecycle;
  final _subscriptions = <StreamSubscription<RemoteMessage>>[];

  @override
  void initState() {
    super.initState();
    final notifications = ref.read(notificationServiceProvider);
    // Riverpod pauses providers nobody is listening to. This also keeps the
    // auth stream live for the whole app, so an account switch made while no
    // signed-in screen is mounted is already known when Home opens.
    ref.listenManual(
      currentUidProvider,
      (previous, uid) {
        notifications.setAccount(uid);
        if (uid != null) {
          ref.read(accountWritesProvider).signedIn(uid);
        } else if (previous != null) {
          _onSignedOut();
        }
      },
      fireImmediately: true,
    );
    ref.listenManual(_profileMissingProvider, (_, missing) {
      if (missing) _checkLogin();
    }, fireImmediately: true);
    // _checkLogin leaves the profile to a sign-up under way. If that ended
    // without one, check again.
    ref.listenManual(signUpControllerProvider.select((s) => s.loading), (
      _,
      loading,
    ) {
      if (!loading && ref.read(_profileMissingProvider)) _checkLogin();
    });
    _lifecycle = AppLifecycleListener(
      onShow: _reloadPartnerWishes,
      onResume: () {
        notifications.registerIfNeeded();
        if (ref.read(_profileMissingProvider)) _checkLogin();
      },
    );
    _subscriptions
      ..add(notifications.received.listen(_onReceived))
      ..add(notifications.tapped.listen(_onTapped));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }

  bool get _signedIn => ref.read(firebaseAuthProvider).currentUser != null;

  /// Opens Login after a sign-out by Firebase itself, because the login is gone
  /// or its session ended. The log out buttons and the account deletion open
  /// Login on their own.
  void _onSignedOut() {
    final requested = ref.read(authRepositoryProvider).takeSignOutRequest();
    if (requested || ref.read(accountWritesProvider).closed) return;
    // Not from inside a provider's notification, which may come mid-build.
    Future.microtask(() {
      if (!mounted || _signedIn) return;
      _navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
      _messengerKey.currentState
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(content: Text("You've been signed out.")),
        );
    });
  }

  /// Reloads the list now if it's on screen, otherwise when it next is.
  void _reloadPartnerWishes() => ref.invalidate(partnerWishesProvider);

  bool _checkingLogin = false;

  /// A missing profile can mean that the account was deleted: from another
  /// phone, or while the app was closed. Firebase would only notice when the ID
  /// token expires, up to an hour later. It can also mean that a sign-up was
  /// cut short, and then the profile is created here.
  Future<void> _checkLogin() async {
    if (_checkingLogin) return;
    _checkingLogin = true;
    try {
      final auth = ref.read(authRepositoryProvider);
      final writes = ref.read(accountWritesProvider);
      final users = ref.read(userRepositoryProvider);
      final notifications = ref.read(notificationServiceProvider);
      final uid = auth.uid;
      if (uid == null) return;
      final login = await explainMissingProfile(
        stillMissing: () =>
            mounted &&
            auth.uid == uid &&
            !writes.closed &&
            ref.read(_profileMissingProvider),
        checkLogin: auth.checkLogin,
      );
      if (login == LoginStatus.gone) {
        // Unless Firebase just signed out by itself. Leads to _onSignedOut.
        if (auth.uid == uid && !writes.closed) {
          await auth.signOut(accountDeleted: true);
        }
        return;
      }
      if (login != LoginStatus.exists) return;
      // A sign-up under way creates a better one, from its form.
      if (ref.read(signUpControllerProvider).loading) return;
      final user = auth.currentUser;
      await users.createIfMissing(
        UserProfile.basic(
          uid: uid,
          email: user?.email,
          displayName: user?.displayName,
        ),
      );
      await notifications.registerIfNeeded();
    } catch (e) {
      developer.log('Repairing the account failed: $e', name: 'GiftQuest');
    } finally {
      _checkingLogin = false;
    }
  }

  /// "guessing" is ignored: it can wait until the app isn't in use.
  void _onReceived(RemoteMessage message) {
    if (!_signedIn) return;
    if (NotificationType.of(message) != NotificationType.wishAdded) return;
    _reloadPartnerWishes();
    final text = message.notification?.body ?? 'Your partner added a new wish.';
    _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  void _onTapped(RemoteMessage message) {
    if (!_signedIn) return;
    // The account is being deleted: nothing may close that screen.
    if (ref.read(accountWritesProvider).closed) return;
    final type = NotificationType.of(message);
    if (type == NotificationType.wishAdded) _reloadPartnerWishes();
    final tab = _tabFor(type);
    _navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => HomeScreen(initialTab: tab)),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GiftQuest',
      theme: buildAppTheme(),
      navigatorKey: _navigatorKey,
      scaffoldMessengerKey: _messengerKey,
      home: SplashScreen(child: AuthGate(homeTab: _tabFor(widget.launchedBy))),
    );
  }
}

/// Picks the start screen once, the same way the Kotlin app's NavHost
/// chooses its startDestination from `FirebaseAuth.getInstance().currentUser`.
/// Navigation between screens afterwards is explicit (Navigator push /
/// pushAndRemoveUntil), not driven by rebuilding this gate.
class AuthGate extends ConsumerWidget {
  const AuthGate({super.key, this.homeTab = HomeScreen.myWishesTab});

  final int homeTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLoggedIn = ref.read(firebaseAuthProvider).currentUser != null;
    return isLoggedIn ? HomeScreen(initialTab: homeTab) : const LoginScreen();
  }
}