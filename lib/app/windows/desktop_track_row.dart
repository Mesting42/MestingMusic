import 'package:flutter/material.dart';

import '../../features/themes/desktop_music_typography.dart';
import '../../shared/models/track.dart';
import '../../shared/utils/duration_format.dart';
import '../../shared/widgets/track_artwork.dart';

/// Aligns music metadata across desktop catalogue rows. Feature callers own
/// playback and the actions available to the active account.
class DesktopTrackRow extends StatelessWidget {
  const DesktopTrackRow({
    required this.track,
    required this.onPlay,
    required this.trailing,
    this.onSecondaryTap,
    super.key,
  });

  final Track track;
  final VoidCallback onPlay;
  final VoidCallback? onSecondaryTap;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final title = DesktopMusicTypography.trackTitle.copyWith(
      color: theme.colorScheme.onSurface,
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final columns = bounds.maxWidth >= 620;
        return InkWell(
          onTap: onPlay,
          onSecondaryTap: onSecondaryTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 5),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: TrackArtwork(track: track, width: 38, height: 38),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: title,
                      ),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DesktopMusicTypography.metadata.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (columns) ...[
                  const SizedBox(width: 18),
                  Expanded(
                    flex: 2,
                    child: Text(
                      track.album,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DesktopMusicTypography.detail.copyWith(
                        color: muted,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 72,
                    child: Text(
                      track.duration > Duration.zero
                          ? formatDuration(track.duration)
                          : '—',
                      textAlign: TextAlign.end,
                      style: DesktopMusicTypography.duration.copyWith(
                        color: muted,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 16),
                SizedBox(width: 40, child: Center(child: trailing)),
              ],
            ),
          ),
        );
      },
    );
  }
}
