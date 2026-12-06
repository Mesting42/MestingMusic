import 'package:flutter/material.dart';

import '../../shared/widgets/artwork_image.dart';
import '../kugou_together/kugou_friend_listen_repository.dart';
import '../music_platform/presentation/platform_avatar.dart';

/// Presentation consumes accepted invitation metadata. Account validation and
/// joining stay with the notification coordinator that owns the room lifetime.
class KugouInvitationDialog extends StatelessWidget {
  const KugouInvitationDialog({
    required this.invitation,
    required this.title,
    required this.onLater,
    required this.onJoin,
    super.key,
  });

  final KugouFriendInvitation invitation;
  final String title;
  final VoidCallback onLater, onJoin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Row(
        children: [
          PlatformAvatar(url: invitation.inviter.avatar, size: 48),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
          ),
        ],
      ),
      content: invitation.song.isEmpty
          ? null
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: invitation.cover.isEmpty
                            ? SizedBox.square(
                                dimension: 64,
                                child: Icon(
                                  Icons.music_note_rounded,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              )
                            : ArtworkImage(
                                uri: invitation.cover,
                                width: 64,
                                height: 64,
                              ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              invitation.song,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                            if (invitation.artist.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                invitation.artist,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      actions: [
        TextButton(onPressed: onLater, child: const Text('稍后')),
        FilledButton(onPressed: onJoin, child: const Text('加入')),
      ],
    );
  }
}
