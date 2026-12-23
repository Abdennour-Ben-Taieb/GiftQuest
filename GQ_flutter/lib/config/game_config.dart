/// AI guessing-game tuning — mirrors the Kotlin app's GameConfig object.
class GameConfig {
  GameConfig._();

  /// Lightweight model — used only for the greeting (fast).
  static const modelGreeting = 'openai/gpt-oss-20b';

  /// Smart model — used for the actual guessing game.
  static const modelGame = 'openai/gpt-oss-120b';

  /// Guesses allowed per wish before the reveal auto-triggers as a loss.
  /// Tweakable per the UI spec's "capped, 5 by default" resolution.
  static const maxGuesses = 5;
}
