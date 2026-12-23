import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../models/chat_message.dart';

/// Thrown by [GroqApiClient.call] whenever there is no usable AI reply.
/// [message] is written for the user and safe to show as-is.
class GroqApiException implements Exception {
  const GroqApiException(this.message);

  final String message;

  @override
  String toString() => 'GroqApiException: $message';
}

/// Calls the Groq chat-completions API (OpenAI-compatible), mirroring the
/// Kotlin app's GroqApiClient — including its 429 retry/backoff behavior.
class GroqApiClient {
  GroqApiClient._();

  static final Uri _endpoint = Uri.parse(
    'https://api.groq.com/openai/v1/chat/completions',
  );

  static const _rateLimitBackoff = Duration(seconds: 30);

  /// Returns the AI's reply, or throws a [GroqApiException] — error text is
  /// never returned as if the AI had said it.
  ///
  /// [maxRetries] is how many times a rate-limited (429) call is repeated,
  /// each after a 30s wait.
  static Future<String> call({
    required String systemPrompt,
    required List<ChatMessage> history,
    required String userMessage,
    required String model,
    int maxRetries = 2,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (!AppConfig.hasGroqApiKey) {
      throw const GroqApiException(
        "The gift-guessing game isn't configured yet — no Groq API key.",
      );
    }

    final body = jsonEncode({
      'model': model,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        for (final msg in history)
          {
            'role': msg.sender == Sender.user ? 'user' : 'assistant',
            'content': msg.text,
          },
        {'role': 'user', 'content': userMessage},
      ],
      // Reasoning tokens count towards this limit, so it needs headroom well
      // beyond the 1-2 sentence reply.
      'max_completion_tokens': 1024,
      'reasoning_effort': 'low',
      'include_reasoning': false,
      'temperature': 0.8,
    });

    try {
      var response = await _post(body, timeout);
      for (var i = 0; i < maxRetries && response.statusCode == 429; i++) {
        await Future<void>.delayed(_rateLimitBackoff);
        response = await _post(body, timeout);
      }

      if (response.statusCode == 429) {
        throw const GroqApiException(
          'The AI is busy right now. Wait a moment and try again!',
        );
      }
      if (response.statusCode != 200) {
        developer.log(
          'Groq error ${response.statusCode}: ${response.body}',
          name: 'GiftQuest',
        );
        throw GroqApiException(
          'Something went wrong (error ${response.statusCode}). Try again!',
        );
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final content =
          ((data['choices'] as List).first['message']['content'] as String? ??
                  '')
              .trim();
      if (content.isEmpty) {
        throw const GroqApiException("The AI didn't answer. Try again!");
      }
      return content;
    } on GroqApiException {
      rethrow;
    } catch (e) {
      developer.log('Groq exception: $e', name: 'GiftQuest');
      final offline =
          e is SocketException ||
          e is TimeoutException ||
          e is http.ClientException;
      throw GroqApiException(
        offline
            ? "Couldn't connect. Check your internet and try again!"
            : 'Something went wrong. Try again!',
      );
    }
  }

  static Future<http.Response> _post(String body, Duration timeout) {
    return http
        .post(
          _endpoint,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${AppConfig.groqApiKey}',
          },
          body: body,
        )
        .timeout(timeout);
  }
}
