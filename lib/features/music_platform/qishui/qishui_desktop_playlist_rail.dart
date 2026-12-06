import 'package:flutter/material.dart';

import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/music_skeleton.dart';
import 'qishui_models.dart';

/// Use one horizontal shelf at each window size, including its loading state.
/// Providing all cards keeps the entire returned catalogue reachable.
class QishuiDesktopPlaylistRail extends StatelessWidget {
  const QishuiDesktopPlaylistRail({
    required this.playlists,
    required this.open,
    this.loading = false,
    this.visibleAtWideWidth = 5,
    super.key,
  });

  final List<QishuiPlaylist> playlists;
  final ValueChanged<QishuiPlaylist> open;
  final bool loading;
  final int visibleAtWideWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      const gap = 14.0;
      final visible = (bounds.maxWidth / 155).floor().clamp(
        1,
        visibleAtWideWidth,
      );
      final width = ((bounds.maxWidth - (visible - 1) * gap) / visible).clamp(
        110.0,
        320.0,
      );
      final height = width * .62;
      return SizedBox(
        height: height + 12,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: loading ? visible : playlists.length,
          separatorBuilder: (_, _) => const SizedBox(width: gap),
          itemBuilder: (context, index) {
            if (loading) {
              return Align(
                alignment: Alignment.topCenter,
                child: MusicSkeletonBlock(
                  width: width,
                  height: height,
                  radius: 12,
                ),
              );
            }
            final list = playlists[index];
            return SizedBox(
              width: width,
              height: height,
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  height: height,
                  child: Material(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    clipBehavior: Clip.antiAlias,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      onTap: () => open(list),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ArtworkImage(
                            uri: list.cover,
                            fit: BoxFit.cover,
                            decodeWidth: width,
                          ),
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.center,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, Color(0xE0000000)],
                              ),
                            ),
                          ),
                          Positioned(
                            left: 10,
                            right: 10,
                            bottom: 9,
                            child: Text(
                              list.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    },
  );
}
