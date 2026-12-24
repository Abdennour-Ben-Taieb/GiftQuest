import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../models/chat_message.dart';

/// Thrown by [AiGameClient] whenever there is no usable AI reply. [message]
/// is written for the user and safe to show as-is.
class AiGameException implements Exception {
  AiGameException(this.code) : message = _messageFor(code);

  /// An error code from the Worker, or one of the client's own: `offline`,
  /// `timeout`, `unknown`.
  final String code;
  final String message;

  static String _messageFor(String code) => switch (code) {
    'offline' => "Couldn't connect. Check your internet and try again!",
    'timeout' => 'The AI took too long to answer. Try again!',
    'signed-out' => "You're signed out. Log in and try again.",
    'slow-down' => "You're quick! Wait a minute, then try again.",
    'ai-busy' => 'The AI is busy right now. Wait a moment and try again!',
    'ai' => "The AI didn't answer. Try again!",
    'too-long' => 'That guess is too long. Try a shorter one!',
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

/// Talks to our Cloudflare Worker (`worker/giftquest-ai.js`), which holds the
/// AI key, reads the wish, builds the prompts and decides who won. Every
/// failure is thrown as an [AiGameException].
class AiGameClient {
  AiGameClient(this._auth);

  final FirebaseAuth _auth;

  static final Uri _endpoint = Uri.parse(AppConfig.aiWorkerUrl);

  Future<String> greeting() async {
    final data = await _send({
      'type': 'greeting',
    }, timeout: const Duration(seconds: 8));
    return data.reply;
  }

  /// [history] is the conversation before [message], oldest first.
  Future<({String reply, bool won})> guess({
    required String ownerUid,
    required String itemId,
    required String message,
    required List<ChatMessage> history,
  }) {
    return _send({
      'type': 'guess',
      'ownerUid': ownerUid,
      'itemId': itemId,
      'message': message,
      'history': [
        for (final m in history)
          {'role': m.sender == Sender.user ? 'user' : 'ai', 'text': m.text},
      ],
    }, timeout: const Duration(seconds: 35));
  }

  /// [timeout] covers the whole exchange, including fetching the ID token.
  Future<({String reply, bool won})> _send(
    Map<String, Object> body, {
    required Duration timeout,
  }) async {
    try {
      return await _exchange(jsonEncode(body)).timeout(timeout);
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

  Future<({String reply, bool won})> _exchange(String body) async {
    var response = await _post(body);
    if (response.statusCode == 401) {
      response = await _post(body, refreshToken: true);
    }

    // Decoded by hand: `response.body` falls back to Latin-1 when a response
    // doesn't name its charset, which would garble accents and emoji.
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode != 200) throw AiGameException(_errorCode(text));

    final data = jsonDecode(text) as Map<String, dynamic>;
    return (reply: data['reply'] as String, won: data['won'] as bool);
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
  static String _errorCode(String text) {
    try {
      if (jsonDecode(text) case {'error': final String code}) return code;
    } on FormatException {
      // fall through
    }
    return 'unknown';
  }
}
