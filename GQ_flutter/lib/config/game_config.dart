/// AI guessing-game tuning — mirrors the Kotlin app's GameConfig object.
class GameConfig {
  GameConfig._();

  /// Guesses allowed per wish before the reveal auto-triggers as a loss.
  /// Tweakable per the UI spec's "capped, 5 by default" resolution.
  static const maxGuesses = 5;

  /// Characters per guess; the AI Worker rejects anything longer.
  static const maxGuessLength = 300;
}
