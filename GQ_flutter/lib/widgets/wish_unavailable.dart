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
    final notFound = failure == WishLoadFailure.notFound;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              notFound ? Icons.search_off_rounded : Icons.cloud_off_outlined,
              size: 48,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 20),
            Text(
              notFound ? 'wish not found' : "couldn't load this wish",
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              notFound
                  ? 'It may have been deleted.'
                  : 'Check your connection and try again.',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            if (!notFound) ...[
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
