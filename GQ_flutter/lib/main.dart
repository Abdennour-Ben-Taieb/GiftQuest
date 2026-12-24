import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'providers/auth_providers.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/splash_screen.dart';
import 'services/notification_service.dart';
import 'theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
      (_, uid) => notifications.setAccount(uid),
      fireImmediately: true,
    );
    _lifecycle = AppLifecycleListener(onResume: notifications.registerIfNeeded);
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

  /// "guessing" is ignored: it can wait until the app isn't in use.
  void _onReceived(RemoteMessage message) {
    if (!_signedIn) return;
    if (NotificationType.of(message) != NotificationType.wishAdded) return;
    final text = message.notification?.body ?? 'Your partner added a new wish.';
    _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  void _onTapped(RemoteMessage message) {
    if (!_signedIn) return;
    final tab = _tabFor(NotificationType.of(message));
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