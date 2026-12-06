import '../../../shared/widgets/playlist_play_count_badge.dart';
import 'package:flutter/material.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/artwork_image.dart';
import 'qishui_models.dart';

/// Cell height follows the rendered cover width and two scaled text lines.
/// A fixed 245dp row clips tablet covers and wastes narrow-screen space.
class QishuiPlaylistGrid extends StatelessWidget {
  const QishuiPlaylistGrid({
    required this.lists,
    required this.open,
    this.showSongCount = false,
    super.key,
  });
  final List<QishuiPlaylist> lists;
  final bool showSongCount;
  final void Function(QishuiPlaylist list) open;
  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    sliver: SliverLayoutBuilder(
      builder: (context, constraints) {
        final maxTile = showSongCount
            ? 235
            : isWindowsDesktop
            ? 200
            : 240;
        final columns = (constraints.crossAxisExtent / maxTile).ceil().clamp(
          1,
          isWindowsDesktop ? 8 : 6,
        );
        final width =
            (constraints.crossAxisExtent - 16 * (columns - 1)) / columns;
        final style = Theme.of(context).textTheme.titleSmall;
        final textHeight =
            MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 14) *
            (style?.height ?? 1.5);
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent:
                width +
                12 +
                textHeight * 2 +
                8 +
                (showSongCount ? textHeight + 4 : 0),
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
          ),
          itemCount: lists.length,
          itemBuilder: (context, i) {
            final list = lists[i];
            return InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => open(list),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AspectRatio(
                    aspectRatio: 1,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: PlaylistPlayCountOverlay(
                        count: list.playCount,
                        child: ArtworkImage(uri: list.cover, fit: BoxFit.cover),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    list.name,
                    style: style,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (showSongCount)
                    Text(
                      '${list.count} 首',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}
