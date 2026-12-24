import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/game_config.dart';
import '../models/chat_message.dart';
import '../models/game_result.dart';
import '../models/gift.dart';
import '../models/play.dart';
import '../services/ai_game_client.dart';
import 'auth_providers.dart';
import 'gifts_providers.dart';
import 'pairing_providers.dart';
import 'plays_providers.dart';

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
    this.left = GameConfig.maxGuesses,
    this.refillAt,
    this.guessCount = 0,
    this.item,
    this.resultId,
    this.gifted = false,
    this.loadFailure,
  });

  final List<ChatMessage> messages;
  final bool isLoading;
  final GameState gameState;

  /// Guesses left, as last reported by the Worker — never counted here.
  final int left;

  /// When new guesses arrive; only set once the game is lost.
  final DateTime? refillAt;

  /// Guesses made so far, over all rounds.
  final int guessCount;

  /// The wish being guessed — loaded once at start, kept around so the
  /// reveal screen has the title/hint/photo without a second fetch.
  final Gift? item;

  /// The GameResult's doc id, once the wish has been won — needed to call
  /// markGifted from the reveal screen.
  final String? resultId;
  final bool gifted;

  /// Set when loading ended without a playable wish; [item] is then null.
  final WishLoadFailure? loadFailure;

  GuessChatState copyWith({
    List<ChatMessage>? messages,
    bool? isLoading,
    GameState? gameState,
    int? left,
    DateTime? refillAt,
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
      left: left ?? this.left,
      refillAt: refillAt ?? this.refillAt,
      guessCount: guessCount ?? this.guessCount,
      item: item ?? this.item,
      resultId: resultId ?? this.resultId,
      gifted: gifted ?? this.gifted,
      loadFailure: loadFailure ?? this.loadFailure,
    );
  }
}

typedef _Progress = ({GameResult? win, Play? play});

/// Drives a single guessing session against one of the partner's gifts.
/// The AI Worker runs the game: it counts the guesses and saves the progress
/// and the result, so this only resumes, displays and forwards guesses. One
/// instance per (itemId, itemOwnerId) chat screen, dropped when the screen is
/// popped (autoDispose) — which can happen during any await below, so each one is
/// followed by a `ref.mounted` check before touching `ref` or `state`.
class GuessChatController extends Notifier<GuessChatState> {
  GuessChatController(this.args);

  final GuessChatArgs args;

  @override
  GuessChatState build() {
    Future.microtask(_load);
    return const GuessChatState(isLoading: true);
  }

  Future<void> _load() async {
    Gift? item;
    _Progress progress;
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

      progress = await _fetchProgress();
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

    // `item` is only published together with the progress: the reveal screen
    // renders as soon as it's set, and would show a loss until then.
    state = _resume(state.copyWith(item: item), progress);
    if (state.gameState == GameState.playing && state.messages.isEmpty) {
      await _sendGreeting();
    }
  }

  Future<_Progress> _fetchProgress() async {
    final uid = ref.read(firebaseAuthProvider).currentUser?.uid;
    if (uid == null) throw StateError('Signed out');
    final (win, play) = await (
      ref
          .read(gameResultsRepositoryProvider)
          .getWin(
            itemOwnerId: args.itemOwnerId,
            itemId: args.itemId,
            guesserUid: uid,
          ),
      ref
          .read(playsRepositoryProvider)
          .getPlay(
            guesserUid: uid,
            ownerUid: args.itemOwnerId,
            itemId: args.itemId,
          ),
    ).wait;
    return (win: win, play: play);
  }

  /// [base] brought up to date with what the Worker has saved.
  GuessChatState _resume(GuessChatState base, _Progress progress) {
    final (:win, :play) = progress;
    if (win != null) {
      return base.copyWith(
        isLoading: false,
        gameState: GameState.won,
        guessCount: win.guessCount,
        resultId: win.id,
        gifted: win.gifted,
      );
    }
    if (play == null) return base.copyWith(isLoading: false);

    final left = play.left;
    return base.copyWith(
      isLoading: false,
      gameState: left > 0 ? GameState.playing : GameState.lost,
      left: left,
      refillAt: left > 0 ? null : play.refillAt,
      guessCount: play.total,
      messages: play.messages,
    );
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

  /// Plays one guess. Returns null once it has been dealt with, or an error
  /// message to show when it didn't count and can be sent again.
  Future<String?> sendGuess(String text) async {
    if (state.gameState != GameState.playing || state.isLoading) return null;
    if (state.item == null) return null;

    final beforeThis = state;
    state = state.copyWith(
      messages: [...state.messages, ChatMessage(sender: Sender.user, text: text)],
      isLoading: true,
    );

    final GuessOutcome outcome;
    try {
      outcome = await ref
          .read(aiGameClientProvider)
          .guess(
            ownerUid: args.itemOwnerId,
            itemId: args.itemId,
            message: text,
          );
    } on AiGameException catch (e) {
      if (!ref.mounted) return null;
      if (e.code == 'no-guesses') {
        state = beforeThis.copyWith(
          gameState: GameState.lost,
          left: 0,
          refillAt: e.refillAt,
        );
        return null;
      }
      final caughtUp =
          _mayHaveMoved.contains(e.code) && await _catchUp(beforeThis, text);
      if (caughtUp || !ref.mounted) return null;
      if (state.isLoading) state = beforeThis;
      return e.message;
    }
    if (!ref.mounted) return null;

    state = state.copyWith(
      isLoading: false,
      messages: [
        ...state.messages,
        ChatMessage(sender: Sender.ai, text: outcome.reply),
      ],
      gameState: outcome.won
          ? GameState.won
          : outcome.left > 0
          ? GameState.playing
          : GameState.lost,
      left: outcome.left,
      refillAt: outcome.refillAt,
      guessCount: outcome.guessCount,
      resultId: outcome.resultId,
    );
    return null;
  }

  /// Errors after which the saved game may be ahead of ours: the Worker says
  /// so, or it may have saved the guess without its answer reaching us.
  static const _mayHaveMoved = {
    'already-won',
    'try-again',
    'timeout',
    'offline',
    'database',
    'unknown',
  };

  /// Reloads the saved game after a failed guess. Returns whether the guess
  /// turned out to be dealt with, so it must not be offered for resending.
  Future<bool> _catchUp(GuessChatState beforeThis, String text) async {
    final _Progress progress;
    try {
      // Offline, Firestore itself would take ~10s to give up.
      progress = await _fetchProgress().timeout(const Duration(seconds: 4));
    } catch (e) {
      developer.log('Could not reload the game: $e', name: 'GiftQuest');
      return false;
    }
    if (!ref.mounted) return false;

    final (:win, :play) = progress;
    if (win == null && (play?.total ?? 0) <= beforeThis.guessCount) {
      return false;
    }
    state = _resume(beforeThis, progress);
    if (state.gameState != GameState.playing) return true;
    final lastGuess = state.messages.lastWhere(
      (m) => m.sender == Sender.user,
      orElse: () => const ChatMessage(sender: Sender.user, text: ''),
    );
    return lastGuess.text == text;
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
