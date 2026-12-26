import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../models/partner_wish.dart';

/// Thrown by [AiGameClient] whenever there is no usable AI reply. [message]
/// is written for the user and safe to show as-is.
class AiGameException implements Exception {
  AiGameException(this.code, {this.refillAt}) : message = _messageFor(code);

  /// An error code from the Worker, or one of the client's own: `offline`,
  /// `timeout`, `unknown`.
  final String code;
  final String message;

  /// Only with `no-guesses`: when new guesses arrive.
  final DateTime? refillAt;

  static String _messageFor(String code) => switch (code) {
    'offline' => "Couldn't connect. Check your internet and try again!",
    'timeout' => 'The AI took too long to answer. Try again!',
    'signed-out' => "You're signed out. Log in and try again.",
    'slow-down' => "You're quick! Wait a minute, then try again.",
    'ai-busy' => 'The AI is busy right now. Wait a moment and try again!',
    'ai' => "The AI didn't answer. Try again!",
    'too-long' => 'That guess is too long. Try a shorter one!',
    'no-guesses' => "You're out of guesses for now.",
    'already-won' => 'You already got this one!',
    'try-again' => "That guess didn't go through. Try again!",
    'locked' => "This wish isn't unlocked yet.",
    'not-found' => 'This wish no longer exists.',
    'not-allowed' => "You can't play this wish. Are you still paired?",
    'no-key' => "The guessing game isn't set up yet.",
    'database' ||
    'login-check' => 'The game is having trouble right now. Try again soon!',
    // bad-request, method, internal, unknown and any code added later.
    _ => 'Something went wrong. Try again!',
  };

  @override
  String toString() => 'AiGameException($code)';
}

/// The Worker's answer to one guess. [guessCount] is the total over all
/// rounds, [refillAt] is set when [left] is 0, [resultId] and [details] when
/// [won].
typedef GuessOutcome = ({
  String reply,
  bool won,
  int left,
  DateTime? refillAt,
  int guessCount,
  String? resultId,
  WishDetails? details,
});

/// Talks to our Cloudflare Worker (`worker/giftquest-ai.js`), which holds the
/// AI key, runs the game, counts the guesses and saves the result. Every
/// failure is thrown as an [AiGameException].
class AiGameClient {
  AiGameClient(this._auth);

  final FirebaseAuth _auth;

  static final Uri _endpoint = Uri.parse(AppConfig.aiWorkerUrl);

  Future<String> greeting() {
    return _send(
      {'type': 'greeting'},
      parse: (data) => data['reply'] as String,
      timeout: const Duration(seconds: 8),
    );
  }

  Future<GuessOutcome> guess({
    required String ownerUid,
    required String itemId,
    required String message,
  }) {
    return _send(
      {
        'type': 'guess',
        'ownerUid': ownerUid,
        'itemId': itemId,
        'message': message,
      },
      parse: (data) => (
        reply: data['reply'] as String,
        won: data['won'] as bool,
        left: data['left'] as int,
        refillAt: _parseDate(data['refillAt']),
        guessCount: data['guessCount'] as int,
        resultId: data['resultId'] as String?,
        details: switch (data['wish']) {
          final Map<String, dynamic> wish => WishDetails.fromJson(wish),
          _ => null,
        },
      ),
      timeout: const Duration(seconds: 35),
    );
  }

  /// The partner's wishes, in their order, with the answers only for the ones
  /// already won. `not-allowed` when the accounts aren't paired.
  Future<({String ownerUid, List<PartnerWish> wishes})> partnerWishes() {
    return _send(
      {'type': 'wishes'},
      parse: (data) => (
        ownerUid: data['ownerUid'] as String,
        wishes: [
          for (final wish in data['wishes'] as List)
            PartnerWish.fromJson(wish as Map<String, dynamic>),
        ],
      ),
      timeout: const Duration(seconds: 20),
    );
  }

  /// Lets the Worker tell the partner about a wish they can now guess. The
  /// Worker decides whether to send anything. Never throws: the wish is
  /// already saved, and the notification is only a bonus.
  Future<void> wishAdded(String itemId) async {
    try {
      await _send(
        {'type': 'wish-added', 'itemId': itemId},
        parse: (_) {},
        timeout: const Duration(seconds: 20),
      );
    } on AiGameException {
      // Already logged by _send.
    }
  }

  /// Deletes the signed-in account and everything in it, for good. Needs a
  /// sign-in from the last 5 minutes. `timeout`, `offline` and `unknown` don't
  /// say whether it happened.
  Future<void> deleteAccount() {
    return _send(
      {'type': 'delete-account'},
      parse: (data) {
        if (data['deleted'] != true) throw AiGameException('unknown');
      },
      timeout: const Duration(seconds: 60),
    );
  }

  /// [timeout] covers the whole exchange, including fetching the ID token.
  Future<T> _send<T>(
    Map<String, Object> body, {
    required T Function(Map<String, dynamic> data) parse,
    required Duration timeout,
  }) async {
    try {
      return parse(await _exchange(jsonEncode(body)).timeout(timeout));
    } catch (e) {
      developer.log('AI call failed: $e', name: 'GiftQuest');
      throw switch (e) {
        AiGameException() => e,
        TimeoutException() => AiGameException('timeout'),
        SocketException() || http.ClientException() => AiGameException(
          'offline',
        ),
        FirebaseAuthException(code: 'network-request-failed') =>
          AiGameException('offline'),
        FirebaseAuthException() => AiGameException('signed-out'),
        _ => AiGameException('unknown'),
      };
    }
  }

  Future<Map<String, dynamic>> _exchange(String body) async {
    var response = await _post(body);
    if (response.statusCode == 401) {
      response = await _post(body, refreshToken: true);
    }

    // Decoded by hand: `response.body` falls back to Latin-1 when a response
    // doesn't name its charset, which would garble accents and emoji.
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode != 200) throw _errorFrom(text);
    return jsonDecode(text) as Map<String, dynamic>;
  }

  Future<http.Response> _post(String body, {bool refreshToken = false}) async {
    final token = await _auth.currentUser?.getIdToken(refreshToken);
    if (token == null) throw AiGameException('signed-out');
    return http.post(
      _endpoint,
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'Authorization': 'Bearer $token',
      },
      body: body,
    );
  }

  /// Cloudflare's own error pages aren't JSON, so don't assume a code.
  static AiGameException _errorFrom(String text) {
    try {
      final data = jsonDecode(text);
      if (data case {'error': final String code}) {
        return AiGameException(code, refillAt: _parseDate(data['refillAt']));
      }
    } on FormatException {
      // fall through
    }
    return AiGameException('unknown');
  }

  static DateTime? _parseDate(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;
}
