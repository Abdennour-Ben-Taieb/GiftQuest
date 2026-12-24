import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/game_config.dart';
import '../models/chat_message.dart';
import '../models/game_result.dart';
import '../models/gift.dart';
import '../services/ai_game_client.dart';
import 'auth_providers.dart';
import 'gifts_providers.dart';
import 'pairing_providers.dart';

final aiGameClientProvider = Provider<AiGameClient>((ref) {
  return AiGameClient(ref.watch(firebaseAuthProvider));
});

typedef GuessChatArgs = ({String itemId, String itemOwnerId});

/// Why the wish behind a chat/reveal screen couldn't be shown.
enum WishLoadFailure {
  /// Loaded fine, but the wish isn't there (e.g. its owner deleted it).
  notFound,

  /// The wish or its saved result couldn't be fetched; worth retrying.
  unavailable,
}

class GuessChatState {
  const GuessChatState({
    this.messages = const [],
    this.isLoading = true,
    this.gameState = GameState.playing,
    this.guessCount = 0,
    this.item,
    this.resultId,
    this.gifted = false,
    this.loadFailure,
  });

  final List<ChatMessage> messages;
  final bool isLoading;
  final GameState gameState;
  final int guessCount;

  /// The wish being guessed — loaded once at start, kept around so the
  /// reveal screen has the title/hint/photo without a second fetch.
  final Gift? item;

  /// The saved GameResult's doc id, once the game has ended — needed to
  /// call markGifted from the reveal screen.
  final String? resultId;
  final bool gifted;

  /// Set when loading ended without a playable wish; [item] is then null.
  final WishLoadFailure? loadFailure;

  GuessChatState copyWith({
    List<ChatMessage>? messages,
    bool? isLoading,
    GameState? gameState,
    int? guessCount,
    Gift? item,
    String? resultId,
    bool? gifted,
    WishLoadFailure? loadFailure,
  }) {
    return GuessChatState(
      messages: messages ?? this.messages,
      isLoading: isLoading ?? this.isLoading,
      gameState: gameState ?? this.gameState,
      guessCount: guessCount ?? this.guessCount,
      item: item ?? this.item,
      resultId: resultId ?? this.resultId,
      gifted: gifted ?? this.gifted,
      loadFailure: loadFailure ?? this.loadFailure,
    );
  }
}

/// Drives a single guessing session against one of the partner's gifts.
/// Mirrors the Kotlin app's GuessChatViewModel — greeting, guess/hint loop
/// via the AI Worker, and saving the final result. One instance per (itemId,
/// itemOwnerId) chat screen; state resets when the screen is popped
/// (autoDispose) — which can happen during any await below, so each one is
/// followed by a `ref.mounted` check before touching `ref` or `state`.
class GuessChatController extends Notifier<GuessChatState> {
  GuessChatController(this.args);

  final GuessChatArgs args;

  String get _guesserUid =>
      ref.read(firebaseAuthProvider).currentUser?.uid ?? 'anon';

  @override
  GuessChatState build() {
    Future.microtask(_load);
    return const GuessChatState(isLoading: true);
  }

  Future<void> _load() async {
    Gift? item;
    GameResult? existing;
    try {
      final gifts = await ref
          .read(giftsRepositoryProvider)
          .streamGifts(args.itemOwnerId)
          .first;
      if (!ref.mounted) return;
      for (final g in gifts) {
        if (g.id == args.itemId) {
          item = g;
          break;
        }
      }

      if (item == null) {
        state = state.copyWith(
          isLoading: false,
          loadFailure: WishLoadFailure.notFound,
        );
        return;
      }

      existing = await ref
          .read(gameResultsRepositoryProvider)
          .getResultForItem(
            itemOwnerId: args.itemOwnerId,
            itemId: args.itemId,
            guesserUid: _guesserUid,
          );
      if (!ref.mounted) return;
    } catch (e) {
      developer.log('Could not load wish: $e', name: 'GiftQuest');
      if (!ref.mounted) return;
      state = state.copyWith(
        isLoading: false,
        loadFailure: WishLoadFailure.unavailable,
      );
      return;
    }

    // `item` is only published together with the result: the reveal screen
    // renders as soon as it's set, and would show a loss until then.
    if (existing != null) {
      state = state.copyWith(
        item: item,
        isLoading: false,
        gameState: existing.won ? GameState.won : GameState.lost,
        guessCount: existing.guessCount,
        resultId: existing.id,
        gifted: existing.gifted,
      );
      return;
    }
    state = state.copyWith(item: item);

    await _sendGreeting();
  }

  Future<void> _sendGreeting() async {
    state = state.copyWith(isLoading: true);
    String greeting;
    try {
      greeting = await ref.read(aiGameClientProvider).greeting();
    } on AiGameException {
      // The greeting is decoration; a failing AI mustn't hold up the game.
      greeting = _localGreeting;
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      isLoading: false,
      messages: [...state.messages, ChatMessage(sender: Sender.ai, text: greeting)],
    );
  }

  /// Plays one guess. Returns null once it has been answered, or an error
  /// message to show when the AI call failed — in which case the guess was
  /// rolled back and doesn't count.
  Future<String?> sendGuess(String text) async {
    if (state.gameState != GameState.playing || state.isLoading) return null;
    if (state.item == null) return null;

    final beforeThis = state;
    final newGuessCount = state.guessCount + 1;
    state = state.copyWith(
      guessCount: newGuessCount,
      messages: [...state.messages, ChatMessage(sender: Sender.user, text: text)],
      isLoading: true,
    );

    final String reply;
    final bool won;
    try {
      (:reply, :won) = await ref
          .read(aiGameClientProvider)
          .guess(
            ownerUid: args.itemOwnerId,
            itemId: args.itemId,
            message: text,
            history: beforeThis.messages,
          );
    } on AiGameException catch (e) {
      if (!ref.mounted) return null;
      state = beforeThis;
      return e.message;
    }
    if (!ref.mounted) return null;

    state = state.copyWith(
      isLoading: false,
      messages: [...state.messages, ChatMessage(sender: Sender.ai, text: reply)],
    );

    if (won) {
      state = state.copyWith(gameState: GameState.won);
      final resultId = await _saveResult(won: true);
      if (!ref.mounted) return null;
      state = state.copyWith(resultId: resultId);
    } else if (newGuessCount >= GameConfig.maxGuesses) {
      state = state.copyWith(gameState: GameState.lost);
      final resultId = await _saveResult(won: false);
      if (!ref.mounted) return null;
      state = state.copyWith(resultId: resultId);
    }
    return null;
  }

  Future<String?> _saveResult({required bool won}) async {
    try {
      return await ref.read(gameResultsRepositoryProvider).saveGameResult(
            itemId: args.itemId,
            itemOwnerId: args.itemOwnerId,
            guesserUid: _guesserUid,
            guessCount: state.guessCount,
            won: won,
            difficulty: Difficulty.medium.name,
          );
    } catch (_) {
      // Matches the Kotlin app: a failed save shouldn't break the game UI.
      return null;
    }
  }

  /// Called from the reveal screen once the guesser confirms they've
  /// actually received the physical gift.
  Future<void> markGifted() async {
    final resultId = state.resultId;
    if (resultId == null || state.gifted) return;
    try {
      await ref.read(gameResultsRepositoryProvider).markGifted(
            itemOwnerId: args.itemOwnerId,
            resultId: resultId,
          );
      if (!ref.mounted) return;
      state = state.copyWith(gifted: true);
    } catch (_) {
      // Leave gifted unset; the button remains tappable to retry.
    }
  }

  static const _localGreeting =
      "Welcome! There's a secret wish waiting — ask away and take your best guess. 🎁";
}

final guessChatControllerProvider = NotifierProvider.autoDispose
    .family<GuessChatController, GuessChatState, GuessChatArgs>(
      GuessChatController.new,
    );
