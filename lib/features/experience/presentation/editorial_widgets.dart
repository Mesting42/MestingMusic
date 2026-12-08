import '../../library/library_providers.dart';
import '../../themes/theme_pack/bikini_scene.dart';
import '../../themes/theme_pack/bikini_heading.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import '../../music_platform/presentation/platform_avatar.dart';
import '../../music_platform/presentation/song_actions_sheet.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import '../../downloads/downloaded_track_subtitle.dart';
import '../../themes/beta_appearance.dart';
import '../../../shared/widgets/music_list_footer.dart';
import '../../../shared/widgets/artwork_scroll_frontier.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import '../../../shared/widgets/playlist_play_count_badge.dart';
import 'package:flutter/material.dart';
import '../../music_platform/guest_platform.dart';
import '../../music_platform/presentation/platform_login_options_page.dart';
import '../../../core/audio/playback_mode.dart';
import 'cold_start_greeting.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../player/presentation/beta_playback_actions.dart';
import '../../queue/kugou_queue_history.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/models/track.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/utils/duration_format.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/artwork_loading_motion.dart';
import '../../music_platform/presentation/platform_display_snapshots.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../library/presentation/favorite_toggle_button.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../music_platform/platform_profile_provider.dart';
import '../../music_platform/presentation/rhythm_platform_avatar.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import '../../themes/music_theme_tokens.dart';
import '../../../shared/widgets/song_list_tools.dart';
import '../../themes/desktop_music_typography.dart';
import '../../themes/music_typography.dart';

/// THESIS: Cover art leads a personal listening space with editorial pacing.
/// OWN-WORLD: Large Chinese system type, generous space, theme-aware neutrals,
/// photographic covers, and liquid glass confined to floating controls.
/// STORY: Discover a track, play it, and keep it in the active account's library.
/// FIRST VIEWPORT: Large title/avatar, a horizontal cover-led feature, then a
/// smaller recent shelf; persistent playback and four destinations float below.
/// FORM: User-pinned Apple Music references; seed=user-pinned-beta5.
/// FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, and DESIGN.md

const editorialBottomClearance = 210.0;

/// Shared page rhythm, not a second router or an alternate account model.
class EditorialScroll extends StatelessWidget {
  const EditorialScroll({
    required this.children,
    this.onRefresh,
    this.scene,
    this.discovery = false,
    this.cacheExtent,
    this.controller,
    this.includeTopInset = true,
    this.footer = const MusicListEnd(label: '已到底'),
    super.key,
  });
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final BikiniScene? scene;
  final bool discovery, includeTopInset;
  final double? cacheExtent;
  final ScrollController? controller;
  final Widget footer;

  /// Box sections must share a lazy delegate. One SliverToBoxAdapter per shelf
  /// still lays out every shelf to discover its extent, mounting offscreen
  /// provider subscriptions and image requests during the first frame. Keep
  /// genuine sliver sections in order, and lazily build each intervening run
  /// of ordinary boxes using the viewport's bounded cache extent.
  Iterable<Widget> _slivers(Iterable<Widget> content) sync* {
    var boxes = <Widget>[];
    for (final child in [...content, footer]) {
      if (child is EditorialSliver) {
        if (boxes.isNotEmpty) {
          yield SliverList.list(children: boxes);
          boxes = <Widget>[];
        }
        yield child;
      } else {
        boxes.add(child);
      }
    }
    if (boxes.isNotEmpty) yield SliverList.list(children: boxes);
  }

  @override
  Widget build(BuildContext context) {
    final scene = this.scene;
    final themed =
        scene != null && children.isNotEmpty && BikiniHeading.enabled(context);
    final scroll = CustomScrollView(
      controller: controller,
      // The discovery route can mount several shelves at once during a tab
      // transition. Keep its lookahead smaller than a whole additional card.
      cacheExtent: cacheExtent ?? (discovery ? 120 : null),
      physics: const ArtworkFrontierPhysics(
        parent: AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      ),
      slivers: [
        if (themed)
          SliverToBoxAdapter(
            child: BikiniHeading(scene: scene, child: children.first),
          ),
        SliverPadding(
          padding: EdgeInsets.only(
            top: themed || !includeTopInset
                ? 0
                : MediaQuery.paddingOf(context).top + 14,
            bottom: BetaContentInsets.musicBottomOf(
              context,
              editorialBottomClearance,
            ),
          ),
          sliver: SliverMainAxisGroup(
            slivers: _slivers(
              themed ? children.skip(1) : children,
            ).toList(growable: false),
          ),
        ),
      ],
    );
    final content = onRefresh == null
        ? scroll
        : MusicRefreshIndicator(onRefresh: onRefresh!, child: scroll);
    return ArtworkLoadingScope(
      revealArtwork: discovery,
      child: controller == null && SongListTools.contains(context)
          ? content
          : SongListTools(viewportController: controller, child: content),
    );
  }
}

/// A lazy section embedded in the common editorial scroll, without a nested
/// shrink-wrapped list that lays out the entire collection on first entry.
class EditorialSliver extends StatelessWidget {
  const EditorialSliver({required this.sliver, super.key});
  final Widget sliver;
  @override
  Widget build(BuildContext context) => sliver;
}

class EditorialHeader extends ConsumerWidget {
  const EditorialHeader(
    this.title, {
    this.back = false,
    this.trailing,
    super.key,
  });
  final String title;
  final bool back;
  final Widget? trailing;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(platformAccountProvider).value;
    final profileState = platform == null
        ? null
        : ref.watch(platformProfileProvider);
    // Riverpod can retain previous data during a new account's asynchronous
    // read. Only a completed profile may update this account's avatar slot.
    final profile = profileState?.isLoading == false
        ? profileState?.value
        : null;
    var avatarUrl = (profile?.avatarUrl ?? '').trim();
    if (avatarUrl.isEmpty) avatarUrl = (platform?.avatarUrl ?? '').trim();
    if (platform != null) {
      final snapshots = ref.read(platformDisplaySnapshotsProvider);
      final owner = platformDisplayOwner(platform);
      if (avatarUrl.isNotEmpty) {
        snapshots.remember(owner, 'personal-avatar', avatarUrl, [avatarUrl]);
      } else {
        // A loading profile response can have no URL while the same account
        // still owns a previously displayed portrait. Reuse that exact URL.
        avatarUrl = snapshots.read<String>(owner, 'personal-avatar') ?? '';
      }
    }
    final homeGreeting = !back && (title == '首页' || title == '发现');
    final heading = isWindowsDesktop
        ? DesktopMusicTypography.pageTitle
        : const TextStyle(
            fontSize: MusicTypography.largeTitleSize,
            fontWeight: MusicTypography.titleWeight,
            letterSpacing: -.9,
            height: 1.2,
          );
    final titleLabel = Text(
      title,
      style: heading.copyWith(color: context.musicThemeTokens.textPrimary),
    );
    return Padding(
      padding: isWindowsDesktop
          ? const EdgeInsets.fromLTRB(28, 20, 24, 24)
          : const EdgeInsets.fromLTRB(22, 8, 18, 24),
      child: Row(
        children: [
          if (back)
            BetaGlassBackButton(
              onPressed: () => context.canPop()
                  ? context.pop()
                  : context.go('/music/library'),
            ),
          if (back) const SizedBox(width: 16),
          Expanded(
            child: Row(
              children: [
                // Keep 首页 on one line at large text sizes; the ephemeral
                // greeting takes only the remaining width and truncates its name.
                if (homeGreeting && !isWindowsDesktop)
                  titleLabel
                else
                  Flexible(child: titleLabel),
                if (homeGreeting) const Flexible(child: ColdStartGreeting()),
              ],
            ),
          ),
          if (!back &&
              (title == '发现' || title == '功能') &&
              ref.watch(activeGuestPlatformProvider) != null)
            IconButton(
              tooltip: '切换音乐平台',
              onPressed: () => openMusicPlatformSwitch(context),
              icon: const Icon(Icons.swap_horiz_rounded),
            ),
          trailing ??
              IconButton(
                tooltip: '我的账号',
                onPressed: () => context.go('/profile'),
                icon: (title == '发现' || title == '功能')
                    ? RhythmPlatformAvatar(
                        personal: true,
                        url: avatarUrl,
                        owner: platform?.ownerId,
                        size: 42,
                      )
                    : PlatformAvatar(
                        personal: true,
                        url: avatarUrl,
                        owner: platform?.ownerId,
                        size: 42,
                      ),
              ),
        ],
      ),
    );
  }
}

class EditorialSection extends StatelessWidget {
  const EditorialSection(
    this.title, {
    this.onTap,
    this.decoration,
    this.actionLabel = '查看全部',
    this.fontWeight,
    super.key,
  });
  final String title;
  final VoidCallback? onTap;
  final Widget? decoration;
  final String actionLabel;
  final FontWeight? fontWeight;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 28, 16, 14),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style:
                (isWindowsDesktop
                        ? DesktopMusicTypography.sectionTitle
                        : const TextStyle(
                            fontSize: MusicTypography.sectionTitleSize,
                            fontWeight: MusicTypography.titleWeight,
                            letterSpacing: -.4,
                          ))
                    .copyWith(
                      color: context.musicThemeTokens.textPrimary,
                      fontWeight: fontWeight,
                    ),
          ),
        ),
        if (decoration != null) ...[decoration!, const SizedBox(width: 6)],
        if (onTap != null)
          IconButton(
            tooltip: actionLabel,
            onPressed: onTap,
            icon: Icon(
              Icons.chevron_right_rounded,
              color: context.musicThemeTokens.textSecondary,
            ),
          ),
      ],
    ),
  );
}

class EditorialCover extends StatelessWidget {
  const EditorialCover({
    required this.cover,
    this.track,
    this.coverBuilder,
    required this.title,
    this.subtitle = '',
    this.width = 158,
    this.feature = false,
    this.height,
    this.rank,
    this.coverAction,
    this.playCount,
    required this.onTap,
    super.key,
  });
  final String cover;
  final Track? track;
  final Widget Function(double width, double height)? coverBuilder;
  final String title;
  final String subtitle;
  final double width;
  final bool feature;
  final double? height;
  final int? rank;

  /// A separate overlay target leaves the cover's navigation tap unchanged.
  final Widget? coverAction;
  final int? playCount;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Semantics(
      button: true,
      label: '$title，$subtitle',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(feature ? 22 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(feature ? 22 : 12),
              child: PlaylistPlayCountOverlay(
                count: playCount,
                child: Stack(
                  children: [
                    if (coverBuilder != null)
                      coverBuilder!(
                        width,
                        height ?? width * (feature ? 1.13 : 1),
                      )
                    else if (track != null)
                      TrackArtwork(
                        track: track!,
                        width: width,
                        height: height ?? width * (feature ? 1.13 : 1),
                      )
                    else
                      ArtworkImage(
                        uri: cover,
                        retryOnNetworkError: true,
                        persistentNetworkCacheKey: 'editorial-cover:$cover',
                        width: width,
                        height: height ?? width * (feature ? 1.13 : 1),
                        fit: BoxFit.cover,
                      ),
                    if (feature)
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: .82),
                              ],
                              stops: const [.4, 1],
                            ),
                          ),
                        ),
                      ),
                    if (rank != null)
                      Positioned(
                        top: 14,
                        left: 18,
                        child: Text(
                          '$rank',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 56,
                            height: 1,
                            fontWeight: MusicTypography.titleWeight,
                            shadows: [
                              Shadow(color: Colors.black45, blurRadius: 12),
                            ],
                          ),
                        ),
                      ),
                    if (feature)
                      Positioned(
                        left: width < 220 ? 12 : 18,
                        right: coverAction == null
                            ? 12
                            : width < 220
                            ? 54
                            : 66,
                        bottom: width < 220 ? 12 : 18,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Color(0xE6FFFFFF),
                                fontSize: width < 220
                                    ? 11
                                    : MusicTypography.footnoteSize,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: isWindowsDesktop
                                    ? FontWeight.w700
                                    : MusicTypography.titleWeight,
                                fontSize: width < 220
                                    ? 18
                                    : MusicTypography.sectionTitleSize,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (coverAction != null)
                      Positioned(right: 8, bottom: 8, child: coverAction!),
                  ],
                ),
              ),
            ),
            if (!feature) ...[
              const SizedBox(height: 9),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style:
                    (isWindowsDesktop
                            ? DesktopMusicTypography.trackTitle
                            : const TextStyle(
                                fontSize: MusicTypography.subheadlineSize,
                                fontWeight: MusicTypography.bodyWeight,
                              ))
                        .copyWith(color: context.musicThemeTokens.textPrimary),
              ),
              if (subtitle.isNotEmpty)
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.musicThemeTokens.textSecondary,
                    fontSize: isWindowsDesktop
                        ? DesktopMusicTypography.metadata.fontSize
                        : MusicTypography.captionSize,
                    height: 1.6,
                  ),
                ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Height is owned by the shelf so covers never lay out unbounded in a list.
class EditorialShelf extends StatelessWidget {
  const EditorialShelf({
    required this.children,
    this.height = 224,
    this.padding = const EdgeInsets.symmetric(horizontal: 22),
    super.key,
  });

  /// Rows already own the same page insets as New Songs; their shelf must not
  /// apply a second inset. Cover shelves retain the existing default.
  final EdgeInsetsGeometry padding;
  final List<Widget> children;
  final double height;
  @override
  Widget build(BuildContext context) => SizedBox(
    height:
        height +
        (MediaQuery.textScalerOf(context).scale(36) - 36).clamp(0.0, 100.0),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: padding,
      itemCount: children.length,
      separatorBuilder: (_, _) => const SizedBox(width: 14),
      itemBuilder: (_, index) => children[index],
    ),
  );
}

class EditorialTrackRow extends ConsumerWidget {
  const EditorialTrackRow({
    required this.track,
    required this.contextTracks,
    this.rank,
    this.favorites = false,
    this.onPlay,
    this.compactDesktop = false,
    this.desktopTrailing,
    this.showDesktopAlbum = true,
    this.menuActions = const [],
    super.key,
  });
  final VoidCallback? onPlay;
  final Track track;
  final List<Track> contextTracks;
  final int? rank;
  final bool favorites;
  final bool compactDesktop;
  final Widget? desktopTrailing;
  final bool showDesktopAlbum;
  final List<SongMenuExtraAction> menuActions;

  // The title and artist are each one line. Use the 52 dp cover and vertical
  // padding as the row's extent only where the standard text layout fits.
  // Large type and custom leading continue to use natural row measurement.
  static double? fixedExtentOf(BuildContext context) {
    if (isWindowsDesktop) return null;
    final style = DefaultTextStyle.of(context).style;
    final scale = MediaQuery.textScalerOf(context);
    final textHeight =
        scale.scale(MusicTypography.calloutSize) +
        scale.scale(MusicTypography.footnoteSize);
    return textHeight * (style.height ?? 1.45) + 4 <= 52 &&
            MediaQuery.boldTextOf(context) == false
        ? 70
        : null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final desktop = isWindowsDesktop;
    final compact = desktop && compactDesktop;
    final columns =
        desktop && !compact && MediaQuery.sizeOf(context).width >= 660;
    final cover = compact
        ? 34.0
        : desktop
        ? 38.0
        : 52.0;
    final tokens = context.musicThemeTokens;
    final titleStyle = desktop
        ? DesktopMusicTypography.trackTitle
        : const TextStyle(
            fontSize: MusicTypography.calloutSize,
            fontWeight: MusicTypography.bodyWeight,
          );
    final subtitleStyle = desktop
        ? DesktopMusicTypography.metadata
        : const TextStyle(fontSize: MusicTypography.footnoteSize);
    void showActions() => showSongActions(
      context,
      ref,
      track,
      favorites: favorites,
      extras: menuActions,
    );
    return SongListEntry(
      track: track,
      tracks: contextTracks,
      child: InkWell(
        onLongPress: showActions,
        onSecondaryTap: desktop ? showActions : null,
        onTap: () async {
          if (onPlay != null) {
            SongListTools.remember(context, track);
            onPlay!();
          } else {
            final played = await playBetaSelection(context, ref, track);
            if (played && context.mounted) {
              SongListTools.remember(context, track);
            }
          }
        },
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            compact ? 12 : 22,
            desktop ? 4 : 9,
            compact ? 4 : 14,
            desktop ? 4 : 9,
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: TrackArtwork(track: track, width: cover, height: cover),
              ),
              if (rank != null)
                SizedBox(
                  width: 28,
                  child: Text(
                    '$rank',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: context.musicThemeTokens.textSecondary,
                      fontWeight: MusicTypography.titleWeight,
                    ),
                  ),
                ),
              if (rank == null) SizedBox(width: compact ? 8 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyle.copyWith(color: tokens.textPrimary),
                    ),
                    SizedBox(height: desktop ? 1 : 4),
                    DownloadedTrackSubtitle(
                      track: track,
                      style: subtitleStyle.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (columns && showDesktopAlbum) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    track.album,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DesktopMusicTypography.detail.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ],
              if (columns || desktopTrailing != null) ...[
                SizedBox(
                  width: 58,
                  child: Text(
                    track.duration > Duration.zero
                        ? formatDuration(track.duration)
                        : '',
                    textAlign: TextAlign.right,
                    style: DesktopMusicTypography.duration.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
              ],
              if (desktop) ?desktopTrailing,
              FavoriteToggleButton(track: track, compact: true),
              SongActionsButton(
                track: track,
                favorites: favorites,
                extras: menuActions,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> playEditorialTrack(
  BuildContext context,
  WidgetRef ref,
  Track track,
  List<Track> tracks,
) async {
  try {
    await playBetaSelection(context, ref, track);
  } catch (error) {
    if (context.mounted) showPlatformFailure(context, error);
  }
}

class EditorialEmpty extends StatelessWidget {
  const EditorialEmpty(this.message, {this.onRetry, super.key});
  final String message;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      children: [
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: context.musicThemeTokens.textSecondary,
            height: 1.6,
          ),
        ),
        if (onRetry != null)
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('重新加载'),
          ),
      ],
    ),
  );
}

/// A common collection introduction keeps cloud, public and local playlists
/// visually related without moving their ownership or mutation rules into UI.
class EditorialCollectionHero extends ConsumerWidget {
  const EditorialCollectionHero({
    required this.cover,
    required this.tracks,
    this.description = '',
    this.compact = false,
    this.total,
    this.playLeading = false,
    this.loadComplete,
    this.collection,
    super.key,
  });
  final bool compact;
  final bool playLeading;
  final String cover;
  final String description;
  final List<Track> tracks;
  final int? total;
  final Future<List<Track>> Function()? loadComplete;
  final KugouQueueCollection? collection;

  Future<void> _play(
    BuildContext context,
    WidgetRef ref, [
    PlaybackOrder? order,
  ]) async {
    try {
      final repository = ref.read(libraryRepositoryProvider);
      final all = loadComplete == null ? tracks : await loadComplete!();
      if (!context.mounted ||
          !identical(repository, ref.read(libraryRepositoryProvider))) {
        return;
      }
      if (context.mounted && all.isNotEmpty) {
        final first = all[order?.startIndex(all.length) ?? 0];
        final played = await playBetaSelection(
          context,
          ref,
          first,
          playAll: all,
          playbackOrder: order,
          resetSingleRepeat: true,
          collection: collection,
        );
        if (played &&
            context.mounted &&
            identical(repository, ref.read(libraryRepositoryProvider))) {
          SongListTools.remember(context, first);
        }
      }
    } catch (failure) {
      if (context.mounted) showPlatformFailure(context, failure);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 16, 22, 26),
    child: Column(
      children: [
        if (!compact)
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: cover.isEmpty && tracks.isNotEmpty
                ? TrackArtwork(track: tracks.first, width: 210, height: 210)
                : ArtworkImage(uri: cover, width: 210, height: 210),
          ),
        if (!compact) const SizedBox(height: 18),
        if (!compact && description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              description,
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context.musicThemeTokens.textSecondary,
                height: 1.6,
              ),
            ),
          ),
        if (!compact)
          Text(
            '${total ?? tracks.length} 首歌曲',
            style: TextStyle(color: context.musicThemeTokens.textSecondary),
          ),
        const SizedBox(height: 14),
        Align(
          alignment: compact ? Alignment.centerLeft : Alignment.center,
          child: compact
              ? PlaylistSongToolbar(
                  playLeading: playLeading,
                  total: total ?? tracks.length,
                  onPlayWithOrder: tracks.isEmpty
                      ? null
                      : (order) => _play(context, ref, order),
                )
              : BetaActionButton.icon(
                  red: true,
                  onPressed: tracks.isEmpty ? null : () => _play(context, ref),
                  icon: const Icon(Icons.play_arrow_rounded),
                  style: FilledButton.styleFrom(
                    backgroundColor: BetaAppearance.playbackAction(
                      Theme.of(context).brightness,
                    ),
                    foregroundColor: Colors.white,
                  ),
                  label: const Text('播放全部'),
                ),
        ),
      ],
    ),
  );
}
