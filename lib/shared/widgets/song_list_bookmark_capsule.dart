import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../app/windows/desktop_glass.dart';
import '../../core/platform/windows_desktop.dart';
import 'artwork_image.dart';
import 'beta_glass_controls.dart';
import '../../features/themes/music_typography.dart';

/// One optical capsule with two independent hit targets. Closing never bubbles
/// into locate, and a pending locate leaves the close target usable.
class SongListBookmarkCapsule extends StatelessWidget {
  const SongListBookmarkCapsule({
    required this.title,
    required this.cover,
    required this.locating,
    required this.onLocate,
    required this.onDismiss,
    super.key,
  });
  final String title, cover;
  final bool locating;
  final VoidCallback onLocate, onDismiss;

  static double heightOf(BuildContext context) =>
      52.0 + (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0, 16);

  @override
  Widget build(BuildContext context) {
    final height = heightOf(context);
    final press = locating ? () {} : onLocate;
    final label = '定位上次播放的歌曲：$title';
    const key = ValueKey('song-list-last-played');
    final content = Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: locating
              ? const SizedBox(
                  width: 34,
                  height: 34,
                  child: Center(
                    child: BetaActivityIndicator(independent: true),
                  ),
                )
              : ArtworkImage(
                  key: const ValueKey('song-list-bookmark-cover'),
                  uri: cover,
                  width: 34,
                  height: 34,
                  frameOwner: cover,
                ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '上次播放到这首',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: MusicTypography.smallCaptionSize),
              ),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: MusicTypography.footnoteSize,
                  fontWeight: MusicTypography.bodyWeight,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          key: const ValueKey('song-list-dismiss'),
          tooltip: '关闭上次播放提示',
          onPressed: onDismiss,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          padding: EdgeInsets.zero,
          style: isWindowsDesktop
              ? IconButton.styleFrom(backgroundColor: Colors.transparent)
              : null,
          icon: Icon(CupertinoIcons.xmark, size: isWindowsDesktop ? 11 : 15),
        ),
      ],
    );
    if (isWindowsDesktop) {
      return DesktopGlass.playbackDock(
        key: key,
        radius: height / 2,
        sampleBackdrop: true,
        child: SizedBox(
          height: height,
          child: Semantics(
            button: true,
            label: label,
            child: TextButton(
              onPressed: press,
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                padding: const EdgeInsets.only(left: 8, right: 2),
                shape: const StadiumBorder(),
              ),
              child: content,
            ),
          ),
        ),
      );
    }
    return BetaGlassButton(
      key: key,
      onPressed: press,
      label: label,
      height: height,
      horizontalPadding: 8,
      child: content,
    );
  }
}
