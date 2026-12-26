import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chat_message.dart';
import '../models/partner_wish.dart';
import '../providers/guess_chat_providers.dart';
import '../providers/user_providers.dart';
import '../theme.dart';
import '../utils/date_format.dart';
import '../widgets/periodic_rebuild.dart';
import '../widgets/sticker.dart';
import '../widgets/wish_unavailable.dart';
import 'guess_chat_screen.dart';
import 'home_screen.dart';

/// Shows the outcome of a finished guessing game. Deliberately re-derives
/// everything from `guessChatControllerProvider(args)` rather than taking a
/// snapshot of fields as constructor params: when pushed via
/// `pushReplacement` straight off the chat screen it picks up that same
/// (still-alive) controller instance instantly; when opened directly from
/// Home for a won or used-up wish, a fresh instance spins up and its
/// `_load()` re-derives the same state from what the Worker saved — either
/// way the screen ends up with the same data, with no duplicated state.
class RevealScreen extends ConsumerStatefulWidget {
  const RevealScreen({super.key, required this.args, this.wishLabel});

  final GuessChatArgs args;

  /// Header label for the chat, if the wish is played again from here.
  final String? wishLabel;

  @override
  ConsumerState<RevealScreen> createState() => _RevealScreenState();
}

class _RevealScreenState extends ConsumerState<RevealScreen> {
  bool _markingGifted = false;

  Future<void> _markGifted() async {
    setState(() => _markingGifted = true);
    await ref
        .read(guessChatControllerProvider(widget.args).notifier)
        .markGifted();
    if (mounted) setState(() => _markingGifted = false);
  }

  void _playAgain() {
    // The chat shares this controller; start it afresh so it resumes with the
    // new guesses instead of the lost state.
    ref.invalidate(guessChatControllerProvider(widget.args));
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => GuessChatScreen(
          itemId: widget.args.itemId,
          itemOwnerId: widget.args.itemOwnerId,
          wishLabel: widget.wishLabel,
        ),
      ),
    );
  }

  /// Every way back (arrow, "go back", the phone's back gesture) is a normal
  /// pop, which lands on the Home this was opened from. Only when there is
  /// nothing underneath does [PopScope] block it, and a new Home opens.
  void _onPopInvoked(bool didPop, Object? result) {
    if (didPop) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => const HomeScreen(initialTab: HomeScreen.partnerTab),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: ModalRoute.canPopOf(context) ?? false,
      onPopInvokedWithResult: _onPopInvoked,
      child: Scaffold(
        // No bar of its own, so the outcome tint runs behind the arrow.
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          leading: const BackButton(),
          backgroundColor: Colors.transparent,
          scrolledUnderElevation: 0,
        ),
        body: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final state = ref.watch(guessChatControllerProvider(widget.args));
    final details = state.details;

    final loadFailure = state.loadFailure;
    if (loadFailure != null) {
      return SafeArea(
        child: WishUnavailable(
          failure: loadFailure,
          onRetry: () =>
              ref.invalidate(guessChatControllerProvider(widget.args)),
          onBack: () => Navigator.of(context).maybePop(),
        ),
      );
    }

    if (state.wish == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final won = state.gameState == GameState.won;
    final scheme = Theme.of(context).colorScheme;
    final partner =
        ref.watch(userProfileStreamProvider(widget.args.itemOwnerId)).value;
    final partnerName = partner?.nickname.isNotEmpty == true
        ? partner!.nickname
        : (partner?.name.isNotEmpty == true ? partner!.name : 'your partner');

    final tint = won ? AppColors.success : scheme.error;

    return Container(
      // Fill the screen even when the content is narrow or short.
      constraints: const BoxConstraints.expand(),
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment.topCenter,
          radius: 1.2,
          colors: [tint.withValues(alpha: 0.16), scheme.surface],
        ),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            children: [
              StickerOutcomeIcon(
                icon: won ? Icons.card_giftcard_rounded : Icons.sentiment_dissatisfied_rounded,
                tint: tint,
                dashed: !won,
              ),
              const SizedBox(height: 24),
              Text(
                won ? 'you got it!' : 'so close',
                style: Theme.of(context).textTheme.headlineLarge,
              ),
              const SizedBox(height: 8),
              Text(
                won
                    ? _winFlavorText(state.guessCount, partnerName)
                    : _loseFlavorText(state.guessCount),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (!won)
                _Refill(
                  // Still "playing" here means the refill came through
                  // between tapping the row and loading the game.
                  refillAt: state.refillAt,
                  ready: state.gameState == GameState.playing,
                  onPlayAgain: _playAgain,
                ),
              // After a loss nothing about the gift may be shown.
              if (won && details != null) ...[
                const SizedBox(height: 28),
                _ResultCard(details: details),
                const SizedBox(height: 28),
                if (state.gifted)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('🎁', style: TextStyle(fontSize: 18)),
                      const SizedBox(width: 8),
                      Text(
                        'marked as gifted',
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  )
                else
                  StickerButton(
                    label: 'mark as gifted',
                    isLoading: _markingGifted,
                    onPressed: _markingGifted ? null : _markGifted,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _winFlavorText(int guessCount, String partnerName) {
  final guesses = guessCount == 1 ? '1 guess' : '$guessCount guesses';
  return '$guesses. $partnerName is going to be a little annoyed.';
}

String _loseFlavorText(int guessCount) {
  return "Out of guesses after $guessCount tries — it stays a mystery. For now.";
}

/// Counts down to the next guesses, then offers to play on.
class _Refill extends StatelessWidget {
  const _Refill({
    required this.refillAt,
    required this.ready,
    required this.onPlayAgain,
  });

  final DateTime? refillAt;
  final bool ready;
  final VoidCallback onPlayAgain;

  @override
  Widget build(BuildContext context) {
    return PeriodicRebuild(
      builder: (context) {
        final wait = refillAt?.difference(DateTime.now());
        if (ready || (wait != null && wait <= Duration.zero)) {
          return Padding(
            padding: const EdgeInsets.only(top: 28),
            child: StickerButton(label: 'try again', onPressed: onPlayAgain),
          );
        }
        if (wait == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'new guesses in ${formatTimeLeft(wait)}',
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
        );
      },
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.details});

  final WishDetails details;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return StickerCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
              image: (details.photoUrl?.isNotEmpty ?? false)
                  ? DecorationImage(
                      image: NetworkImage(details.photoUrl!),
                      fit: BoxFit.cover,
                    )
                  : null,
            ),
            alignment: Alignment.center,
            child: (details.photoUrl?.isNotEmpty ?? false)
                ? null
                : Icon(Icons.card_giftcard_rounded, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'THE WISH',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  details.title,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (details.hint.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    details.hint,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
