import 'package:flutter/material.dart';

/// One overlay for hero cards, cover grids and compact playlist rows.
class PlaylistPlayCountOverlay extends StatelessWidget {
  const PlaylistPlayCountOverlay({
    required this.count,
    required this.child,
    this.compact = false,
    this.smallCover = false,
    super.key,
  });
  final int? count;
  final Widget child;
  final bool compact;

  /// Keeps the full label on a small cover with less text and padding space.
  final bool smallCover;

  @override
  Widget build(BuildContext context) {
    final count = this.count;
    if (count == null || count < 0) return child;
    final amount = count >= 100000000
        ? '${(count / 100000000).toStringAsFixed(1)}亿'
        : count >= 10000
        ? '${(count / 10000).toStringAsFixed(1)}万'
        : '$count';
    final (fontSize, horizontalPadding, verticalPadding) = compact
        ? (9.0, 3.0, 1.0)
        : smallCover
        ? (9.5, 4.0, 2.0)
        : (11.0, 7.0, 4.0);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned(
          top: compact ? 2 : 6,
          left: compact ? 1 : 6,
          right: compact ? 2 : 6,
          child: Align(
            alignment: Alignment.topRight,
            child: IgnorePointer(
              child: Semantics(
                label: '$count 次播放',
                excludeSemantics: true,
                child: DecoratedBox(
                  decoration: const ShapeDecoration(
                    shape: StadiumBorder(),
                    color: Color(0xE02A2A2D),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontalPadding,
                      vertical: verticalPadding,
                    ),
                    child: Text(
                      compact ? amount : '$amount次播放',
                      key: const ValueKey('playlist-play-count'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: compact ? TextScaler.noScaling : null,
                      style: TextStyle(color: Colors.white, fontSize: fontSize),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
