import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music_platform/platform_profile_provider.dart';
import '../music_platform/presentation/platform_avatar.dart';
import 'kugou_friend_listen_controller.dart';

/// Only the second line observes room membership. Leaving, account changes,
/// and cold recovery immediately return ownership to the original subtitle.
class KugouPairPlaybackStatus extends ConsumerWidget {
  const KugouPairPlaybackStatus({required this.fallback, super.key});

  final Widget fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(kugouFriendListenControllerProvider);
    if (controller == null) return fallback;
    final owner = controller.repository.owner;
    final avatar = ref.watch(platformAccountAvatarProvider(owner.ownerId));
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final peer = controller.peer;
        if (controller.room == null || peer == null) return fallback;
        return Row(
          key: const ValueKey('kugou-pair-playback-status'),
          children: [
            SizedBox(
              width: 26,
              height: 16,
              child: Stack(
                children: [
                  PlatformAvatar(url: avatar, size: 16),
                  Positioned(
                    left: 10,
                    child: PlatformAvatar(url: peer.avatar, size: 16),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                '2人正在一起听',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: .7),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
