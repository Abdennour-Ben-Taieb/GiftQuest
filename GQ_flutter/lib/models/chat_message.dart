enum Sender { user, ai }

class ChatMessage {
  final Sender sender;
  final String text;

  const ChatMessage({required this.sender, required this.text});
}

/// `lost` means out of guesses for now: it can be played again after the
/// refill.
enum GameState { playing, won, lost }
