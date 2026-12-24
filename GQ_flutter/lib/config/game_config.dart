/// AI guessing-game tuning — mirrors the Kotlin app's GameConfig object.
class GameConfig {
  GameConfig._();

  /// Guesses per round, for display until the AI Worker reports a count. The
  /// Worker does the counting and has the same number; change both together.
  static const maxGuesses = 5;

  /// Characters per guess; the AI Worker rejects anything longer.
  static const maxGuessLength = 300;
}
