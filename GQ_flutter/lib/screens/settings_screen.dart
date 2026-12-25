import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_providers.dart';
import '../providers/notification_providers.dart';
import '../providers/user_providers.dart';
import '../widgets/unlink_dialog.dart';
import 'delete_account_screen.dart';
import 'login_screen.dart';
import 'pairing_screen.dart';

/// Dense bordered-row list per the CDS convention ("bordered rows, not
/// rounded-rect cards"). Privacy is a stub with nothing behind it yet.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    await ref.read(authRepositoryProvider).signOut();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final myProfile = ref.watch(myProfileStreamProvider).value;
    final isLinked = myProfile?.isLinked ?? false;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          _SectionLabel('ACCOUNT'),
          _SettingsRow(
            icon: Icons.person_outline,
            title: myProfile?.name.isNotEmpty == true
                ? myProfile!.name
                : 'Account',
            subtitle: myProfile?.email,
          ),
          _SectionLabel('PREFERENCES'),
          const _NotificationsRow(),
          const _SettingsRow(
            icon: Icons.privacy_tip_outlined,
            title: 'Privacy',
            subtitle: 'Coming soon',
          ),
          _SectionLabel('PARTNER'),
          if (isLinked)
            _SettingsRow(
              icon: Icons.link_off,
              title: 'Unlink partner',
              titleColor: scheme.error,
              onTap: () => confirmUnlink(context, ref),
            )
          else
            _SettingsRow(
              icon: Icons.favorite_outline,
              title: 'Link with partner',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const PairingScreen()),
              ),
            ),
          _SectionLabel('SESSION'),
          _SettingsRow(
            icon: Icons.logout,
            title: 'Log out',
            onTap: () => _signOut(context, ref),
          ),
          _SettingsRow(
            icon: Icons.delete_forever_outlined,
            title: 'Delete account',
            titleColor: scheme.error,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DeleteAccountScreen()),
            ),
          ),
        ],
      ),
    );
  }
}

class _NotificationsRow extends ConsumerStatefulWidget {
  const _NotificationsRow();

  @override
  ConsumerState<_NotificationsRow> createState() => _NotificationsRowState();
}

class _NotificationsRowState extends ConsumerState<_NotificationsRow> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The user may be coming back from the phone's settings.
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(notificationsBlockedProvider),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _set(String uid, bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    final users = ref.read(userRepositoryProvider);
    if (on) _askPermission();
    try {
      // Offline this waits for the connection, but the switch moves at once:
      // the profile stream includes writes that are still on their way.
      await users.setNotificationsOn(uid, on);
    } catch (e) {
      developer.log('Saving notificationsOn failed: $e', name: 'GiftQuest');
      if (!messenger.mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't save that. Try again.")),
      );
    }
  }

  /// The user is asking for notifications, so an earlier refusal doesn't
  /// count here.
  Future<void> _askPermission() async {
    await ref.read(notificationServiceProvider).askPermission(again: true);
    if (mounted) ref.invalidate(notificationsBlockedProvider);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final me = ref.watch(myProfileStreamProvider).value;
    final blocked = ref.watch(notificationsBlockedProvider).value ?? false;

    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SwitchListTile(
        secondary: Icon(
          Icons.notifications_outlined,
          color: scheme.onSurfaceVariant,
        ),
        title: Text('Notifications', style: TextStyle(color: scheme.onSurface)),
        subtitle: Text(
          blocked
              ? "Android is blocking them. Allow GiftQuest in your phone's "
                    'notification settings.'
              : 'New wishes and guesses',
        ),
        value: me?.notificationsOn ?? true,
        onChanged: me == null ? null : (on) => _set(me.uid, on),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          letterSpacing: 1.5,
        ),
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.titleColor,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? titleColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: ListTile(
        leading: Icon(icon, color: titleColor ?? scheme.onSurfaceVariant),
        title: Text(
          title,
          style: TextStyle(color: titleColor ?? scheme.onSurface),
        ),
        subtitle: (subtitle?.isNotEmpty ?? false) ? Text(subtitle!) : null,
        trailing: onTap != null
            ? Icon(Icons.chevron_right, color: scheme.onSurfaceVariant)
            : null,
        onTap: onTap,
      ),
    );
  }
}
