import 'package:flutter_test/flutter_test.dart';
import 'package:giftquest_flutter/models/user_profile.dart';
import 'package:giftquest_flutter/repositories/auth_repository.dart';
import 'package:giftquest_flutter/services/missing_profile.dart';

const _exists = LoginStatus.exists;
const _gone = LoginStatus.gone;
const _unknown = LoginStatus.unknown;

void main() {
  group('explainMissingProfile', () {
    // testWidgets, because its clock is fake.
    Future<({LoginStatus? early, LoginStatus? result, int checks})> run(
      WidgetTester tester,
      List<LoginStatus> logins, {
      int missingFor = 99,
    }) async {
      var checks = 0;
      var asked = 0;
      LoginStatus? result;
      explainMissingProfile(
        stillMissing: () => asked++ < missingFor,
        checkLogin: () async => logins[checks++],
      ).then((r) => result = r);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 4));
      final early = result;
      await tester.pump(const Duration(seconds: 1));
      return (early: early, result: result, checks: checks);
    }

    testWidgets('says "exists" only after all 4 checks', (tester) async {
      final r = await run(tester, [_exists, _exists, _exists, _exists]);
      expect(r, (early: null, result: _exists, checks: 4));
    });

    testWidgets('stops as soon as the login is gone', (tester) async {
      final r = await run(tester, [_exists, _gone]);
      expect(r, (early: _gone, result: _gone, checks: 2));
    });

    testWidgets('finds a login that goes last', (tester) async {
      final r = await run(tester, [_exists, _exists, _exists, _gone]);
      expect(r.result, _gone);
    });

    testWidgets('one failed check is enough to not be sure', (tester) async {
      final r = await run(tester, [_exists, _unknown, _exists, _exists]);
      expect(r.result, _unknown);
    });

    testWidgets('gives up when the profile appears', (tester) async {
      final all = [_exists, _exists, _exists, _exists];
      expect((await run(tester, all, missingFor: 2)).checks, 2);
      // Between the last check and the answer.
      expect((await run(tester, all, missingFor: 4)).result, _unknown);
    });
  });

  group('UserProfile.basic', () {
    test('uses the display name', () {
      final p = UserProfile.basic(
        uid: 'u',
        email: 'sam@example.com',
        displayName: ' Sam Doe ',
      );
      expect((p.uid, p.name, p.nickname), ('u', 'Sam Doe', 'Sam Doe'));
      expect(p.email, 'sam@example.com');
      expect(p.photoUrl, isNull);
    });

    test('falls back to the email', () {
      for (final displayName in [null, '', '  ']) {
        final p = UserProfile.basic(
          uid: 'u',
          email: 'sam.doe@example.com',
          displayName: displayName,
        );
        expect((p.name, p.nickname), ('sam.doe', 'sam.doe'));
      }
    });
  });
}
