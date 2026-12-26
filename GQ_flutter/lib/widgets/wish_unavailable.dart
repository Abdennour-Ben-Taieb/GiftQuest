import 'package:flutter/material.dart';

import '../providers/guess_chat_providers.dart';
import 'sticker.dart';

/// Full-body message for the chat and reveal screens when their wish can't
/// be shown. Retry is only offered when it could help.
class WishUnavailable extends StatelessWidget {
  const WishUnavailable({
    super.key,
    required this.failure,
    required this.onRetry,
    required this.onBack,
  });

  final WishLoadFailure failure;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, title, body) = switch (failure) {
      WishLoadFailure.notFound => (
        Icons.search_off_rounded,
        'wish not found',
        'It may have been deleted.',
      ),
      WishLoadFailure.locked => (
        Icons.lock_outline,
        'not unlocked yet',
        "This wish can't be guessed for now.",
      ),
      WishLoadFailure.unavailable => (
        Icons.cloud_off_outlined,
        "couldn't load this wish",
        'Check your connection and try again.',
      ),
    };

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 48,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            if (failure == WishLoadFailure.unavailable) ...[
              StickerButton(
                label: 'try again',
                onPressed: onRetry,
                expand: false,
              ),
              const SizedBox(height: 12),
            ],
            StickerButton(
              label: 'go back',
              onPressed: onBack,
              variant: StickerButtonVariant.outline,
              expand: false,
            ),
          ],
        ),
      ),
    );
  }
}
