import 'dart:async';
import 'dart:developer' as developer;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'account_writes.dart';

/// What a notification is about: the `type` our Worker sends with it.
enum NotificationType {
  wishAdded,
  guessing;

  static NotificationType? of(RemoteMessage message) =>
      switch (message.data['type']) {
        'wish-added' => wishAdded,
        'guessing' => guessing,
        _ => null,
      };
}

/// Push notifications on this phone. The Worker (`worker/giftquest-ai.js`)
/// sends them to every token in `users/{uid}/devices/{token}`, so this keeps
/// that list right for the account signed in here.
///
/// Android only for now: elsewhere every method does nothing, because iOS
/// first needs an APNs key and the push capability.
class NotificationService {
  NotificationService(this._fs, this._writes);

  final FirebaseFirestore _fs;
  final AccountWrites _writes;

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const _platform = MethodChannel('giftquest/notifications');

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  bool _started = false;
  String? _uid;

  /// The token saved for [_uid], if any.
  String? _token;

  /// The phone's token may still be listed under a previous account, so it
  /// must be deleted before another account can use this phone.
  bool _replaceToken = false;

  /// Registrations run one after another: one that follows the creation of the
  /// profile must not be skipped because an earlier one is still failing.
  Future<void> _registrations = Future.value();

  Future<void>? _deletingToken;
  Future<void>? _unregistering;
  Future<void>? _askingPermission;

  /// Follows the signed-in account; null when signed out.
  void setAccount(String? uid) {
    if (!_supported) return;
    if (!_started) {
      _started = true;
      _messaging.onTokenRefresh.listen(
        (token) => _enqueue(() => _saveToken(token)),
        onError: (Object e) => _log('Token refresh failed', e),
      );
      // Signed out from the start: an earlier sign-out may have failed to
      // delete the token before the app was closed.
      if (uid == null) _replaceToken = true;
    } else if (uid == _uid) {
      return; // includes the sign-out that unregister() already handled
    } else if (_uid != null) {
      _replaceToken = true; // signed out by Firebase, not by the user
    }
    _uid = uid;
    _token = null;
    if (uid == null) {
      _deleteToken().ignore();
    } else {
      registerIfNeeded();
    }
  }

  /// Saves this phone's token unless that's done already. Never throws; call
  /// it again (on resume) to retry after a failure.
  Future<void> registerIfNeeded() => _enqueue(_register);

  Future<void> _enqueue(Future<void> Function() job) =>
      _registrations = _registrations
          .then((_) => job().timeout(const Duration(minutes: 1)))
          .catchError((Object e) => _log('Registration gave up', e));

  Future<void> _register() async {
    if (!_supported || _uid == null || _token != null || _writes.closed) {
      return;
    }
    final uid = _uid;
    try {
      if (_replaceToken) await _deleteToken();
      final token = await _messaging.getToken();
      if (token != null && _uid == uid) await _saveToken(token);
    } catch (e) {
      _log('Registering for notifications failed', e);
    }
  }

  /// Refuses if the profile doesn't exist on the server: the account may have
  /// been deleted from another phone, or while the app was closed.
  Future<void> _saveToken(String token) async {
    final uid = _uid;
    if (uid == null || _replaceToken || token == _token) return;
    final old = _token;
    _token = token;
    try {
      await _writes.run(
        () => _fs.runTransaction((tx) async {
          final profile = await tx.get(_fs.collection('users').doc(uid));
          if (!profile.exists) throw Exception('No profile yet, or any more');
          tx.set(_device(uid, token), {
            'updatedAt': FieldValue.serverTimestamp(),
          });
          if (old != null) tx.delete(_device(uid, old));
        }),
      );
    } catch (e) {
      _log('Saving the notification token failed', e);
      if (_uid == uid && _token == token) _token = null;
    }
  }

  /// Call before signing out of Firebase, while the device document may still
  /// be deleted. Takes 3 seconds at most and never throws. A second call, from
  /// a double tap, waits for the first.
  ///
  /// With [accountDeleted] the device document is already gone, so only the
  /// phone's own token is deleted.
  Future<void> unregister({bool accountDeleted = false}) =>
      _unregistering ??= _unregister(
        accountDeleted,
      ).whenComplete(() => _unregistering = null);

  Future<void> _unregister(bool accountDeleted) async {
    final uid = _uid;
    final token = _token;
    if (!_supported || (uid == null && !accountDeleted)) return;
    _uid = null;
    _token = null;
    _replaceToken = true;
    try {
      await Future.wait([
        if (uid != null && token != null && !accountDeleted)
          _writes.run(() => _device(uid, token).delete()),
        _deleteToken(),
      ]).timeout(const Duration(seconds: 3));
    } catch (e) {
      // If the token survived, registerIfNeeded() deletes it before the next
      // account can use it.
      _log('Notification sign-out incomplete', e);
    }
  }

  /// One deletion at a time, so a slow one can't delete a newer token.
  Future<void> _deleteToken() {
    return _deletingToken ??= _messaging
        .deleteToken()
        .then((_) => _replaceToken = false)
        .whenComplete(() => _deletingToken = null);
  }

  DocumentReference<Map<String, dynamic>> _device(String uid, String token) =>
      _fs.collection('users').doc(uid).collection('devices').doc(token);

  /// Shows Android's permission dialog if it was never shown before. With
  /// [again], also after a refusal: only for when the user asks for
  /// notifications themselves. Never throws.
  Future<void> askPermission({bool again = false}) async {
    if (!_supported) return;
    try {
      // Android refuses a second request while the first is on screen.
      await (_askingPermission ??= _askPermission(
        again,
      ).whenComplete(() => _askingPermission = null));
    } catch (e) {
      _log('Asking for the notification permission failed', e);
    }
  }

  Future<void> _askPermission(bool again) async {
    final status = await _permission();
    if (status == AuthorizationStatus.notDetermined ||
        (again && status == AuthorizationStatus.denied)) {
      await _messaging.requestPermission();
    }
  }

  Future<AuthorizationStatus> _permission() async =>
      (await _messaging.getNotificationSettings()).authorizationStatus;

  /// Whether the user has blocked our notifications in Android. False while
  /// the permission hasn't been asked for yet.
  Future<bool> isBlocked() async {
    if (!_supported) return false;
    try {
      if (await _platform.invokeMethod<bool>('areEnabled') ?? true) {
        return false;
      }
      return await _permission() != AuthorizationStatus.notDetermined;
    } catch (e) {
      _log('Reading the notification settings failed', e);
      return false;
    }
  }

  /// The notification that opened the app from closed, if one did.
  static Future<NotificationType?> launchedBy() async {
    if (!_supported) return null;
    try {
      final message = await FirebaseMessaging.instance
          .getInitialMessage()
          .timeout(const Duration(seconds: 2));
      return message == null ? null : NotificationType.of(message);
    } catch (e) {
      _log('Reading the launch notification failed', e);
      return null;
    }
  }

  /// Notifications arriving while the app is open. Android doesn't show these.
  Stream<RemoteMessage> get received =>
      _supported ? FirebaseMessaging.onMessage : const Stream.empty();

  /// Notifications tapped while the app was in the background.
  Stream<RemoteMessage> get tapped =>
      _supported ? FirebaseMessaging.onMessageOpenedApp : const Stream.empty();

  static void _log(String what, Object error) =>
      developer.log('$what: $error', name: 'GiftQuest');
}
