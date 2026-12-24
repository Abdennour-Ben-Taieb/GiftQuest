import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/pairing_providers.dart';

/// Asks for confirmation, then unlinks. Every unlink button must go through
/// here rather than calling the controller itself.
Future<void> confirmUnlink(BuildContext context, WidgetRef ref) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Unlink partner?'),
      content: const Text(
        "You'll stop seeing each other's wishes. Nothing is deleted: your "
        'wins and guesses come back if you pair again.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(
            'Unlink',
            style: TextStyle(color: Theme.of(dialogContext).colorScheme.error),
          ),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await ref.read(pairingControllerProvider.notifier).unlink();
}
