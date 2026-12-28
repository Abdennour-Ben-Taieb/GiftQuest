import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:giftquest_flutter/models/user_profile.dart';
import 'package:giftquest_flutter/providers/auth_providers.dart';
import 'package:giftquest_flutter/repositories/auth_repository.dart';
import 'package:giftquest_flutter/repositories/user_repository.dart';
import 'package:giftquest_flutter/services/cloudinary_service.dart';
import 'package:giftquest_flutter/services/notification_service.dart';
import 'package:image_picker/image_picker.dart';

/// What the app did, in order.
final _calls = <String>[];

class _Auth implements AuthRepository {
  String? signUpError;
  String? signInError;

  @override
  String? uid;

  @override
  Future<void> signUp(String email, String password) async {
    _calls.add('signUp');
    if (signUpError case final code?) throw FirebaseAuthException(code: code);
    uid = 'u';
  }

  @override
  Future<void> signIn(String email, String password) async {
    _calls.add('signIn');
    if (signInError case final code?) throw FirebaseAuthException(code: code);
    uid = 'u';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Users implements UserRepository {
  Future<void> Function() onSave = () async {};
  Future<bool> Function() onCreate = () async => true;
  Future<void> Function() onPhoto = () async {};
  UserProfile? profile;

  @override
  Future<void> saveUser(UserProfile profile) {
    _calls.add('save');
    this.profile = profile;
    return onSave();
  }

  @override
  Future<bool> createIfMissing(UserProfile profile) {
    _calls.add('createIfMissing');
    this.profile = profile;
    return onCreate();
  }

  @override
  Future<void> setPhotoUrl(String uid, String photoUrl) {
    _calls.add('photo $uid $photoUrl');
    return onPhoto();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Cloudinary implements CloudinaryService {
  Future<String?> Function() onUpload = () async => 'url';

  @override
  Future<String?> uploadImage(XFile file) {
    _calls.add('upload');
    return onUpload();
  }
}

class _Notifications implements NotificationService {
  @override
  Future<void> registerIfNeeded() async => _calls.add('register');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Auth auth;
  late _Users users;
  late _Cloudinary cloudinary;
  late ProviderContainer container;

  setUp(() {
    _calls.clear();
    auth = _Auth();
    users = _Users();
    cloudinary = _Cloudinary();
    container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        userRepositoryProvider.overrideWithValue(users),
        cloudinaryServiceProvider.overrideWithValue(cloudinary),
        notificationServiceProvider.overrideWithValue(_Notifications()),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<SignUpResult> signUp({bool withPhoto = true}) => container
      .read(signUpControllerProvider.notifier)
      .signUp(
        name: 'Sam Doe',
        nickname: 'Sam',
        email: 'sam@example.com',
        password: 'secret1',
        photo: withPhoto ? XFile('photo.jpg') : null,
      );

  AuthFormState state() => container.read(signUpControllerProvider);

  group('new account', () {
    test('saves the profile without photo first, then the photo', () async {
      expect(await signUp(), SignUpResult.done);
      expect(_calls.where((c) => c != 'register'), [
        'signUp',
        'save',
        'upload',
        'photo u url',
      ]);
      expect(_calls, contains('register'));
      expect(users.profile?.name, 'Sam Doe');
      expect(users.profile?.nickname, 'Sam');
      expect(users.profile?.photoUrl, isNull);
      expect((state().loading, state().error), (false, null));
    });

    test('without a photo nothing is uploaded', () async {
      expect(await signUp(withPhoto: false), SignUpResult.done);
      expect(_calls, isNot(contains('upload')));
    });

    test('a real save error is shown, and no photo uploaded', () async {
      users.onSave = () async => throw FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
      );
      expect(await signUp(), SignUpResult.failed);
      expect(state().error, contains('permission-denied'));
      expect(state().loading, isFalse);
      expect(_calls, ['signUp', 'save']);
    });

    testWidgets('carries on when the save takes 15 seconds', (tester) async {
      final save = Completer<void>();
      users.onSave = () => save.future;
      SignUpResult? result;
      signUp(withPhoto: false).then((r) => result = r);
      await tester.pump(const Duration(seconds: 14));
      expect(result, isNull);
      expect(state().loading, isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(result, SignUpResult.done);
      expect(_calls, isNot(contains('register')));

      save.complete();
      await tester.pump();
      expect(_calls, contains('register'));
    });

    testWidgets('an error after the 15 seconds is harmless', (tester) async {
      final save = Completer<void>();
      users.onSave = () => save.future;
      SignUpResult? result;
      signUp(withPhoto: false).then((r) => result = r);
      await tester.pump(const Duration(seconds: 15));
      save.completeError(Exception('late'));
      await tester.pump();
      expect(result, SignUpResult.done);
      expect(state().error, isNull);
    });
  });

  group('photo problems never fail the sign-up', () {
    test('upload fails', () async {
      cloudinary.onUpload = () async => null;
      expect(await signUp(), SignUpResult.doneWithoutPhoto);
      expect(state().error, isNull);
    });

    test('upload or update throws', () async {
      cloudinary.onUpload = () async => throw Exception('upload');
      expect(await signUp(), SignUpResult.doneWithoutPhoto);
      cloudinary.onUpload = () async => 'url';
      users.onPhoto = () async => throw Exception('update');
      expect(await signUp(), SignUpResult.doneWithoutPhoto);
    });

    testWidgets('upload hangs', (tester) async {
      cloudinary.onUpload = () => Completer<String?>().future;
      SignUpResult? result;
      signUp().then((r) => result = r);
      await tester.pump();
      await tester.pump(const Duration(seconds: 30));
      expect(result, SignUpResult.doneWithoutPhoto);
    });

    testWidgets('a pending update counts as saved', (tester) async {
      users.onPhoto = () => Completer<void>().future;
      SignUpResult? result;
      signUp().then((r) => result = r);
      await tester.pump();
      await tester.pump(const Duration(seconds: 15));
      expect(result, SignUpResult.done);
    });
  });

  group('email already in use', () {
    setUp(() => auth.signUpError = 'email-already-in-use');

    test('completes an account without a profile', () async {
      expect(await signUp(), SignUpResult.done);
      expect(_calls, [
        'signUp',
        'signIn',
        'createIfMissing',
        'register',
        'upload',
        'photo u url',
      ]);
      expect(users.profile?.name, 'Sam Doe');
    });

    test('leaves an existing profile alone', () async {
      users.onCreate = () async => false;
      expect(await signUp(), SignUpResult.done);
      expect(_calls, ['signUp', 'signIn', 'createIfMissing']);
      expect(state().loading, isFalse);
    });

    test('wrong password', () async {
      for (final code in ['wrong-password', 'invalid-credential']) {
        _calls.clear();
        auth.signInError = code;
        expect(await signUp(), SignUpResult.failed);
        expect(
          state().error,
          'This email already has an account. Log in instead.',
        );
        expect(_calls, ['signUp', 'signIn']);
      }
    });

    test('another sign-in error is not called a wrong password', () async {
      auth.signInError = 'too-many-requests';
      expect(await signUp(), SignUpResult.failed);
      expect(state().error, isNot(contains('already has an account')));
    });

    testWidgets('no answer about the profile can be retried', (tester) async {
      users.onCreate = () => Completer<bool>().future;
      SignUpResult? result;
      signUp().then((r) => result = r);
      await tester.pump();
      await tester.pump(const Duration(seconds: 15));
      expect(result, SignUpResult.failed);
      expect(state().error, contains("Couldn't connect"));
    });
  });

  test('other sign-up errors do not try to sign in', () async {
    auth.signUpError = 'weak-password';
    expect(await signUp(), SignUpResult.failed);
    expect(_calls, ['signUp']);
  });
}
