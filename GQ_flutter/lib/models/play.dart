import 'package:cloud_firestore/cloud_firestore.dart';

import '../config/game_config.dart';
import 'chat_message.dart';

/// A guessing game in progress: `users/{guesser}/plays/{ownerUid}_{itemId}`.
/// Only the AI Worker writes it; a win replaces it with a game result.
class Play {
  const Play({
    required this.id,
    required int left,
    required this.refillAt,
    required this.total,
    required this.messages,
  }) : _savedLeft = left;

  static String idFor({required String ownerUid, required String itemId}) =>
      '${ownerUid}_$itemId';

  final String id;
  final int _savedLeft;

  /// When new guesses arrive. Set by the Worker once they've run out.
  final DateTime? refillAt;

  /// Guesses made so far, over all rounds.
  final int total;
  final List<ChatMessage> messages;

  /// Guesses left right now. The Worker only stores a refill with the next
  /// guess, so one that is due has to be counted here.
  int get left {
    final refill = refillAt;
    if (refill == null || refill.isAfter(DateTime.now())) return _savedLeft;
    return _savedLeft < GameConfig.maxGuesses
        ? GameConfig.maxGuesses
        : _savedLeft;
  }

  factory Play.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? {};
    return Play(
      id: doc.id,
      left: (data['left'] as num?)?.toInt() ?? GameConfig.maxGuesses,
      refillAt: (data['refillAt'] as Timestamp?)?.toDate(),
      total: (data['total'] as num?)?.toInt() ?? 0,
      messages: [
        for (final m in data['messages'] as List? ?? const [])
          ChatMessage(
            sender: m['role'] == 'user' ? Sender.user : Sender.ai,
            text: m['text'] as String? ?? '',
          ),
      ],
    );
  }
}
