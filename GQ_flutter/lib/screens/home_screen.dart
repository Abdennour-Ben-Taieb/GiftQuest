import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/game_config.dart';
import '../models/game_result.dart';
import '../models/gift.dart';
import '../models/partner_wish.dart';
import '../models/play.dart';
import '../models/user_profile.dart';
import '../providers/auth_providers.dart';
import '../providers/gifts_providers.dart';
import '../providers/guess_chat_providers.dart';
import '../providers/pairing_providers.dart';
import '../providers/partner_wishes_provider.dart';
import '../providers/plays_providers.dart';
import '../providers/user_providers.dart';
import '../services/ai_game_client.dart';
import '../utils/date_format.dart';
import '../widgets/periodic_rebuild.dart';
import '../widgets/pill_toggle.dart';
import '../widgets/sticker.dart';
import 'add_edit_gift_screen.dart';
import 'edit_profile_screen.dart';
import 'guess_chat_screen.dart';
import 'login_screen.dart';
import 'pairing_screen.dart';
import 'reveal_screen.dart';
import 'settings_screen.dart';

String _displayName(UserProfile? profile, {String fallback = 'your partner'}) {
  if (profile?.nickname.isNotEmpty == true) return profile!.nickname;
  if (profile?.name.isNotEmpty == true) return profile!.name;
  return fallback;
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key, this.initialTab = myWishesTab});

  static const myWishesTab = 0;
  static const partnerTab = 1;

  final int initialTab;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late int _tab = widget.initialTab;

  @override
  void initState() {
    super.initState();
    // Notifications only make sense with a partner, so that's when to ask
    // for them. The service makes sure this happens only once.
    ref.listenManual(
      myProfileStreamProvider.select((profile) {
        final me = profile.value;
        return me != null && me.isLinked && me.notificationsOn;
      }),
      (_, wanted) {
        if (wanted) ref.read(notificationServiceProvider).askPermission();
      },
      fireImmediately: true,
    );
  }

  /// The list stays when a reload fails, so say that it may be out of date.
  void _onPartnerWishes(AsyncValue<List<PartnerWish>> wishes) {
    if (_tab != HomeScreen.partnerTab) return;
    if (wishes.isLoading || !wishes.hasError || !wishes.hasValue) return;
    final error = wishes.error;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            error is AiGameException && error.code == 'slow-down'
                ? error.message
                : "Couldn't refresh the list. Check your connection and try "
                      'again.',
          ),
        ),
      );
  }

  void _openAccountMenu() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Consumer(
              builder: (_, ref, _) {
                final me = ref.watch(myProfileStreamProvider).value;
                return ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Edit profile'),
                  enabled: me != null,
                  onTap: me == null
                      ? null
                      : () {
                          Navigator.of(sheetContext).pop();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => EditProfileScreen(profile: me),
                            ),
                          );
                        },
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Sign out'),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                await ref.read(authRepositoryProvider).signOut();
                if (!mounted) return;
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                  (route) => false,
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(firebaseAuthProvider).currentUser?.uid;
    final myProfileAsync = ref.watch(myProfileStreamProvider);
    final myProfile = myProfileAsync.value;
    final myPhoto = myProfile?.photoUrl;
    final greetingName = _displayName(myProfile, fallback: 'there');
    final partnerUid = myProfile?.linkedWith;
    final partnerProfile = partnerUid == null
        ? null
        : ref.watch(userProfileStreamProvider(partnerUid)).value;
    final partnerName = _displayName(partnerProfile);
    final PartnerWishesKey? wishesKey = uid == null || partnerUid == null
        ? null
        : (uid: uid, partnerUid: partnerUid);
    if (wishesKey != null) {
      // On either tab, so that switching tabs doesn't load the list again.
      ref.listen(
        partnerWishesProvider(wishesKey),
        (_, wishes) => _onPartnerWishes(wishes),
      );
    }

    return Scaffold(
      floatingActionButton: _tab == 0
          ? FloatingActionButton(
              backgroundColor: Theme.of(context).colorScheme.secondary,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AddEditGiftScreen()),
              ),
              child: Icon(
                Icons.add,
                color: Theme.of(context).colorScheme.onSecondary,
              ),
            )
          : null,
      bottomNavigationBar: _BottomNavBar(
        onSettingsTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SettingsScreen()),
        ),
      ),
      body: uid == null
          ? const SizedBox.shrink()
          : SafeArea(
              bottom: false,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'hey,',
                                style: Theme.of(context).textTheme.bodyLarge,
                              ),
                              Text(
                                greetingName,
                                style: Theme.of(context).textTheme.headlineMedium,
                              ),
                            ],
                          ),
                        ),
                        GestureDetector(
                          onTap: _openAccountMenu,
                          child: CircleAvatar(
                            radius: 24,
                            backgroundImage: (myPhoto?.isNotEmpty ?? false)
                                ? NetworkImage(myPhoto!)
                                : null,
                            child: (myPhoto?.isNotEmpty ?? false)
                                ? null
                                : const Icon(Icons.person_outline),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                    child: PillToggle(
                      labels: ['my wishes', partnerName],
                      selectedIndex: _tab,
                      onChanged: (i) => setState(() => _tab = i),
                    ),
                  ),
                  Expanded(
                    child: _tab == 0
                        ? _MyWishesList(uid: uid, partnerName: partnerName)
                        : (wishesKey != null
                              ? _PartnerList(wishesKey: wishesKey)
                              // Until the profile has loaded we don't know
                              // whether there's a partner, so don't offer to
                              // pair yet.
                              : myProfileAsync.hasValue
                              ? const Padding(
                                  padding: EdgeInsets.all(24),
                                  child: SingleChildScrollView(
                                    child: PairingPanel(),
                                  ),
                                )
                              : myProfileAsync.isLoading
                              ? const _SkeletonList()
                              : _ErrorState(
                                  onRetry: () => ref.invalidate(
                                    userProfileStreamProvider(uid),
                                  ),
                                )),
                  ),
                ],
              ),
            ),
    );
  }
}

class _BottomNavBar extends StatelessWidget {
  const _BottomNavBar({required this.onSettingsTap});

  final VoidCallback onSettingsTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        height: 60,
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Row(
          children: [
            Expanded(
              child: _NavItem(
                icon: Icons.home_rounded,
                label: 'Home',
                active: true,
                onTap: () {},
              ),
            ),
            Expanded(
              child: _NavItem(
                icon: Icons.settings_outlined,
                label: 'Settings',
                active: false,
                onTap: onSettingsTap,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = active ? scheme.secondary : scheme.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: color),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: color, fontSize: 11)),
          const SizedBox(height: 4),
          Container(
            width: 20,
            height: 2.5,
            decoration: BoxDecoration(
              color: active ? scheme.secondary : Colors.transparent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }
}

class _MyWishesList extends ConsumerWidget {
  const _MyWishesList({required this.uid, required this.partnerName});

  final String uid;
  final String partnerName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final giftsAsync = ref.watch(giftsStreamProvider(uid));
    final resultsAsync = ref.watch(myOwnGameResultsProvider);

    if (giftsAsync.isLoading || resultsAsync.isLoading) {
      return const _SkeletonList();
    }
    if (giftsAsync.hasError || resultsAsync.hasError) {
      return _ErrorState(
        onRetry: () {
          ref.invalidate(giftsStreamProvider(uid));
          ref.invalidate(myOwnGameResultsProvider);
        },
      );
    }

    final gifts = giftsAsync.value ?? const <Gift>[];
    final results = resultsAsync.value ?? const <GameResult>[];
    // The owner must not find out that a wish was played, so only "gifted"
    // is passed on to the rows.
    final giftedIds = {
      for (final r in results)
        if (r.gifted) r.itemId,
    };

    if (gifts.isEmpty) {
      return _EmptyState(
        headline: 'nothing hidden yet',
        body: 'Add a wish and $partnerName will have to guess their way to it.',
        actionLabel: 'add first wish',
        onAction: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const AddEditGiftScreen()),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
      itemCount: gifts.length,
      separatorBuilder: (_, _) => const SizedBox(height: 4),
      itemBuilder: (context, index) {
        final gift = gifts[index];
        return _MyWishRow(gift: gift, gifted: giftedIds.contains(gift.id));
      },
    );
  }
}

class _MyWishRow extends StatelessWidget {
  const _MyWishRow({required this.gift, required this.gifted});

  final Gift gift;
  final bool gifted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ownerLocked = gift.isLocked;

    late final String status;
    late final IconData icon;
    late final Color iconColor;

    if (ownerLocked) {
      status = gift.visibility == GiftVisibility.onDate && gift.unlockAt != null
          ? 'unlocks ${formatShortDate(gift.unlockAt!)}'
          : 'locked';
      icon = Icons.lock_outline;
      iconColor = scheme.onSurfaceVariant;
    } else if (gifted) {
      status = 'gifted';
      icon = Icons.card_giftcard;
      iconColor = scheme.secondary;
    } else {
      status = 'hidden';
      icon = Icons.visibility_off_outlined;
      iconColor = scheme.onSurfaceVariant;
    }

    return _WishRow(
      faded: ownerLocked,
      leading: _ThumbnailSquare(photoUrl: gift.photoUrl),
      title: gift.title,
      subtitle: status,
      trailing: Icon(icon, color: iconColor),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => AddEditGiftScreen(existing: gift)),
      ),
    );
  }
}

class _PartnerList extends ConsumerWidget {
  const _PartnerList({required this.wishesKey});

  final PartnerWishesKey wishesKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final partnerUid = wishesKey.partnerUid;
    final wishesAsync = ref.watch(partnerWishesProvider(wishesKey));
    final resultsAsync = ref.watch(gameResultsForOwnerProvider(partnerUid));
    final playsAsync = ref.watch(myPlaysProvider);
    final partnerProfile = ref.watch(userProfileStreamProvider(partnerUid)).value;
    final partnerName = _displayName(partnerProfile);

    // Unlike the others, a list that has loaded once stays while it reloads.
    final wishes = wishesAsync.value;
    if ((wishes == null && wishesAsync.isLoading) ||
        resultsAsync.isLoading ||
        playsAsync.isLoading) {
      return const _SkeletonList();
    }
    if (wishes == null || resultsAsync.hasError || playsAsync.hasError) {
      return _ErrorState(
        onRetry: () {
          ref.invalidate(partnerWishesProvider(wishesKey));
          ref.invalidate(gameResultsForOwnerProvider(partnerUid));
          ref.invalidate(myPlaysProvider);
        },
      );
    }

    final results = resultsAsync.value ?? const <GameResult>[];
    final wonIds = {
      for (final r in results)
        if (r.won) r.itemId,
    };
    final playById = {
      for (final p in playsAsync.value ?? const <Play>[]) p.id: p,
    };

    return RefreshIndicator(
      onRefresh: () async {
        try {
          ref.invalidate(partnerWishesProvider(wishesKey));
          await ref.read(partnerWishesProvider(wishesKey).future);
        } catch (_) {
          // Home shows the snackbar.
        }
      },
      child: wishes.isEmpty
          ? CustomScrollView(
              // Scrollable, so it can be pulled too.
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyState(
                    headline: 'nothing to guess yet',
                    body: "$partnerName hasn't hidden any wishes yet.",
                  ),
                ),
              ],
            )
          : PeriodicRebuild(
              builder: (_) => ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                itemCount: wishes.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (context, index) {
                  final wish = wishes[index];
                  return _PartnerWishRow(
                    wish: wish,
                    partnerUid: partnerUid,
                    won: wish.details != null || wonIds.contains(wish.itemId),
                    play: playById[Play.idFor(
                      ownerUid: partnerUid,
                      itemId: wish.itemId,
                    )],
                    wishNumber: index + 1,
                  );
                },
              ),
            ),
    );
  }
}

class _PartnerWishRow extends StatelessWidget {
  const _PartnerWishRow({
    required this.wish,
    required this.partnerUid,
    required this.won,
    required this.play,
    required this.wishNumber,
  });

  final PartnerWish wish;
  final String partnerUid;
  final bool won;

  /// The game in progress, or null if there is none.
  final Play? play;
  final int wishNumber;

  GuessChatArgs get _args => (itemId: wish.itemId, itemOwnerId: partnerUid);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final anonymizedTitle = 'wish #$wishNumber';

    if (wish.isLocked) {
      final unlockAt = wish.unlockAt;
      final label = unlockAt != null
          ? 'unlocks ${formatShortDate(unlockAt)}'
          : 'locked';
      return _WishRow(
        faded: true,
        leading: _IconSquare(icon: Icons.lock_outline, color: scheme.onSurfaceVariant),
        title: anonymizedTitle,
        subtitle: label,
        trailing: null,
        onTap: () => ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Not unlocked yet')),
        ),
      );
    }

    if (won) {
      return _WishRow(
        leading: _IconSquare(icon: Icons.check_circle, color: scheme.secondary),
        // Just won: the name comes with the reload that is under way.
        title: wish.details?.title ?? anonymizedTitle,
        subtitle: 'you got this one',
        trailing: Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
        onTap: () => _openReveal(context, anonymizedTitle),
      );
    }

    final left = play?.left ?? GameConfig.maxGuesses;
    if (left <= 0) {
      final refillAt = play?.refillAt;
      return _WishRow(
        leading: _IconSquare(
          icon: Icons.sentiment_dissatisfied_outlined,
          color: scheme.error,
        ),
        // Not won, so still a mystery: never show its real name.
        title: anonymizedTitle,
        subtitle: refillAt == null
            ? 'out of guesses'
            : 'new guesses in ${formatTimeLeft(refillAt.difference(DateTime.now()), short: true)}',
        trailing: Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
        onTap: () => _openReveal(context, anonymizedTitle),
      );
    }

    return _WishRow(
      leading: _IconSquare(icon: Icons.help_outline, color: scheme.secondary),
      title: anonymizedTitle,
      subtitle: left == 1 ? '1 guess left' : '$left guesses left',
      trailing: Icon(Icons.chat_bubble_outline, color: scheme.onSurfaceVariant),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => GuessChatScreen(
            itemId: wish.itemId,
            itemOwnerId: partnerUid,
            wishLabel: anonymizedTitle,
          ),
        ),
      ),
    );
  }

  void _openReveal(BuildContext context, String wishLabel) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RevealScreen(args: _args, wishLabel: wishLabel),
      ),
    );
  }
}

class _WishRow extends StatelessWidget {
  const _WishRow({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
    this.faded = false,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback onTap;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedOpacity(
      opacity: faded ? 0.5 : 1,
      duration: const Duration(milliseconds: 150),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}

class _ThumbnailSquare extends StatelessWidget {
  const _ThumbnailSquare({required this.photoUrl});

  final String? photoUrl;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasPhoto = photoUrl?.isNotEmpty ?? false;
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
        image: hasPhoto
            ? DecorationImage(image: NetworkImage(photoUrl!), fit: BoxFit.cover)
            : null,
      ),
      alignment: Alignment.center,
      child: hasPhoto
          ? null
          : Icon(Icons.card_giftcard_rounded, color: scheme.onSurfaceVariant, size: 20),
    );
  }
}

class _IconSquare extends StatelessWidget {
  const _IconSquare({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(icon, color: color, size: 20),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return _EmptyState(
      icon: Icons.cloud_off_outlined,
      headline: "couldn't load wishes",
      body: 'Check your connection and try again.',
      actionLabel: 'try again',
      onAction: onRetry,
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    this.icon = Icons.card_giftcard_outlined,
    required this.headline,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String headline;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: scheme.outlineVariant, width: 2),
              ),
              child: Icon(
                icon,
                size: 36,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              headline,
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
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 20),
              StickerButton(label: actionLabel!, onPressed: onAction, expand: false),
            ],
          ],
        ),
      ),
    );
  }
}

class _SkeletonList extends StatefulWidget {
  const _SkeletonList();

  @override
  State<_SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<_SkeletonList>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FadeTransition(
      opacity: _controller.drive(Tween(begin: 0.4, end: 1)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Column(
          children: [
            for (var i = 0; i < 3; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            height: 14,
                            width: 140,
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            height: 10,
                            width: 90,
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Text('• • •', style: TextStyle(color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}
