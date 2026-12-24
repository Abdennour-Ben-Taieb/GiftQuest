/// In-memory only during a guessing game — never written to Firestore.
/// Only the final GameResult is persisted once a game ends.
enum Sender { user, ai }

class ChatMessage {
  final Sender sender;
  final String text;

  const ChatMessage({required this.sender, required this.text});
}

/// `lost` covers the only way a game now ends unsuccessfully: guesses run
/// out. There's no manual "give up" — every message sent is a guess.
enum GameState { playing, won, lost, alreadyPlayed }

enum Difficulty {
  easy('Easy 🟢'),
  medium('Medium 🟡'),
  hard('Hard 🔴');

  final String label;
  const Difficulty(this.label);
}
