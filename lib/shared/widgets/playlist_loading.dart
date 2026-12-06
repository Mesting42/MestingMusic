import 'package:flutter/material.dart';

import '../../core/platform/windows_desktop.dart';
import 'artwork_loading_motion.dart';
import 'beta_glass_controls.dart';
import 'collection_header_chrome.dart';
import 'collection_play_all_button.dart';
import 'desktop_back_shortcuts.dart';
import 'music_skeleton.dart';
import 'music_skeleton_reveal.dart';

/// Cold playlist requests share one sweep. Keep the loaded list mounted on
/// refresh and pagination, where the caller continues to own its scroll state.
class PlaylistLoading extends StatelessWidget {
  const PlaylistLoading({
    required this.loading,
    required this.child,
    this.rows = 5,
    this.cover = false,
    this.heroHeight,
    this.toolbar,
    this.toolbarPadding = const EdgeInsets.fromLTRB(22, 10, 22, 12),
    this.mastheadToolbarActions = 0,
    this.mastheadActionCapsule = false,
    this.playbackSecondaryCount = 1,
    this.mastheadMetadataLines = 0,
    this.onBack,
    this.onRetry,
    this.loadingLabel = '歌单歌曲',
    super.key,
  });

  final bool loading, cover;
  final int rows;
  final double? heroHeight;
  final bool? toolbar;
  final EdgeInsetsGeometry toolbarPadding;
  final int mastheadToolbarActions;
  final bool mastheadActionCapsule;
  final int playbackSecondaryCount, mastheadMetadataLines;
  final VoidCallback? onBack, onRetry;
  final String loadingLabel;
  final Widget child;

  @override
  Widget build(BuildContext context) => MusicSkeletonReveal(
    loading: loading,
    reveal: true,
    child: loading
        ? ArtworkLoadingScope(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final skeleton = Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (cover)
                      _PlaylistSkeletonHero(
                        minimumHeight: heroHeight ?? 0,
                        // The loaded desktop masthead already defers to shell
                        // navigation. The placeholder follows the same owner.
                        showBack:
                            !(isWindowsDesktop &&
                                DesktopShellBack.isVisibleOf(context)) &&
                            (onBack != null ||
                                Navigator.maybeOf(context)?.canPop() == true),
                        onBack: onBack,
                        toolbarActions: mastheadToolbarActions,
                        actionCapsule: mastheadActionCapsule,
                        metadataLines: mastheadMetadataLines,
                      ),
                    if (toolbar ?? cover)
                      Padding(
                        padding: toolbarPadding,
                        child: _PlaylistSkeletonToolbar(
                          secondaryCount: playbackSecondaryCount,
                        ),
                      ),
                    if (onRetry case final VoidCallback retry)
                      MusicSkeletonLoading(
                        label: loadingLabel,
                        onRetry: retry,
                        child: MusicSkeletonRows(count: rows),
                      )
                    else
                      Semantics(
                        label: '正在加载$loadingLabel',
                        liveRegion: true,
                        child: MusicSkeletonRows(count: rows),
                      ),
                  ],
                );
                return constraints.hasBoundedHeight
                    ? ClipRect(
                        child: SingleChildScrollView(
                          physics: const NeverScrollableScrollPhysics(),
                          child: skeleton,
                        ),
                      )
                    : skeleton;
              },
            ),
          )
        : child,
  );
}

/// Mirror the loaded masthead's real horizontal and vertical breakpoints.
class _PlaylistSkeletonHero extends StatelessWidget {
  const _PlaylistSkeletonHero({
    required this.minimumHeight,
    required this.showBack,
    this.onBack,
    required this.toolbarActions,
    required this.actionCapsule,
    required this.metadataLines,
  });

  final double minimumHeight;
  final bool showBack;
  final VoidCallback? onBack;
  final int toolbarActions;
  final bool actionCapsule;
  final int metadataLines;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    key: const ValueKey('playlist-loading-hero'),
    builder: (context, bounds) {
      final wide = CollectionHeaderMetrics.sideBySide(bounds.maxWidth);
      final coverSize = CollectionHeaderMetrics.artworkSize(bounds.maxWidth);
      final artwork = MusicSkeletonBlock(
        key: const ValueKey('playlist-loading-square-cover'),
        width: coverSize,
        height: coverSize,
        radius: 18,
      );
      final details = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MusicSkeletonBlock(width: 184, height: 23, radius: 5),
          if (metadataLines > 0) ...const [
            SizedBox(height: 7),
            MusicSkeletonBlock(width: 112, height: 15, radius: 5),
          ],
          if (metadataLines > 1) ...const [
            SizedBox(height: 4),
            MusicSkeletonBlock(width: 82, height: 12, radius: 4),
          ],
        ],
      );
      final actionWidth = actionCapsule
          ? CollectionHeaderMetrics.actionWidth * 2
          : CollectionHeaderMetrics.controlHeight * toolbarActions +
                8 * (toolbarActions > 1 ? toolbarActions - 1 : 0);
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: minimumHeight),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            CollectionHeaderMetrics.padding,
            MediaQuery.paddingOf(context).top + 8,
            CollectionHeaderMetrics.padding,
            12,
          ),
          child: Column(
            children: [
              if (showBack || actionWidth > 0)
                SizedBox(
                  height: CollectionHeaderMetrics.controlHeight,
                  child: Row(
                    children: [
                      if (showBack) BetaGlassBackButton(onPressed: onBack),
                      const Spacer(),
                      if (actionWidth > 0)
                        MusicSkeletonBlock(
                          key: const ValueKey(
                            'playlist-loading-action-capsule',
                          ),
                          width: actionWidth,
                          height: CollectionHeaderMetrics.controlHeight,
                          radius: 24,
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              const SizedBox(
                width: double.infinity,
                child: MusicSkeletonBlock(
                  key: ValueKey('playlist-loading-search'),
                  height: CollectionHeaderMetrics.searchHeight,
                  radius: 22,
                ),
              ),
              const SizedBox(height: 18),
              if (wide)
                Row(
                  children: [
                    artwork,
                    const SizedBox(width: 22),
                    Expanded(child: details),
                  ],
                )
              else ...[
                artwork,
                const SizedBox(height: 16),
                details,
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _PlaylistSkeletonToolbar extends StatelessWidget {
  const _PlaylistSkeletonToolbar({required this.secondaryCount});

  final int secondaryCount;

  @override
  Widget build(BuildContext context) => PlaylistToolbarLayout(
    key: const ValueKey('playlist-loading-song-toolbar'),
    primary: const MusicSkeletonBlock(width: 118, height: 46, radius: 23),
    secondary: [
      for (var index = 0; index < secondaryCount; index++)
        const MusicSkeletonBlock(width: 48, height: 48, radius: 24),
    ],
    count: const Align(
      alignment: AlignmentDirectional.centerStart,
      child: MusicSkeletonBlock(width: 84, height: 13, radius: 4),
    ),
  );
}
