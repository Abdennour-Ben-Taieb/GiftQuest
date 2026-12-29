import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:giftquest_flutter/screens/login_screen.dart';
import 'package:giftquest_flutter/screens/signup_screen.dart';
import 'package:giftquest_flutter/theme.dart';
import 'package:giftquest_flutter/widgets/sticker.dart';

/// Tests use a font with square letters unless the real ones are loaded, and
/// the overflow checks need real text widths.
Future<void> _loadFonts() async {
  const families = {
    'Fredoka': ['Fredoka-SemiBold', 'Fredoka-Bold'],
    'Schibsted Grotesk': [
      'SchibstedGrotesk-Regular',
      'SchibstedGrotesk-Medium',
      'SchibstedGrotesk-SemiBold',
      'SchibstedGrotesk-Bold',
      'SchibstedGrotesk-Italic',
    ],
  };
  for (final MapEntry(key: family, value: files) in families.entries) {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load('assets/fonts/$file.ttf'));
    }
    await loader.load();
  }
}

/// Shows [screen] on a phone of 360 x 800. An overflow is a Flutter error, which
/// fails the test by itself.
Future<void> _open(WidgetTester tester, Widget screen) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = const Size(1080, 2400);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(theme: buildAppTheme(), home: screen),
    ),
  );
}

Future<void> _type(WidgetTester tester, String label, String text) async {
  await tester.enterText(find.widgetWithText(TextField, label), text);
  // Long enough for the button and the labels to finish animating.
  await tester.pumpAndSettle();
}

bool _enabled(WidgetTester tester, String label) =>
    tester
        .widget<StickerButton>(find.widgetWithText(StickerButton, label))
        .onPressed !=
    null;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  group('Login', () {
    testWidgets('"Log In" needs an email and a password', (tester) async {
      await _open(tester, const LoginScreen());
      expect(_enabled(tester, 'Log In'), isFalse);

      await _type(tester, 'Email', 'sam@example.com');
      expect(_enabled(tester, 'Log In'), isFalse, reason: 'no password');

      await _type(tester, 'Password', 'secret1');
      expect(_enabled(tester, 'Log In'), isTrue);

      await _type(tester, 'Email', '');
      expect(_enabled(tester, 'Log In'), isFalse, reason: 'no email');
    });

    testWidgets('an email of only spaces counts as empty', (tester) async {
      await _open(tester, const LoginScreen());
      await _type(tester, 'Password', 'secret1');
      await _type(tester, 'Email', '   ');
      expect(_enabled(tester, 'Log In'), isFalse);
    });

    testWidgets('"Sign Up" opens the sign-up screen', (tester) async {
      await _open(tester, const LoginScreen());
      expect(find.byType(SignUpScreen), findsNothing);

      final signUp = find.widgetWithText(TextButton, 'Sign Up');
      await tester.ensureVisible(signUp);
      await tester.tap(signUp);
      await tester.pumpAndSettle();

      expect(find.byType(SignUpScreen), findsOneWidget);
      expect(find.text('Create Account'), findsOneWidget);
    });
  });

  group('Sign up', () {
    const valid = {
      'Name': 'Sam Doe',
      'Nickname': 'Sam',
      'Email': 'sam@example.com',
      'Password (min 6)': 'secret',
    };

    testWidgets('"Create Account" is enabled by the last field', (
      tester,
    ) async {
      await _open(tester, const SignUpScreen());
      for (final MapEntry(key: label, value: text) in valid.entries) {
        expect(
          _enabled(tester, 'Create Account'),
          isFalse,
          reason: '$label is still empty',
        );
        await _type(tester, label, text);
      }
      expect(_enabled(tester, 'Create Account'), isTrue);
    });

    testWidgets('"Create Account" needs every field to be valid', (
      tester,
    ) async {
      await _open(tester, const SignUpScreen());
      for (final MapEntry(key: label, value: text) in valid.entries) {
        await _type(tester, label, text);
      }

      const invalid = {
        'Name': ['', '   '],
        'Nickname': ['', '   '],
        'Email': ['', 'sam', 'sam@', 'sam@example', '@example.com'],
        'Password (min 6)': ['', 'secre'],
      };
      for (final MapEntry(key: label, value: texts) in invalid.entries) {
        for (final text in texts) {
          await _type(tester, label, text);
          expect(
            _enabled(tester, 'Create Account'),
            isFalse,
            reason: '$label is "$text"',
          );
        }
        await _type(tester, label, valid[label]!);
        expect(_enabled(tester, 'Create Account'), isTrue);
      }
    });

    testWidgets('does not ask for a date of birth', (tester) async {
      await _open(tester, const SignUpScreen());
      expect(
        find.textContaining(RegExp('birth|dob', caseSensitive: false)),
        findsNothing,
      );
      expect(
        tester
            .widgetList<TextField>(find.byType(TextField))
            .map((field) => field.decoration?.labelText),
        valid.keys,
      );
    });
  });
}
