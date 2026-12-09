import 'package:flutter/material.dart';

import 'player_content_transition.dart';

/// The tabs sit outside the scrolling pane so every view has a visible exit.
class PlayerLandscapeTabs extends StatelessWidget {
  const PlayerLandscapeTabs({
    required this.surface,
    required this.onQueue,
    required this.onLyrics,
    required this.onComments,
    required this.foreground,
    super.key,
  });

  final PlayerSurface surface;
  final VoidCallback onQueue, onLyrics, onComments;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Row(
    key: const ValueKey('landscape-player-tabs'),
    children: [
      _tab(PlayerSurface.queue, '待播', '显示待播', Icons.queue_music, onQueue),
      _tab(PlayerSurface.lyrics, '歌词', '显示歌词', Icons.lyrics_outlined, onLyrics),
      _tab(
        PlayerSurface.comments,
        '评论',
        '显示评论',
        Icons.chat_bubble_outline_rounded,
        onComments,
      ),
    ],
  );

  Widget _tab(
    PlayerSurface destination,
    String label,
    String tooltip,
    IconData icon,
    VoidCallback onPressed,
  ) {
    final selected = surface == destination;
    return Expanded(
      child: Semantics(
        selected: selected,
        child: Tooltip(
          message: tooltip,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 44,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 17,
                        color: foreground.withValues(alpha: selected ? 1 : .68),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        label,
                        style: TextStyle(
                          color: foreground.withValues(
                            alpha: selected ? 1 : .68,
                          ),
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    width: 19,
                    height: 2,
                    child: ColoredBox(
                      color: selected ? foreground : Colors.transparent,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
