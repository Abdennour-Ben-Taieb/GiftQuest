import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/account_deletion_provider.dart';
import '../providers/auth_providers.dart';
import '../widgets/google_sign_in_button.dart';
import '../widgets/sticker.dart';
import 'login_screen.dart';

/// Explains what deleting the account does, then asks for the word DELETE and
/// proof of identity. Can't be left while the deletion runs.
class DeleteAccountScreen extends ConsumerStatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  ConsumerState<DeleteAccountScreen> createState() =>
      _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends ConsumerState<DeleteAccountScreen> {
  static const _word = 'DELETE';

  final _wordController = TextEditingController();
  final _passwordController = TextEditingController();

  // Kept, because the user is gone from Firebase once the login is deleted.
  late final bool _hasPassword = ref.read(authRepositoryProvider).hasPassword;
  late final bool _hasGoogle = ref.read(authRepositoryProvider).hasGoogle;

  @override
  void dispose() {
    _wordController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<bool> Function(AccountDeletionController controller) action,
  ) async {
    FocusScope.of(context).unfocus();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final deleted = await action(ref.read(accountDeletionProvider.notifier));
    if (!deleted || !navigator.mounted) return;
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        const SnackBar(content: Text('Your account has been deleted')),
      );
  }

  void _deleteWithPassword() =>
      _run((c) => c.delete(password: _passwordController.text));

  void _deleteWithGoogle() => _run((c) => c.delete());

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountDeletionProvider);
    final canLeave = state.step == DeletionStep.form;

    return PopScope(
      canPop: canLeave,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Delete account'),
          automaticallyImplyLeading: canLeave,
        ),
        body: SafeArea(
          child: switch (state.step) {
            DeletionStep.form => _buildForm(context, state.error),
            DeletionStep.confirming => const _Progress(
              title: "Confirming it's you…",
            ),
            DeletionStep.deleting => const _Progress(
              title: 'Deleting your account…',
              body: 'This can take a minute. Keep the app open.',
            ),
            DeletionStep.unclear => _Unclear(
              onCheck: () => _run((c) => c.checkAgain()),
            ),
          },
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context, String? error) {
    final scheme = Theme.of(context).colorScheme;
    final body = Theme.of(context).textTheme.bodyLarge;
    final typed = _wordController.text.trim() == _word;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            "This can't be undone",
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          const _Fact(
            icon: Icons.delete_forever_outlined,
            text:
                'Your login, profile, wishes, photos, guesses, wins and share '
                'code are deleted for good.',
          ),
          const _Fact(
            icon: Icons.link_off,
            text:
                "If you're paired, your partner is unlinked. They keep their "
                'own account.',
          ),
          const _Fact(
            icon: Icons.card_giftcard,
            text: 'Gifts already marked as gifted keep that mark.',
          ),
          const SizedBox(height: 12),
          if (error != null) ...[
            StickerCard(
              color: scheme.errorContainer,
              borderColor: scheme.error,
              child: Text(
                error,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            const SizedBox(height: 20),
          ],
          Text('Type $_word to continue', style: body),
          const SizedBox(height: 8),
          TextField(
            controller: _wordController,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(hintText: _word),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 20),
          if (_hasPassword) ...[
            Text("Enter your password to confirm it's you", style: body),
            const SizedBox(height: 8),
            TextField(
              controller: _passwordController,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Password'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 20),
            StickerButton(
              label: 'Delete my account',
              variant: StickerButtonVariant.danger,
              onPressed: typed && _passwordController.text.isNotEmpty
                  ? _deleteWithPassword
                  : null,
            ),
          ],
          if (_hasPassword && _hasGoogle) ...[
            const SizedBox(height: 16),
            Text('or', textAlign: TextAlign.center, style: body),
            const SizedBox(height: 16),
          ],
          if (_hasGoogle) ...[
            Text(
              "Sign in with Google to confirm it's you. Your account is "
              'deleted right after.',
              style: body,
            ),
            const SizedBox(height: 12),
            GoogleSignInButton(
              text: 'Confirm and delete',
              enabled: typed,
              onPressed: _deleteWithGoogle,
            ),
          ],
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.error),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodyLarge),
          ),
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.title, this.body});

  final String title;
  final String? body;

  @override
  Widget build(BuildContext context) {
    return _Message(
      top: const CircularProgressIndicator(),
      title: title,
      body: body,
    );
  }
}

class _Unclear extends StatelessWidget {
  const _Unclear({required this.onCheck});

  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context) {
    return _Message(
      top: Icon(
        Icons.cloud_off_outlined,
        size: 48,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      title: 'Connection lost',
      body:
          'Your account may already be deleted. Check your internet, then '
          'check again.',
      action: StickerButton(
        label: 'Check again',
        expand: false,
        onPressed: onCheck,
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.top,
    required this.title,
    this.body,
    this.action,
  });

  final Widget top;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            top,
            const SizedBox(height: 24),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}
