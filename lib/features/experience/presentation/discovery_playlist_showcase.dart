import '../../themes/theme_pack/theme_pack.dart';
import '../../themes/theme_pack/bikini_character_badge.dart';
import 'package:flutter/cupertino.dart';
import '../../../shared/widgets/playlist_play_count_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/windows/desktop_glass.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../music_platform/data/platform_explore.dart';
import '../../music_platform/data/platform_recommendations.dart';
import '../../music_platform/platform_explore_providers.dart';
import '../../music_platform/platform_recommendation_providers.dart';
import '../../music_platform/presentation/platform_recommendations_page.dart';
import '../../themes/beta_appearance.dart';
import '../../themes/music_typography.dart';
import 'editorial_widgets.dart';
import 'music_home_catalogues.dart';

/// The root discover tabs select content inside the existing scroll viewport.
class DiscoveryBrowseBar extends StatelessWidget {
  const DiscoveryBrowseBar({
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.primaryCount,
    this.fillWidth = false,
    super.key,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;

  /// When supplied, the final entry is the directory and the entries between
  /// it and the primary tabs are the directly accessible playlist filters.
  final int? primaryCount;

  /// Use equal-width capsules when all labels fit in the discover viewport.
  final bool fillWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = BetaAppearance.systemRed(theme.brightness);
    final height =
        44.0 +
        (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(0.0, 48.0);
    const padding = EdgeInsets.fromLTRB(22, 2, 22, 14);
    const gap = 8.0;
    Widget chip(int index) {
      final label = labels[index];
      final active = selected == index;
      return Semantics(
        selected: active,
        child: active
            ? SizedBox(
                height: height,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor:
                        !fillWidth && theme.brightness == Brightness.dark
                        ? const Color(0xFF1D0D0C)
                        : Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => onSelected(index),
                  child: Text(label, textAlign: TextAlign.center),
                ),
              )
            : BetaGlassButton(
                height: height,
                horizontalPadding: 8,
                onPressed: () => onSelected(index),
                child: Text(label, textAlign: TextAlign.center),
              ),
      );
    }

    if (isWindowsDesktop) {
      final tabs = primaryCount ?? labels.length;
      return Padding(
        padding: const EdgeInsets.fromLTRB(22, 8, 22, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 11,
          children: [
            Row(
              children: [
                Flexible(
                  child: DesktopGlass(
                    radius: 20,
                    lens: true,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.all(3),
                      child: Row(
                        children: [
                          for (var index = 0; index < tabs; index++)
                            ChoiceChip(
                              selected: selected == index,
                              showCheckmark: false,
                              side: BorderSide.none,
                              shape: const StadiumBorder(),
                              backgroundColor: Colors.transparent,
                              label: Text(labels[index]),
                              onSelected: (_) => onSelected(index),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (tabs < labels.length)
              Wrap(
                spacing: 7,
                runSpacing: 4,
                children: [
                  for (var index = tabs; index < labels.length; index++)
                    ChoiceChip(
                      selected: selected == index,
                      showCheckmark: false,
                      label: Text(
                        index == tabs
                            ? '全部歌单'
                            : index == labels.length - 1
                            ? '全部分类 ›'
                            : labels[index],
                      ),
                      onSelected: (_) => onSelected(index),
                    ),
                ],
              ),
          ],
        ),
      );
    }

    if (primaryCount case final count?) {
      final directory = labels.length - 1;
      Widget tab(int index, {required bool primary}) {
        final active = selected == index;
        final label = switch (index) {
          _ when index == count => '全部歌单',
          _ when index == directory => '全部分类',
          _ => labels[index],
        };
        return Semantics(
          selected: active,
          child: TextButton(
            onPressed: () => onSelected(index),
            style: TextButton.styleFrom(
              minimumSize: Size(48, height),
              padding: const EdgeInsets.symmetric(horizontal: 3),
              foregroundColor: active
                  ? accent
                  : theme.colorScheme.onSurfaceVariant,
              textStyle: primary
                  ? theme.textTheme.titleSmall
                  : theme.textTheme.labelMedium,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text(label, textAlign: TextAlign.center)),
                if (index == directory)
                  const Icon(CupertinoIcons.chevron_right, size: 12),
              ],
            ),
          ),
        );
      }

      return Padding(
        padding: const EdgeInsets.fromLTRB(22, 2, 22, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
              ),
              child: Row(
                children: [
                  for (var index = 0; index < count; index++)
                    Expanded(
                      child: Stack(
                        alignment: Alignment.bottomCenter,
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: tab(index, primary: true),
                          ),
                          if (selected == index)
                            IgnorePointer(
                              child: Container(
                                width: 28,
                                height: 3,
                                decoration: BoxDecoration(
                                  color: accent,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final entries = [
                  for (var index = count; index < labels.length; index++)
                    tab(index, primary: false),
                ];
                return DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(26),
                  ),
                  child: height <= 49 && constraints.maxWidth >= 318
                      ? Row(
                          children: [
                            for (final (index, child) in entries.indexed)
                              Expanded(
                                flex: index == 0 || index == entries.length - 1
                                    ? 4
                                    : 3,
                                child: child,
                              ),
                          ],
                        )
                      : Wrap(
                          alignment: WrapAlignment.center,
                          children: entries,
                        ),
                );
              },
            ),
          ],
        ),
      );
    }
    Widget scrollingChips() => SingleChildScrollView(
      padding: padding,
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: gap,
        children: [for (final (index, _) in labels.indexed) chip(index)],
      ),
    );

    if (!fillWidth || labels.isEmpty) return scrollingChips();
    return LayoutBuilder(
      builder: (context, constraints) {
        final chipWidth =
            (constraints.maxWidth -
                padding.horizontal -
                gap * (labels.length - 1)) /
            labels.length;
        // Measure the longest label at the current accessibility text size
        // so narrow screens can scroll without shrinking or wrapping text.
        if (chipWidth < 48 ||
            labels.any(
              (label) => _labelWidth(context, label) + 16 > chipWidth,
            )) {
          return scrollingChips();
        }
        return Padding(
          padding: padding,
          child: Row(
            spacing: gap,
            children: [
              for (final (index, _) in labels.indexed)
                Expanded(child: chip(index)),
            ],
          ),
        );
      },
    );
  }

  double _labelWidth(BuildContext context, String label) {
    final theme = Theme.of(context);
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: theme.textTheme.labelLarge?.copyWith(
          fontSize: MusicTypography.subheadlineSize,
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}

class DiscoveryPlaylistCard {
  const DiscoveryPlaylistCard({
    required this.title,
    required this.cover,
    required this.open,
    this.id = '',
    this.subtitle = '',
    this.playCount,
    this.playAction,
  });

  final String id, title, subtitle, cover;
  final int? playCount;
  final Widget? playAction;
  final VoidCallback open;
}

class DiscoveryPlaylistShowcase extends StatelessWidget {
  const DiscoveryPlaylistShowcase({
    required this.playlists,
    required this.openPlaylists,
    super.key,
  });
  final List<DiscoveryPlaylistCard> playlists;
  final VoidCallback openPlaylists;

  @override
  Widget build(BuildContext context) {
    if (playlists.isEmpty) {
      return Column(
        children: [
          if (isWindowsDesktop) ...[
            const _DesktopDiscoveryFeatures(),
            _playlistHeading(context),
            const EditorialEmpty('平台暂未返回歌单'),
          ] else ...[
            const EditorialEmpty('平台暂未返回歌单'),
            const DiscoveryQuickLinks(),
          ],
        ],
      );
    }
    final featured = playlists.firstWhere(
      (item) => item.cover.isNotEmpty,
      orElse: () => playlists.first,
    );
    final cards = playlists
        .where((item) => !identical(item, featured))
        .toList();
    if (isWindowsDesktop) {
      return _desktopShowcase(context, featured, cards);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
          child: DiscoveryCoverCard(
            item: featured,
            featured: true,
            playButtonOffset: const Offset(0, 4),
          ),
        ),
        const DiscoveryQuickLinks(),
        if (cards.isNotEmpty) ...[
          EditorialSection(
            '更多推荐',
            onTap: openPlaylists,
            decoration: hasBikiniTheme(context)
                ? const BikiniCharacterBadge(
                    BikiniCharacter.recliningPatrick,
                    size: 48,
                  )
                : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const gap = 12.0;
                final width = (constraints.maxWidth - gap) / 2;
                // The first viewport fits exactly two covers. All remaining
                // recommendations continue in the same horizontal viewport.
                return SingleChildScrollView(
                  key: const ValueKey('discovery-more-recommendations'),
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (index, item) in cards.take(6).indexed)
                        Padding(
                          padding: EdgeInsets.only(left: index == 0 ? 0 : gap),
                          child: SizedBox(
                            width: width,
                            child: DiscoveryCoverCard(
                              item: item,
                              playButtonOffset: const Offset(2, 6),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _desktopShowcase(
    BuildContext context,
    DiscoveryPlaylistCard featured,
    List<DiscoveryPlaylistCard> cards,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _DesktopDiscoveryFeatures(featured: featured),
      _playlistHeading(context),
      if (cards.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
          child: LayoutBuilder(
            builder: (context, area) {
              const gap = 14.0;
              final columns = (area.maxWidth / 167).floor().clamp(1, 5);
              final width = (area.maxWidth - (columns - 1) * gap) / columns;
              final completeRows = (cards.length ~/ columns).clamp(1, 2);
              // The home page shows complete rows. The full catalogue remains
              // reachable through the section's trailing action.
              return Wrap(
                key: const ValueKey('desktop-recommended-playlists'),
                spacing: gap,
                runSpacing: 14,
                children: [
                  for (final item in cards.take(columns * completeRows))
                    SizedBox(
                      width: width,
                      child: DiscoveryCoverCard(item: item, aspectRatio: 1),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    ],
  );

  Widget _playlistHeading(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 19, 22, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            '推荐歌单',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        OutlinedButton.icon(
          onPressed: openPlaylists,
          iconAlignment: IconAlignment.end,
          icon: const Icon(CupertinoIcons.chevron_right, size: 14),
          label: const Text('全部歌单'),
        ),
      ],
    ),
  );
}

/// The shelves own playlist cards. The feature row contains one playlist
/// and two different destinations, so time-based recommendations appear once.
class _DesktopDiscoveryFeatures extends ConsumerWidget {
  const _DesktopDiscoveryFeatures({this.featured});
  final DiscoveryPlaylistCard? featured;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmCover = ref.watch(
      platformFmProvider.select(
        (state) =>
            state.value
                ?.map((track) => track.coverAsset)
                .firstWhere((cover) => cover.isNotEmpty, orElse: () => '') ??
            '',
      ),
    );
    final albumCover = ref.watch(
      platformExploreProvider(PlatformExploreKind.album).select(
        (state) =>
            state.value
                ?.where(isMusicHomeCatalogueItem)
                .map((album) => album.cover)
                .firstWhere((cover) => cover.isNotEmpty, orElse: () => '') ??
            '',
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const EditorialSection('为你精选'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: LayoutBuilder(
            builder: (context, area) {
              const gap = 16.0;
              final count = (area.maxWidth / 200).floor().clamp(
                1,
                featured == null ? 2 : 3,
              );
              final width = (area.maxWidth - (count - 1) * gap) / count;
              final height = (width * .74).clamp(152.0, 280.0);
              return Wrap(
                key: const ValueKey('desktop-discovery-feature'),
                spacing: gap,
                runSpacing: gap,
                children: [
                  if (featured case final item?)
                    SizedBox(
                      width: width,
                      child: DiscoveryCoverCard(
                        item: item,
                        featured: true,
                        desktopHeight: height,
                      ),
                    ),
                  SizedBox(
                    width: width,
                    height: height,
                    child: _DesktopDiscoveryLink(
                      title: '私人 FM',
                      artwork: fmCover,
                      subtitle: '根据听歌偏好连续推荐',
                      icon: CupertinoIcons.antenna_radiowaves_left_right,
                      colors: const [Color(0xFF795284), Color(0xFF2B233F)],
                      onOpen: () => DiscoveryQuickLinks.openFm(context),
                    ),
                  ),
                  SizedBox(
                    width: width,
                    height: height,
                    child: _DesktopDiscoveryLink(
                      title: '新碟上架',
                      artwork: albumCover,
                      subtitle: '浏览近期发行的专辑',
                      icon: CupertinoIcons.music_note_2,
                      colors: const [Color(0xFF275A66), Color(0xFF162D37)],
                      onOpen: () => openMusicHomeCatalogue(
                        context,
                        PlatformExploreKind.album,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DesktopDiscoveryLink extends StatelessWidget {
  const _DesktopDiscoveryLink({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.colors,
    required this.artwork,
    required this.onOpen,
  });
  final String title, subtitle, artwork;
  final IconData icon;
  final List<Color> colors;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Material(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
        ),
        child: InkWell(
          onTap: onOpen,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (artwork.isNotEmpty) ...[
                ArtworkImage(
                  uri: artwork,
                  fit: BoxFit.contain,
                  featherContainedEdges: true,
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x360C1017), Color(0xEE0C1017)],
                      stops: [.30, 1],
                    ),
                  ),
                ),
              ],
              Positioned(
                top: 16,
                left: 16,
                child: Icon(icon, color: Colors.white70, size: 26),
              ),
              if (artwork.isEmpty)
                Positioned(
                  right: -10,
                  top: 14,
                  child: ExcludeSemantics(
                    child: Icon(icon, color: Colors.white12, size: 116),
                  ),
                ),
              Positioned(
                left: 17,
                right: 17,
                bottom: 17,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.titleLarge?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.bodySmall?.copyWith(
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      CupertinoIcons.chevron_right,
                      color: Colors.white,
                      size: 17,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DiscoveryQuickLinks extends StatelessWidget {
  const DiscoveryQuickLinks({super.key});

  static void openFm(BuildContext context) => Navigator.of(context).push(
    MestingPageRoute<void>(
      builder: (_) => const PlatformRecommendationDetail(
        title: '私人 FM',
        kind: PlatformRecommendationKind.fm,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (isWindowsDesktop) return const _DesktopDiscoveryFeatures();
    final accent = BetaAppearance.systemRed(Theme.of(context).brightness);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 22, 4),
      child: Row(
        children: [
          for (final (label, icon, open) in [
            (
              '私人 FM',
              CupertinoIcons.antenna_radiowaves_left_right,
              () => openFm(context),
            ),
            (
              '新碟上架',
              CupertinoIcons.music_note_2,
              () => openMusicHomeCatalogue(context, PlatformExploreKind.album),
            ),
          ]) ...[
            if (label == '新碟上架') const SizedBox(width: 10),
            Expanded(
              child: BetaGlassButton(
                horizontalPadding: 8,
                onPressed: open,
                child: Row(
                  children: [
                    Padding(
                      // Keep the icon slot width so the label stays centered.
                      padding: const EdgeInsetsDirectional.only(
                        start: 4,
                        end: 1,
                      ),
                      child: Icon(icon, color: accent, size: 18),
                    ),
                    Expanded(
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 5),
                    const SizedBox(
                      width: 18,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Icon(CupertinoIcons.chevron_right, size: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class DiscoveryCoverCard extends StatelessWidget {
  const DiscoveryCoverCard({
    required this.item,
    this.featured = false,
    this.aspectRatio,
    this.desktopHeight,
    this.playButtonOffset = Offset.zero,
    super.key,
  });
  final DiscoveryPlaylistCard item;
  final bool featured;
  final double? aspectRatio, desktopHeight;

  /// Moves the painted button and its hit target from the usual cover inset.
  final Offset playButtonOffset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final caption = item.subtitle.trim();
    final radius = BorderRadius.circular(featured ? 22 : 13);
    final desktop = desktopHeight != null;
    final image = LayoutBuilder(
      builder: (context, bounds) => ArtworkImage(
        uri: item.cover,
        width: bounds.maxWidth,
        height: bounds.maxHeight,
        // A single decode dimension also preserves the aspect ratio in the
        // cached bitmap. A rectangular decode target can squash a square cover.
        decodeWidth: bounds.maxWidth,
        fit: featured ? BoxFit.contain : BoxFit.cover,
        featherContainedEdges: featured,
      ),
    );
    final cover = PlaylistPlayCountOverlay(
      count: item.playCount,
      smallCover: !featured,
      child: Stack(
        fit: StackFit.expand,
        children: [
          image,
          if (featured) ...[
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x00101014),
                    Color(0x45101014),
                    Color(0xF2121216),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 18,
              right: item.playAction == null ? 18 : 70,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '今日推荐',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (item.playAction case final action?)
            Positioned(
              right: 9 - playButtonOffset.dx,
              bottom: 9 - playButtonOffset.dy,
              child: action,
            ),
        ],
      ),
    );
    return InkWell(
      borderRadius: radius,
      onTap: item.open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: radius,
            child: desktop
                ? SizedBox(height: desktopHeight, child: cover)
                : AspectRatio(
                    aspectRatio: aspectRatio ?? (featured ? 1.52 : 1.19),
                    child: cover,
                  ),
          ),
          if (!featured) ...[
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (caption.isNotEmpty)
              Text(
                caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ],
      ),
    );
  }
}
