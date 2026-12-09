import 'package:flutter/material.dart';
import '../data/platform_comments_repository.dart';
import '../../themes/music_theme_tokens.dart';
import 'platform_avatar.dart';
import '../../themes/music_typography.dart';
import 'expandable_comment_body.dart';

/// Comment content has its own presentation component; thread identity and
/// writes remain owned by the page/repository instead of the visual card.
class PlatformCommentCard extends StatelessWidget {
  const PlatformCommentCard({
    required this.comment,
    this.onReply,
    this.onThread,
    this.onDelete,
    this.onReaction,
    this.onHug,
    this.compact = false,
    super.key,
  });
  final PlatformComment comment;
  final VoidCallback? onReply;
  final VoidCallback? onThread;
  final VoidCallback? onDelete;
  final VoidCallback? onReaction;
  final VoidCallback? onHug;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final tokens = context.musicThemeTokens;
    final time = comment.time?.toLocal();
    final date = time == null
        ? ''
        : '${time.year}.${time.month.toString().padLeft(2, '0')}.${time.day.toString().padLeft(2, '0')}';
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 6 : 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PlatformAvatar(url: comment.avatar, size: compact ? 32 : 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        comment.nickname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontSize: MusicTypography.footnoteSize,
                          fontWeight: MusicTypography.bodyWeight,
                        ),
                      ),
                    ),
                    if (comment.isSinger)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Text(
                          '歌手',
                          style: TextStyle(
                            color: tokens.textSecondary,
                            fontSize: MusicTypography.smallCaptionSize,
                          ),
                        ),
                      ),
                    if (date.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: Text(
                          date,
                          style: TextStyle(
                            color: tokens.textSecondary,
                            fontSize: MusicTypography.smallCaptionSize,
                          ),
                        ),
                      ),
                  ],
                ),
                SizedBox(height: compact ? 4 : 9),
                ExpandableCommentBody(
                  key: ValueKey(('comment-body', comment.id)),
                  text: comment.content,
                  style: TextStyle(
                    color: tokens.textPrimary,
                    fontSize: MusicTypography.subheadlineSize,
                    height: 1.55,
                  ),
                ),
                const SizedBox(height: 3),
                TextButtonTheme(
                  // Leave a legible hit target while keeping replies and likes
                  // on one line in the horizontal reading pane.
                  data: compact
                      ? TextButtonThemeData(
                          style: TextButton.styleFrom(
                            textStyle: const TextStyle(
                              fontSize: MusicTypography.captionSize,
                            ),
                            minimumSize: const Size(40, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        )
                      : TextButtonTheme.of(context),
                  child: Wrap(
                    spacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (onReaction == null)
                        Padding(
                          padding: const EdgeInsets.only(right: 9),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.thumb_up_outlined,
                                size: 15,
                                color: tokens.textSecondary,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                '${comment.likes}',
                                style: TextStyle(
                                  color: tokens.textSecondary,
                                  fontSize: MusicTypography.captionSize,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        TextButton.icon(
                          onPressed: onReaction,
                          icon: Icon(
                            comment.liked
                                ? Icons.thumb_up_rounded
                                : Icons.thumb_up_outlined,
                            size: 16,
                          ),
                          label: Text('${comment.likes}'),
                        ),
                      TextButton(onPressed: onReply, child: const Text('回复')),
                      if (onHug != null)
                        TextButton(onPressed: onHug, child: const Text('抱一抱')),
                      if (onThread != null)
                        TextButton.icon(
                          onPressed: onThread,
                          icon: const Icon(
                            Icons.subdirectory_arrow_right_rounded,
                            size: 16,
                          ),
                          label: Text('查看回复（${comment.replies}）'),
                        ),
                      if (onDelete != null)
                        IconButton(
                          tooltip: '删除自己的评论',
                          onPressed: onDelete,
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            color: tokens.textSecondary,
                            size: 19,
                          ),
                        ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: tokens.textPrimary.withValues(alpha: .07),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
