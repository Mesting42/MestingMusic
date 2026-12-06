import '../../themes/beta_appearance.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../../shared/widgets/playlist_play_count_badge.dart';
import '../../experience/presentation/discovery_playlist_showcase.dart';
import '../../experience/presentation/discovery_catalogue.dart';
import '../../../shared/widgets/collection_track_search.dart';
import '../../../shared/widgets/beta_choice_field.dart';
import '../../themes/theme_pack/bikini_scene.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import '../presentation/source_comments_page.dart';
import '../../experience/presentation/music_discovery_sections.dart';
import '../presentation/platform_collection_play.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/music_filter_dropdown.dart';
import '../../../shared/widgets/music_list_footer.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../../../shared/widgets/artwork_loading_motion.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import '../../../shared/widgets/music_activity_indicator.dart';
import 'package:flutter/cupertino.dart';
import 'netease_library_sections.dart';
import 'package:flutter/material.dart';
import '../../../core/audio/playback_mode.dart';
import '../../../core/cache/cached_browse_loader.dart';
import '../../../core/cache/cached_browse_provider.dart';
import '../platform_browse_cache.dart';
import '../platform_catalog_providers.dart';
import '../platform_recommendation_providers.dart';
import '../presentation/retained_platform_snapshot.dart';
import '../presentation/platform_display_snapshots.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/automatic_song_paging.dart';
import '../../../shared/widgets/route_settled_content.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_popup_menu_button.dart';
import '../../../shared/widgets/desktop_back_shortcuts.dart';
import '../../experience/presentation/editorial_widgets.dart';
import '../data/platform_category_search.dart';
import '../data/platform_explore.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import '../presentation/music_mv_page.dart';
import '../presentation/platform_catalog_detail_page.dart';
import '../presentation/platform_design.dart';
import '../presentation/platform_feedback.dart';
import '../presentation/platform_search_landing.dart';
import '../../experience/presentation/music_home_catalogues.dart';
import 'netease_cloud_upload.dart';
import 'netease_features_repository.dart';
import 'netease_membership_page.dart';
import 'netease_item_artwork.dart';
import '../../../shared/widgets/playlist_loading.dart';
import '../presentation/platform_play_all_button.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import '../presentation/library_collection_masthead.dart';
import '../presentation/platform_ranking_header.dart';
import '../presentation/song_actions_sheet.dart';
import '../../player/presentation/beta_playback_actions.dart';
import '../data/platform_comments_repository.dart';
import '../presentation/platform_comments_page.dart';
import 'netease_comments_repository.dart';
import '../../downloads/audio_downloads_page.dart';
import 'netease_playlist_import_page.dart';
import '../guest_catalogue.dart';
import '../guest_platform.dart';
import '../domain/platform_session.dart';
import 'full/netease_full_page.dart';
import '../../themes/music_typography.dart';

final neteaseFeaturesProvider = Provider<NeteaseFeaturesRepository>(
  (ref) => NeteaseFeaturesRepository(
    ref.watch(activeGuestPlatformProvider) == MusicPlatform.netease
        ? ref.watch(guestNeteaseRepositoryProvider)
        : ref.watch(neteaseMusicRepositoryProvider),
  ),
);

final neteaseFeedPreviewProvider = FutureProvider.autoDispose
    .family<NeteaseBatch, NeteaseFeed>((ref, feed) async {
      await ref.watch(platformAccountProvider.future);
      return cachedBrowse(
        ref,
        () => ref.watch(neteaseFeaturesProvider).load(feed),
      );
    });

final _podcastHighlightBatch = Provider<DiscoveryHighlightBatch<NeteaseItem>>((
  ref,
) {
  ref.watch(
    platformAccountProvider.select(
      (account) => (account.value?.ownerId, account.value?.token),
    ),
  );
  return DiscoveryHighlightBatch<NeteaseItem>();
});

final _discoveryPodcastProvider = FutureProvider<NeteaseBatch>((ref) async {
  final memory = ref.watch(_podcastHighlightBatch);
  final preview = neteaseFeedPreviewProvider(NeteaseFeed.podcastTop);
  // Hold the regular feed subscription but commit background updates only
  // when the discover page explicitly refreshes the highlight shelf.
  ref.listen(preview, (_, _) {});
  final batch = await ref.read(preview.future);
  if (!ref.mounted) return const NeteaseBatch([]);
  return NeteaseBatch(memory.accept(batch.items, (item) => item.id, 12));
}, retry: (_, _) => null);

/// The top browse tabs replace the feed inside the root discover viewport.
class NeteaseDiscoveryPage extends ConsumerStatefulWidget {
  const NeteaseDiscoveryPage({super.key});

  @override
  ConsumerState<NeteaseDiscoveryPage> createState() =>
      _NeteaseDiscoveryPageState();
}

class _NeteaseDiscoveryPageState extends ConsumerState<NeteaseDiscoveryPage> {
  final _firstPages = <(int, String?), DiscoveryCatalogueBatch>{};
  final _scroll = ScrollController(keepScrollOffset: false);

  static const _labels = ['推荐', '排行榜', '精品', '全部', '华语', '欧美', '流行', '分类'];
  int _selected = 0;
  String? _category;
  bool _showCategories = false;
  var _catalogue = GlobalKey<DiscoveryCatalogueState>();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _select(int index, {String? category}) {
    if (index == _selected && _category == category) return;
    setState(() {
      _selected = index;
      _category = category;
      _showCategories = false;
      _catalogue = GlobalKey<DiscoveryCatalogueState>();
    });
  }

  Future<void> _refresh() async {
    final owner = ref.read(platformAccountProvider).value;
    final catalogue = _catalogue.currentState;
    if (_selected != 0) {
      await refreshBrowse(ref, [
        if (catalogue != null)
          () {
            if (_selected == 1) {
              ref.invalidate(platformExploreProvider(PlatformExploreKind.rank));
            }
            return catalogue.reload();
          },
      ]);
      return;
    }
    final podcastsLoaded = ref.exists(_discoveryPodcastProvider);
    await refreshBrowse(ref, [
      if (ref.read(activeGuestPlatformProvider) == null)
        () => ref.refresh(platformDailyProvider.future),
      if (ref.exists(platformFmProvider))
        () => ref.refresh(platformFmProvider.future),
      if (ref.exists(platformNewSongsProvider))
        () => ref.refresh(platformNewSongsProvider.future),
      if (ref.exists(platformExploreProvider(PlatformExploreKind.rank)))
        () => ref.refresh(
          platformExploreProvider(PlatformExploreKind.rank).future,
        ),
      for (final feed in [
        NeteaseFeed.recommended,
        if (isWindowsDesktop) NeteaseFeed.category,
        NeteaseFeed.podcastTop,
        NeteaseFeed.premium,
        NeteaseFeed.albums,
        NeteaseFeed.artists,
        NeteaseFeed.mvs,
      ])
        if (ref.exists(neteaseFeedPreviewProvider(feed)))
          () => ref.refresh(neteaseFeedPreviewProvider(feed).future),
    ]);
    final current = mounted ? ref.read(platformAccountProvider).value : null;
    if (mounted &&
        podcastsLoaded &&
        current?.ownerId == owner?.ownerId &&
        current?.token == owner?.token) {
      try {
        ref.invalidate(_discoveryPodcastProvider);
        await ref.read(_discoveryPodcastProvider.future);
      } catch (_) {
        // The same-account shelf retains its last successful batch.
      }
    }
  }

  Widget _inlineCatalogue(BuildContext context) {
    final selection = _selected;
    final category = _category;
    final directory = selection == 7 && category == null;
    final charts = selection == 1;
    return EditorialSliver(
      sliver: DiscoveryCatalogue(
        key: _catalogue,
        textOnly: directory,
        firstPage: _firstPages[(selection, category)],
        onFirstPage: (batch) {
          // Directory callbacks dispatch through this same discovery instance.
          // A remount on account switch discards these in-memory display rows.
          _firstPages[(selection, category)] = batch;
        },
        header: category == null || isWindowsDesktop
            ? null
            : Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _select(7),
                  icon: const Icon(CupertinoIcons.chevron_left),
                  label: Text('全部分类 · $category'),
                ),
              ),
        load: (page, cursor) async {
          if (charts) {
            const kind = PlatformExploreKind.rank;
            final items = await ref.read(platformExploreProvider(kind).future);
            if (!context.mounted) return const DiscoveryCatalogueBatch([]);
            return discoveryExploreBatch(context, kind, items);
          }
          final feed = directory
              ? NeteaseFeed.categories
              : selection == 2
              ? NeteaseFeed.premium
              : NeteaseFeed.category;
          final batch = await ref
              .read(neteaseFeaturesProvider)
              .load(
                feed,
                page: page,
                before: cursor,
                category:
                    category ??
                    (feed == NeteaseFeed.category ? _labels[selection] : '全部'),
              );
          return DiscoveryCatalogueBatch(
            [
              for (final item in batch.items)
                DiscoveryPlaylistCard(
                  id: item.id,
                  title: item.name,
                  cover: item.cover,
                  subtitle: item.subtitle,
                  playCount: item.playCount,
                  playAction: directory
                      ? null
                      : PlatformCollectionPlayButton(
                          item: PlatformExploreItem(
                            id: item.id,
                            title: item.name,
                            cover: item.cover,
                            kind: PlatformExploreKind.playlist,
                          ),
                        ),
                  open: directory
                      ? () => _select(7, category: item.name)
                      : () => openNeteaseItem(context, item),
                ),
            ],
            more: batch.more,
            cursor: batch.cursor,
          );
        },
      ),
    );
  }

  /// The Windows home feed keeps the catalogue controls inside the directory.
  /// Selecting a category still goes through the same source and paging state.
  Widget _desktopCatalogueHeader() {
    final isDirectory = _selected >= 3;
    final title = isDirectory
        ? '全部歌单'
        : _selected == 1
        ? '排行榜'
        : '精品歌单';
    Widget filter(String name, int index, {String? category}) => ChoiceChip(
      label: Text(name),
      selected: _selected == index && _category == category,
      showCheckmark: false,
      onSelected: (_) => _select(index, category: category),
    );
    final categories = _showCategories
        ? ref.watch(neteaseFeedPreviewProvider(NeteaseFeed.categories))
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 9,
        children: [
          Row(
            spacing: 8,
            children: [
              IconButton(
                tooltip: '返回发现',
                onPressed: () => _select(0),
                icon: const Icon(CupertinoIcons.chevron_left),
              ),
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
            ],
          ),
          if (isDirectory)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 5,
              children: [
                Wrap(
                  spacing: 6,
                  children: [
                    for (var index = 3; index <= 6; index++)
                      filter(_labels[index], index),
                    if (_category case final active?)
                      filter(active, 7, category: active),
                  ],
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      setState(() => _showCategories = !_showCategories),
                  icon: Icon(
                    _showCategories ? Icons.expand_less : Icons.expand_more,
                  ),
                  label: const Text('全部分类'),
                ),
              ],
            ),
          if (categories != null)
            categories.when(
              loading: () => const PlatformFeedbackState(loading: true),
              error: (_, _) => EditorialEmpty(
                '歌单分类暂时无法加载',
                onRetry: () => ref.invalidate(
                  neteaseFeedPreviewProvider(NeteaseFeed.categories),
                ),
              ),
              data: (batch) => batch.items.isEmpty
                  ? const EditorialEmpty('暂无歌单分类')
                  : Wrap(
                      spacing: 7,
                      runSpacing: 4,
                      children: [
                        for (final name
                            in batch.items
                                .map((item) => item.name.trim())
                                .where(
                                  (name) =>
                                      name.isNotEmpty &&
                                      !_labels.contains(name),
                                )
                                .toSet())
                          filter(name, 7, category: name),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PlatformStyle(
    child: EditorialScroll(
      key: isWindowsDesktop ? ValueKey((_selected, _category)) : null,
      controller: isWindowsDesktop ? _scroll : null,
      scene: isWindowsDesktop ? null : BikiniScene.discover,
      discovery: true,
      footer: const SizedBox.shrink(),
      onRefresh: _refresh,
      children: [
        if (!isWindowsDesktop) const EditorialHeader('发现'),
        if (!isWindowsDesktop)
          DiscoveryBrowseBar(
            labels: _labels,
            primaryCount: 3,
            selected: _selected,
            onSelected: _select,
          ),
        if (_selected != 0) ...[
          if (isWindowsDesktop) _desktopCatalogueHeader(),
          _inlineCatalogue(context),
        ] else ...[
          _NeteaseDiscoveryShowcase(
            openAllPlaylists: isWindowsDesktop ? () => _select(3) : null,
          ),
          if (isWindowsDesktop)
            _DesktopNeteaseCollections(
              openRanks: () => _select(1),
              openPremium: () => _select(2),
            ),
          const NeteaseHomeShelf(
            feed: NeteaseFeed.podcastTop,
            sectionTitle: '为你精选 · 播客热榜',
          ),
          const MusicDiscoverySongGroups(),
          if (!isWindowsDesktop)
            const MusicHomeCatalogueShelf(PlatformExploreKind.rank),
          const NeteaseHomeShelf(feed: NeteaseFeed.albums),
          if (!isWindowsDesktop)
            const NeteaseHomeShelf(feed: NeteaseFeed.premium),
          const NeteaseHomeShelf(feed: NeteaseFeed.artists),
          const NeteaseHomeShelf(feed: NeteaseFeed.mvs),
          const NeteaseFullNavigation(tab: '发现'),
        ],
      ],
    ),
  );
}

final _desktopNeteasePlaylistsProvider = Provider.autoDispose((ref) {
  return ref
      .watch(neteaseFeedPreviewProvider(NeteaseFeed.recommended))
      .whenData((recommendations) {
        final unique = <String, NeteaseItem>{};
        void add(Iterable<NeteaseItem> items) {
          for (final item in items) {
            if (item.kind == NeteaseEntity.playlist && item.id.isNotEmpty) {
              unique.putIfAbsent(item.id, () => item);
            }
          }
        }

        add(recommendations.items);
        // One feature cover and two complete rows of five desktop cards.
        if (unique.length < 11) {
          final popular = ref.watch(
            neteaseFeedPreviewProvider(NeteaseFeed.category),
          );
          add(popular.value?.items ?? const []);
        }
        return NeteaseBatch(unique.values.toList(), more: recommendations.more);
      });
});

class _NeteaseDiscoveryShowcase extends ConsumerWidget {
  const _NeteaseDiscoveryShowcase({this.openAllPlaylists});
  final VoidCallback? openAllPlaylists;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const feed = NeteaseFeed.recommended;
    final provider = neteaseFeedPreviewProvider(feed);
    return RetainedPlatformSnapshot(
      cacheKey: 'home-netease-recommended',
      sweepOnLoad: true,
      value: isWindowsDesktop
          ? ref.watch(_desktopNeteasePlaylistsProvider)
          : ref.watch(provider),
      artwork: (batch) => batch.items.map((item) => item.cover),
      loading: () => const MusicSkeletonCovers(height: 230),
      error: (_, _) => Column(
        children: [
          EditorialEmpty('推荐歌单暂时无法加载', onRetry: () => ref.invalidate(provider)),
          const DiscoveryQuickLinks(),
        ],
      ),
      data: (batch) {
        final seen = <String>{};
        return DiscoveryPlaylistShowcase(
          playlists: [
            for (final item in batch.items)
              if (item.kind == NeteaseEntity.playlist &&
                  item.id.isNotEmpty &&
                  seen.add(item.id))
                DiscoveryPlaylistCard(
                  title: item.name,
                  cover: item.cover,
                  subtitle: item.subtitle,
                  playCount: item.playCount,
                  playAction: PlatformCollectionPlayButton(
                    item: PlatformExploreItem(
                      id: item.id,
                      title: item.name,
                      cover: item.cover,
                      kind: PlatformExploreKind.playlist,
                    ),
                  ),
                  open: () => openNeteaseItem(context, item),
                ),
          ],
          openPlaylists:
              openAllPlaylists ?? () => openNeteaseFeed(context, feed),
        );
      },
    );
  }
}

/// Both collections share a body height on desktop, so shorter cover captions
/// never leave an empty strip beneath the premium module at medium widths.
class _DesktopNeteaseCollections extends ConsumerWidget {
  const _DesktopNeteaseCollections({
    required this.openRanks,
    required this.openPremium,
  });

  final VoidCallback openRanks, openPremium;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const rankProviderKind = PlatformExploreKind.rank;
    final rankProvider = platformExploreProvider(rankProviderKind);
    final premiumProvider = neteaseFeedPreviewProvider(NeteaseFeed.premium);
    final height =
        150.0 +
        (MediaQuery.textScalerOf(context).scale(34) - 34).clamp(0.0, 100.0);
    final ranks = _section(
      '排行榜',
      openRanks,
      height,
      RetainedPlatformSnapshot(
        cacheKey: 'home-catalogue-rank',
        sweepOnLoad: true,
        value: ref.watch(rankProvider),
        artwork: (rows) => rows.map((row) => row.cover),
        loading: () => const PlatformFeedbackState(loading: true),
        error: (_, _) => EditorialEmpty(
          '排行榜暂时无法加载',
          onRetry: () => ref.invalidate(rankProvider),
        ),
        data: (rows) {
          final items = discoveryExploreBatch(
            context,
            rankProviderKind,
            rows,
          ).cards.take(6).toList();
          if (items.isEmpty) return const EditorialEmpty('暂无排行榜');
          Widget column(List<DiscoveryPlaylistCard> charts) => Column(
            children: [
              for (final item in charts)
                Expanded(
                  child: InkWell(
                    onTap: item.open,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: Theme.of(context).dividerColor,
                          ),
                        ),
                      ),
                      child: Row(
                        spacing: 10,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: ArtworkImage(
                              uri: item.cover,
                              width: 36,
                              height: 36,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (charts.length < 3) Spacer(flex: 3 - charts.length),
            ],
          );
          return LayoutBuilder(
            builder: (context, bounds) {
              final first = column(items.take(3).toList());
              final minimumColumnWidth = MediaQuery.textScalerOf(
                context,
              ).scale(178);
              if (items.length <= 3 ||
                  bounds.maxWidth < minimumColumnWidth * 2 + 20) {
                return first;
              }
              return Row(
                spacing: 20,
                children: [
                  Expanded(child: first),
                  Expanded(child: column(items.skip(3).toList())),
                ],
              );
            },
          );
        },
      ),
    );
    final premium = _section(
      '精品歌单',
      openPremium,
      height,
      RetainedPlatformSnapshot(
        cacheKey: 'home-netease-premium',
        sweepOnLoad: true,
        value: ref.watch(premiumProvider),
        artwork: (batch) => batch.items.map((item) => item.cover),
        loading: () => const PlatformFeedbackState(loading: true),
        error: (_, _) => EditorialEmpty(
          '精品歌单暂时无法加载',
          onRetry: () => ref.invalidate(premiumProvider),
        ),
        data: (batch) => batch.items.isEmpty
            ? const EditorialEmpty('暂无精品歌单')
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  for (final item in batch.items.take(3))
                    Expanded(
                      child: InkWell(
                        onTap: () => openNeteaseItem(context, item),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 6,
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(9),
                                child: LayoutBuilder(
                                  builder: (_, size) => ArtworkImage(
                                    uri: item.cover,
                                    width: size.maxWidth,
                                    height: size.maxHeight,
                                    decodeWidth: size.maxWidth,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                            ),
                            Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) => bounds.maxWidth >= 710
          ? Row(
              key: const ValueKey('desktop-discovery-collections'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: ranks),
                Expanded(child: premium),
              ],
            )
          : Column(children: [ranks, premium]),
    );
  }

  Widget _section(
    String title,
    VoidCallback open,
    double height,
    Widget content,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      EditorialSection(title, onTap: open, actionLabel: '查看全部$title'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22),
        child: SizedBox(height: height, child: content),
      ),
    ],
  );
}

class NeteaseHomeShelf extends ConsumerWidget {
  const NeteaseHomeShelf({required this.feed, this.sectionTitle, super.key});
  final NeteaseFeed feed;
  final String? sectionTitle;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = sectionTitle ?? NeteaseFeaturesRepository.titles[feed]!;
    final highlight = feed == NeteaseFeed.podcastTop && sectionTitle != null;
    final provider = highlight
        ? _discoveryPodcastProvider
        : neteaseFeedPreviewProvider(feed);
    final desktopVideo = isWindowsDesktop && feed == NeteaseFeed.mvs;
    const coverWidth = 170.0;
    final shelfHeight =
        248.0 +
        (MediaQuery.textScalerOf(context).scale(32) - 32).clamp(0.0, 80.0);
    // A restored provider already has pixels/data. Route deferral is for live
    // work only; blanking a restored shelf until an animation settles causes a
    // second cold-start flash despite successfully restored disk snapshots.
    final restored =
        (ref.exists(provider) && ref.read(provider).hasValue) ||
        ref
                .read(platformDisplaySnapshotsProvider)
                .read<NeteaseBatch>(
                  platformDisplayOwner(ref.read(platformAccountProvider).value),
                  'home-netease-${feed.name}',
                ) !=
            null;
    Widget contents(BuildContext context) => Consumer(
      builder: (context, ref, _) => RetainedPlatformSnapshot(
        cacheKey: 'home-netease-${feed.name}',
        sweepOnLoad: true,
        value: ref.watch(provider),
        artwork: (batch) => batch.items.map((item) => item.cover),
        loading: () => MusicSkeletonLoading(
          label: title,
          onRetry: () => ref.invalidate(provider),
          child: const MusicSkeletonCovers(),
        ),
        error: (_, _) => EditorialEmpty(
          '$title暂时无法加载',
          onRetry: () => ref.invalidate(provider),
        ),
        data: (batch) {
          final shelf = batch.items.isEmpty
              ? EditorialEmpty('暂无$title')
              : EditorialShelf(
                  height: shelfHeight,
                  children: [
                    for (final item in batch.items.take(12))
                      EditorialCover(
                        cover: item.cover,
                        title: item.name,
                        subtitle: item.subtitle,
                        width: coverWidth,
                        coverBuilder: desktopVideo
                            ? (width, height) => ArtworkImage(
                                uri: item.cover,
                                width: width,
                                height: height,
                                fit: BoxFit.cover,
                                // Preserve the source ratio until the square
                                // cover crops it, as in the singer shelf.
                                decodeWidth: width,
                                retryOnNetworkError: true,
                                persistentNetworkCacheKey:
                                    'editorial-cover:${item.cover}',
                              )
                            : null,
                        playCount: item.playCount,
                        coverAction: item.kind == NeteaseEntity.playlist
                            ? PlatformCollectionPlayButton(
                                item: PlatformExploreItem(
                                  id: item.id,
                                  title: item.name,
                                  cover: item.cover,
                                  kind: PlatformExploreKind.playlist,
                                ),
                              )
                            : null,
                        onTap: () => openNeteaseItem(
                          context,
                          item,
                          compactAlbumActions: feed == NeteaseFeed.albums,
                        ),
                      ),
                  ],
                );
          return highlight
              ? DiscoveryHighlightTransition(batch: batch.items, child: shelf)
              : shelf;
        },
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EditorialSection(title, onTap: () => openNeteaseFeed(context, feed)),
        RouteSettledContent(
          showImmediately: restored,
          placeholder: MusicSkeletonCovers(height: shelfHeight),
          builder: contents,
        ),
      ],
    );
  }
}

void openNeteaseFeed(
  BuildContext context,
  NeteaseFeed feed, {
  String id = '',
  String? title,
  NeteaseItem? podcast,
}) {
  Navigator.of(context).push(
    MestingPageRoute<void>(
      builder: (_) => NeteaseFeaturesPage(
        feed: feed,
        id: id,
        title: title,
        podcast: podcast,
      ),
    ),
  );
}

void openNeteaseItem(
  BuildContext context,
  NeteaseItem item, {
  bool compactAlbumActions = false,
}) {
  final Widget page;
  switch (item.kind) {
    case NeteaseEntity.podcast:
      openNeteaseFeed(
        context,
        NeteaseFeed.podcastPrograms,
        id: item.id,
        title: item.name,
        podcast: item,
      );
      return;
    case NeteaseEntity.podcastCategory:
      openNeteaseFeed(
        context,
        NeteaseFeed.podcastCategory,
        id: item.id,
        title: item.name,
      );
      return;
    case NeteaseEntity.date:
      openNeteaseFeed(
        context,
        NeteaseFeed.historySongs,
        id: item.id,
        title: item.name,
      );
      return;
    case NeteaseEntity.user:
      openNeteaseFeed(
        context,
        NeteaseFeed.userPlaylists,
        id: item.id,
        title: '${item.name}的歌单',
      );
      return;
    case NeteaseEntity.program:
      return;
    case NeteaseEntity.category:
      openNeteaseFeed(
        context,
        NeteaseFeed.category,
        id: item.name,
        title: item.name,
      );
      return;
    case NeteaseEntity.album:
    case NeteaseEntity.artist:
      page = PlatformCatalogDetailPage(
        compactAlbumActions: compactAlbumActions,
        hit: PlatformSearchHit(
          kind: item.kind == NeteaseEntity.artist
              ? PlatformSearchKind.artists
              : PlatformSearchKind.albums,
          id: item.id,
          globalId: item.id,
          title: item.name,
          subtitle: item.subtitle,
          cover: item.cover,
        ),
      );
    case NeteaseEntity.playlist:
      page = PlatformExploreSongsPage(
        item: PlatformExploreItem(
          id: item.id,
          title: item.name,
          cover: item.cover,
          kind: PlatformExploreKind.playlist,
          subtitle: item.subtitle,
        ),
      );
    case NeteaseEntity.mv:
      page = MusicMvPage(
        mvId: item.id,
        track: Track(
          id: 'netease_mv_${item.id}',
          title: item.name,
          artist: item.subtitle,
          album: '',
          duration: Duration.zero,
          audioAsset: '',
          coverAsset: item.cover,
          lyricsAsset: '',
          source: TrackSource.netease,
          provider: '网易云音乐',
        ),
      );
    case NeteaseEntity.song:
      return;
  }
  Navigator.of(context).push(MestingPageRoute<void>(builder: (_) => page));
}

/// Each page owns its pagination and the account epoch from which it opened.
/// A platform switch blocks all old controls instead of letting a stale page
/// create new requests under a different account.
class NeteaseFeaturesPage extends ConsumerStatefulWidget {
  const NeteaseFeaturesPage({
    required this.feed,
    this.id = '',
    this.title,
    this.podcast,
    super.key,
  });
  final NeteaseFeed feed;
  final String id;
  final String? title;
  final NeteaseItem? podcast;
  @override
  ConsumerState<NeteaseFeaturesPage> createState() =>
      _NeteaseFeaturesPageState();
}

class _NeteaseFeaturesPageState extends ConsumerState<NeteaseFeaturesPage> {
  bool get _desktopPodcast =>
      isWindowsDesktop && widget.feed == NeteaseFeed.podcastPrograms;

  /// Only actual song collections receive the cover composition. Directories,
  /// MV browsers and podcast/account pages retain their own navigation layout.
  bool get _songCollection => const {
    NeteaseFeed.intelligence,
    NeteaseFeed.cloud,
    NeteaseFeed.week,
    NeteaseFeed.allTime,
    NeteaseFeed.recentSongs,
    NeteaseFeed.historySongs,
    NeteaseFeed.artistSongs,
    NeteaseFeed.artistNewSongs,
    NeteaseFeed.recommendedSongs,
  }.contains(widget.feed);
  final _browse = CachedBrowseLoader();
  final _items = <NeteaseItem>[];
  int _page = 0, _cursor = 0, _generation = 0;
  bool _busy = false, _more = true, _writing = false, _playingAll = false;
  String? _error, _owner, _token;
  late final bool _guest;
  String _area = 'ALL';
  int _artistArea = 1;
  bool get _current {
    final account = ref.read(platformAccountProvider).value;
    if (_guest) {
      return ref.read(activeGuestPlatformProvider) == MusicPlatform.netease;
    }
    return ref.read(usesNeteaseProvider) &&
        account?.ownerId == _owner &&
        account?.token == _token;
  }

  @override
  void initState() {
    super.initState();
    final account = ref.read(platformAccountProvider).value;
    _owner = account?.ownerId;
    _token = account?.token;
    _guest = ref.read(activeGuestPlatformProvider) == MusicPlatform.netease;
    // Opening a detail page is a cache read, not an account-wide refresh.
    // Invalidating every live browse query here also rebuilt the parent page
    // behind the route and made a return gesture reveal a changing list.
    Future.microtask(() => _load(reset: true, revalidate: false));
  }

  @override
  void dispose() {
    _browse.dispose();
    _generation++;
    super.dispose();
  }

  Future<void> _load({bool reset = false, bool revalidate = true}) async {
    if (!_current || (_busy && !reset) || (!_more && !reset)) return;
    if (_guest && neteaseAccountFeeds.contains(widget.feed)) {
      setState(() => _error = '请先登录');
      return;
    }
    final generation = reset ? ++_generation : _generation;
    if (reset) _browse.reset();
    if (reset && revalidate) revalidateBrowse(ref);
    setState(() {
      _busy = true;
      _error = null;
      if (reset) {
        _page = 0;
        _cursor = 0;
        _more = true;
        // Keep a usable snapshot while refreshing. The first replacement
        // batch is committed only after its request succeeds.
      }
    });
    try {
      final page = _page + 1, before = _cursor;
      final repository = ref.read(neteaseFeaturesProvider);
      final batch = await _browse.load(
        key: page,
        request: () => repository.load(
          widget.feed,
          page: page,
          before: before,
          id: widget.id,
          category: widget.feed == NeteaseFeed.category ? widget.id : '全部',
          area: _area,
          artistArea: _artistArea,
        ),
        onUpdate: (previous, current) {
          if (!mounted || generation != _generation || !_current) return;
          setState(() {
            replaceBrowsePage(
              _items,
              previous.items,
              current.items,
              (item) => '${item.kind}:${item.id}',
            );
            if (page == _page) {
              _cursor = current.cursor;
              _more = current.more;
            }
          });
        },
      );
      if (!mounted || generation != _generation || !_current) return;
      setState(() {
        if (reset) _items.clear();
        final ids = _items.map((i) => '${i.kind}:${i.id}').toSet();
        final added = batch.items
            .where((i) => i.id.isNotEmpty && ids.add('${i.kind}:${i.id}'))
            .toList();
        _items.addAll(added);
        _page++;
        _cursor = batch.cursor;
        _more = batch.more;
        if (batch.more && batch.items.isEmpty) {
          _error = '来源未返回下一页歌曲，请重试';
        }
      });
    } catch (error) {
      if (mounted && generation == _generation && _current) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _deleteCloud(NeteaseItem item) async {
    if (_writing || !_current) return;
    final yes = await showCupertinoDialog<bool>(
      context: context,
      builder: (c) => CupertinoAlertDialog(
        title: const Text('从网易云云盘删除？', style: MusicTypography.titleEmphasis),
        content: Text('“${item.name}”将从当前账号云盘移除，本地原文件保留。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消', style: MusicTypography.regularText),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(c, true),
            child: const Text('删除', style: MusicTypography.regularText),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || !_current || _writing) return;
    setState(() => _writing = true);
    try {
      await ref.read(neteaseMusicRepositoryProvider).call('/user/cloud/del', {
        'ids': [item.id],
      });
      if (mounted && _current) await _load(reset: true);
    } catch (e) {
      if (mounted) showPlatformFailure(context, e);
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Future<void> _upload() async {
    if (_writing || !_current) return;
    setState(() => _writing = true);
    try {
      final uploaded = await chooseAndUploadNeteaseCloud(
        context,
        ref,
        isCurrent: () => mounted && _current,
      );
      if (uploaded && mounted && _current) {
        await _load(reset: true);
      }
    } catch (e) {
      if (mounted) showPlatformFailure(context, e);
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  /// Complete this feed's ordered collection before replacing the queue. A
  /// failed page never silently turns Play All into Play Loaded.
  Future<void> _playAll([PlaybackOrder? order]) async {
    if (_busy || _playingAll || !_current) return;
    final generation = _generation;
    setState(() => _playingAll = true);
    try {
      while (_more && mounted && _current && generation == _generation) {
        final before = _page;
        final itemCount = _items.length;
        await _load();
        if (_error != null) throw StateError(_error!);
        if (_more && _page == before) throw StateError('完整歌曲列表尚未加载，请重试');
        if (_more && _items.length == itemCount) {
          throw StateError('来源重复返回相同内容，未更改播放队列，请重试');
        }
      }
      if (!mounted || !_current || generation != _generation) return;
      final tracks = _items
          .map((item) => item.track)
          .whereType<Track>()
          .toList();
      if (tracks.isNotEmpty) {
        bool current() => mounted && _current && generation == _generation;
        if (order == null) {
          await playBetaSelection(
            context,
            ref,
            tracks.first,
            playAll: tracks,
            stillCurrent: current,
          );
        } else {
          await playBetaCollection(
            context,
            ref,
            tracks,
            order,
            stillCurrent: current,
          );
        }
      }
    } catch (error) {
      if (mounted) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _playingAll = false);
    }
  }

  Widget _cloudArtwork(List<Track> tracks, double size, [int index = 0]) {
    if (index >= tracks.length) {
      return ArtworkImage(uri: '', width: size, height: size);
    }
    // Use the same exact-song artwork path as each row, including CDN
    // alternatives and metadata repair before advancing to another song.
    return TrackArtwork(
      key: ValueKey(tracks[index].id),
      track: tracks[index],
      width: size,
      height: size,
      decodeWidth: size * 2,
      decodeHeight: size * 2,
      unavailableBuilder: (_) => _cloudArtwork(tracks, size, index + 1),
    );
  }

  Widget _trackControls(List<Track> tracks) {
    final play = PlatformPlayAllButton(
      loading: _playingAll,
      onPressed: _busy ? null : _playAll,
    );
    void download() {
      if (_current) enqueueAudioDownloads(context, ref, tracks);
    }

    if (_songCollection) {
      return PlaylistSongToolbar(
        playLeading: true,
        total: _more ? null : tracks.length,
        loadedCount: _more ? tracks.length : null,
        loading: _playingAll,
        onPlayWithOrder: _busy ? null : _playAll,
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        play,
        TextButton.icon(
          icon: const Icon(CupertinoIcons.arrow_down_circle),
          label: const Text('下载已加载歌曲'),
          onPressed: download,
        ),
      ],
    );
  }

  Widget _podcastHeader(String title, List<Track> tracks) {
    final theme = Theme.of(context);
    final podcast = widget.podcast;
    final cover = podcast?.cover.isNotEmpty == true
        ? podcast!.cover
        : tracks.firstOrNull?.coverAsset ?? '';
    final item =
        podcast ??
        NeteaseItem(id: widget.id, name: title, kind: NeteaseEntity.podcast);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!DesktopShellBack.isVisibleOf(context) &&
              Navigator.of(context).canPop()) ...[
            BetaGlassBackButton(
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: ArtworkImage(uri: cover, width: 110, height: 110),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.headlineMedium),
                    if (item.subtitle.isNotEmpty)
                      Text(item.subtitle, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 9,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: tracks.isEmpty || _busy || _playingAll
                              ? null
                              : _playAll,
                          style: FilledButton.styleFrom(
                            backgroundColor: BetaAppearance.systemRed(
                              theme.brightness,
                            ),
                            foregroundColor: Colors.white,
                          ),
                          icon: _playingAll
                              ? const MusicActivityIndicator(strokeWidth: 2)
                              : const Icon(Icons.play_arrow_rounded),
                          label: const Text('播放全部'),
                        ),
                        NeteaseResourceActions(
                          item: item,
                          compactPodcast: true,
                          showDownload: true,
                          onDownload: tracks.isEmpty
                              ? null
                              : () {
                                  if (_current) {
                                    enqueueAudioDownloads(context, ref, tracks);
                                  }
                                },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text('节目列表', style: theme.textTheme.titleLarge),
        ],
      ),
    );
  }

  void _openEpisodeComments(NeteaseItem item) {
    final account = ref.read(platformAccountProvider).value;
    if (account == null || !_current) return;
    final repository = NeteaseCommentsRepository(
      ref.read(musicPlatformApiProvider),
      account,
      ref.read(neteaseMusicRepositoryProvider),
    );
    Navigator.of(context, rootNavigator: true).push(
      MestingPageRoute<void>(
        builder: (_) => PlatformCommentsPage(
          resource: PlatformCommentResource(
            kind: PlatformCommentKind.podcast,
            id: item.id,
            name: item.name,
          ),
          repository: repository,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(platformAccountProvider);
    if (_guest) ref.watch(activeGuestPlatformProvider);
    final title =
        widget.title ?? NeteaseFeaturesRepository.titles[widget.feed]!;
    final tracks = _items.map((item) => item.track).whereType<Track>().toList();
    return PlatformPageFrame(
      title: title,
      headerInScroll: (_songCollection || _desktopPodcast) && _current,
      child: PlatformRankingScrollShell(
        title: title,
        enabled: _songCollection && _current,
        child: !_current
            ? const EditorialEmpty('账号已变化，请返回后重新打开')
            : PlaylistLoading(
                loading:
                    _songCollection &&
                    _busy &&
                    _items.isEmpty &&
                    _error == null,
                cover: true,
                mastheadActionCapsule: _songCollection,
                child: MusicRefreshIndicator(
                  onRefresh: () => _load(reset: true),
                  child: AutomaticSongPaging(
                    songListId:
                        'netease-feed:${widget.feed.name}:${widget.id}:$_area:$_artistArea',
                    enabled: _more && !_busy && !_playingAll && _error == null,
                    onLoadMore: _load,
                    child: ListView.builder(
                      cacheExtent: MediaQuery.sizeOf(context).height,
                      padding: BetaContentInsets.musicPaddingOf(
                        context,
                        EdgeInsets.only(
                          bottom: BetaContentInsets.musicBottomOf(
                            context,
                            editorialBottomClearance,
                          ),
                        ),
                      ),
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: _items.length + 2,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          if (_desktopPodcast) {
                            return _podcastHeader(title, tracks);
                          }
                          return Column(
                            children: [
                              if (_songCollection)
                                LibraryCollectionMasthead(
                                  title: title,
                                  cover: tracks.firstOrNull?.coverAsset ?? '',
                                  coverBuilder: widget.feed == NeteaseFeed.cloud
                                      ? (size) => _cloudArtwork(tracks, size)
                                      : null,
                                  total: tracks.length,
                                  showCount: false,
                                  search: CollectionTrackSearch(
                                    tracks: tracks,
                                    onSelected: (track) => playBetaSelection(
                                      context,
                                      ref,
                                      track,
                                      stillCurrent: () => mounted && _current,
                                    ),
                                  ),
                                  actions: [
                                    if (tracks.isNotEmpty)
                                      PlatformCollectionAction(
                                        id: 'download',
                                        label: '下载',
                                        icon: CupertinoIcons.arrow_down_to_line,
                                        onPressed: _busy
                                            ? null
                                            : () {
                                                if (_current) {
                                                  enqueueAudioDownloads(
                                                    context,
                                                    ref,
                                                    tracks,
                                                  );
                                                }
                                              },
                                      ),
                                  ],
                                ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  22,
                                  8,
                                  22,
                                  16,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (widget.feed == NeteaseFeed.podcasts)
                                      _PodcastNavigation(),
                                    if (widget.feed ==
                                        NeteaseFeed.podcastPrograms)
                                      NeteaseResourceActions(
                                        item: NeteaseItem(
                                          id: widget.id,
                                          name: widget.title ?? '播客',
                                          kind: NeteaseEntity.podcast,
                                        ),
                                      ),
                                    if (_items.any((i) => i.track != null))
                                      _trackControls(tracks),
                                    if (widget.feed == NeteaseFeed.cloud)
                                      BetaGlassButton(
                                        onPressed: _writing ? null : _upload,
                                        child: Text(
                                          _writing ? '正在处理…' : '上传音乐到网易云云盘',
                                        ),
                                      ),
                                    if (widget.feed == NeteaseFeed.mvs)
                                      MusicFilterDropdown(
                                        key: const ValueKey('mv-area-dropdown'),
                                        value: _area == 'ALL' ? '全部' : _area,
                                        options: const [
                                          '全部',
                                          '内地',
                                          '港台',
                                          '欧美',
                                          '日本',
                                          '韩国',
                                        ],
                                        onChanged: _busy
                                            ? null
                                            : (area) {
                                                _area = area;
                                                _load(reset: true);
                                              },
                                      ),
                                    if ({
                                      NeteaseFeed.albums,
                                      NeteaseFeed.artists,
                                    }.contains(widget.feed))
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          for (final area
                                              in widget.feed ==
                                                      NeteaseFeed.artists
                                                  ? ['华语', '欧美', '韩国', '日本']
                                                  : widget.feed ==
                                                        NeteaseFeed.mvs
                                                  ? [
                                                      '全部',
                                                      '内地',
                                                      '港台',
                                                      '欧美',
                                                      '日本',
                                                      '韩国',
                                                    ]
                                                  : [
                                                      '全部',
                                                      '华语',
                                                      '欧美',
                                                      '日本',
                                                      '韩国',
                                                    ])
                                            BetaSelectionChip(
                                              label: Text(area),
                                              selected:
                                                  widget.feed ==
                                                      NeteaseFeed.artists
                                                  ? _artistArea ==
                                                        [
                                                              '华语',
                                                              '欧美',
                                                              '韩国',
                                                              '日本',
                                                            ].indexOf(area) +
                                                            1
                                                  : _area ==
                                                        (widget.feed ==
                                                                NeteaseFeed
                                                                    .albums
                                                            ? {
                                                                '全部': 'ALL',
                                                                '华语': 'ZH',
                                                                '欧美': 'EA',
                                                                '日本': 'JP',
                                                                '韩国': 'KR',
                                                              }[area]
                                                            : area),
                                              onSelected: _busy
                                                  ? null
                                                  : (_) {
                                                      if (widget.feed ==
                                                          NeteaseFeed.artists) {
                                                        _artistArea =
                                                            [
                                                              '华语',
                                                              '欧美',
                                                              '韩国',
                                                              '日本',
                                                            ].indexOf(area) +
                                                            1;
                                                      } else {
                                                        _area =
                                                            widget.feed ==
                                                                NeteaseFeed
                                                                    .albums
                                                            ? {
                                                                '全部': 'ALL',
                                                                '华语': 'ZH',
                                                                '欧美': 'EA',
                                                                '日本': 'JP',
                                                                '韩国': 'KR',
                                                              }[area]!
                                                            : area;
                                                      }
                                                      _load(reset: true);
                                                    },
                                            ),
                                        ],
                                      ),
                                    if (_writing)
                                      const Center(
                                        child: MusicActivityIndicator(
                                          independent: true,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        }
                        if (index == _items.length + 1) {
                          if (_busy) {
                            // These feeds use the same artwork/title rows as
                            // their loaded content. The enclosing page owns one
                            // shared sweep, including the pagination frontier.
                            return MusicSkeletonLoading(
                              key: ValueKey(
                                'feed-loading-${widget.feed.name}-${_items.length}',
                              ),
                              label:
                                  widget.title ??
                                  NeteaseFeaturesRepository.titles[widget
                                      .feed] ??
                                  '内容',
                              onRetry: () => _load(reset: _items.isEmpty),
                              child: ArtworkLoadingScope(
                                child: MusicSkeletonRows(
                                  count: _items.isEmpty ? 6 : 2,
                                ),
                              ),
                            );
                          }
                          if (_error != null) {
                            return EditorialEmpty(
                              _error!,
                              onRetry: () => _load(reset: _items.isEmpty),
                            );
                          }
                          return _items.isEmpty
                              ? EditorialEmpty(
                                  '暂无${widget.title ?? NeteaseFeaturesRepository.titles[widget.feed] ?? '内容'}',
                                )
                              : _more
                              ? const SizedBox(height: 12)
                              : const MusicListEnd();
                        }
                        final item = _items[index - 1];
                        if (item.track != null) {
                          final episode = item.kind == NeteaseEntity.program;
                          return Column(
                            children: [
                              EditorialTrackRow(
                                track: item.track!,
                                contextTracks: tracks,
                                desktopTrailing: _desktopPodcast && episode
                                    ? IconButton(
                                        tooltip: '节目评论',
                                        icon: const Icon(
                                          CupertinoIcons.chat_bubble_text,
                                          size: 17,
                                        ),
                                        onPressed: _guest
                                            ? null
                                            : () => _openEpisodeComments(item),
                                      )
                                    : null,
                                showDesktopAlbum: !_desktopPodcast,
                                menuActions: [
                                  if (isWindowsDesktop &&
                                      widget.feed == NeteaseFeed.cloud &&
                                      !_writing)
                                    SongMenuExtraAction(
                                      '从云盘删除',
                                      CupertinoIcons.trash,
                                      () => _deleteCloud(item),
                                      destructive: true,
                                    ),
                                ],
                              ),
                              if (!isWindowsDesktop &&
                                  widget.feed == NeteaseFeed.cloud)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed: _writing
                                        ? null
                                        : () => _deleteCloud(item),
                                    child: const Text('从云盘删除'),
                                  ),
                                ),
                              if (episode && !_desktopPodcast)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed: () => _openEpisodeComments(item),
                                    child: const Text('节目评论'),
                                  ),
                                ),
                            ],
                          );
                        }
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 8,
                          ),
                          leading: PlaylistPlayCountOverlay(
                            count: item.playCount,
                            compact: true,
                            child: NeteaseItemArtwork(
                              key: ValueKey(
                                'netease-item-art-${item.kind.name}-${item.id}',
                              ),
                              item: item,
                            ),
                          ),
                          title: Text(item.name),
                          subtitle: item.subtitle.isEmpty
                              ? null
                              : Text(
                                  item.subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          trailing: const Icon(
                            CupertinoIcons.chevron_right,
                            size: 16,
                          ),
                          onTap: () => openNeteaseItem(
                            context,
                            item,
                            compactAlbumActions: const {
                              NeteaseFeed.albums,
                              NeteaseFeed.newestAlbums,
                              NeteaseFeed.topAlbums,
                            }.contains(widget.feed),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Real collection state is read before enabling mutations. No optimistic
/// bookmark can claim success if the upstream rejected or timed out the write.
class NeteaseResourceActions extends ConsumerStatefulWidget {
  const NeteaseResourceActions({
    required this.item,
    this.onComments,
    this.onDownload,
    this.showDownload = false,
    this.compactArtist = false,
    this.compactPodcast = false,
    this.inHeaderMenu = false,
    super.key,
  });
  final NeteaseItem item;
  final VoidCallback? onComments;
  final VoidCallback? onDownload;
  final bool showDownload;
  final bool compactArtist;
  final bool compactPodcast;
  final bool inHeaderMenu;
  @override
  ConsumerState<NeteaseResourceActions> createState() =>
      _NeteaseResourceActionsState();
}

class NeteaseLibraryLinks extends StatelessWidget {
  const NeteaseLibraryLinks({this.section, super.key});
  final NeteaseLibrarySection? section;
  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: [
        for (final feed
            in section == null
                ? [
                    NeteaseFeed.likedAlbums,
                    NeteaseFeed.likedArtists,
                    NeteaseFeed.likedMvs,
                    NeteaseFeed.cloud,
                    NeteaseFeed.recentSongs,
                    NeteaseFeed.recentPlaylists,
                    NeteaseFeed.recentAlbums,
                    NeteaseFeed.week,
                    NeteaseFeed.allTime,
                    NeteaseFeed.subscribedPodcasts,
                  ]
                : neteaseLibrarySectionFeeds[section]!)
          ListTile(
            contentPadding: section == null
                ? null
                : const EdgeInsets.symmetric(horizontal: 24),
            minLeadingWidth: section == null ? null : 26,
            horizontalTitleGap: section == null ? null : 18,
            title: Text(
              NeteaseFeaturesRepository.titles[feed]!,
              style: section == null
                  ? null
                  : const TextStyle(
                      fontSize: MusicTypography.bodySize,
                      fontWeight: MusicTypography.titleWeight,
                    ),
            ),
            leading: Icon(
              feed == NeteaseFeed.cloud
                  ? CupertinoIcons.cloud
                  : feed == NeteaseFeed.likedMvs
                  ? CupertinoIcons.play_rectangle
                  : CupertinoIcons.music_note_list,
              color: section == null
                  ? null
                  : Theme.of(context).colorScheme.primary,
            ),
            trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
            onTap: () => openNeteaseFeed(context, feed),
          ),
        if (section == null || section == NeteaseLibrarySection.playlists)
          ListTile(
            contentPadding: section == null
                ? null
                : const EdgeInsets.symmetric(horizontal: 24),
            minLeadingWidth: section == null ? null : 26,
            horizontalTitleGap: section == null ? null : 18,
            title: Text(
              '导入歌单',
              style: section == null
                  ? null
                  : const TextStyle(
                      fontSize: MusicTypography.bodySize,
                      fontWeight: MusicTypography.titleWeight,
                    ),
            ),
            leading: Icon(
              CupertinoIcons.doc_text,
              color: section == null
                  ? null
                  : Theme.of(context).colorScheme.primary,
            ),
            trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
            onTap: () => Navigator.of(context).push(
              MestingPageRoute<void>(
                builder: (_) => const NeteasePlaylistImportPage(),
              ),
            ),
          ),
        NeteaseFullNavigation(
          tab: '音乐库',
          categories: section == null || section == NeteaseLibrarySection.other
              ? null
              : {
                  for (final entry in neteaseLibraryCategorySections.entries)
                    if (entry.value == section) entry.key,
                },
          excludedCategories: section == NeteaseLibrarySection.other
              ? neteaseLibraryCategorySections.keys.toSet()
              : const {},
          showHeading:
              section == null || section == NeteaseLibrarySection.other,
          heading: section == NeteaseLibrarySection.other ? '更多音乐库功能' : '网易云专区',
          grouped: section == null,
          categoryLabels: section == null
              ? const {}
              : const {
                  '历史与听歌报告': '记录与报告管理',
                  '歌单与收藏': '歌单与收藏管理',
                  '资料与收藏概览': '收藏概览',
                },
        ),
      ],
    );
    return section != null
        ? content
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
            child: PlatformPanel(padding: EdgeInsets.zero, child: content),
          );
  }
}

class NeteaseAccountPanel extends ConsumerStatefulWidget {
  const NeteaseAccountPanel({super.key});
  @override
  ConsumerState<NeteaseAccountPanel> createState() =>
      _NeteaseAccountPanelState();
}

class _NeteaseAccountPanelState extends ConsumerState<NeteaseAccountPanel> {
  bool _busy = false;
  String? _result;
  @override
  Widget build(BuildContext context) => PlatformPanel(
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BetaGlassButton(
          onPressed: () => Navigator.of(context).push(
            MestingPageRoute<void>(
              builder: (_) => const NeteaseMembershipPage(),
            ),
          ),
          child: const Text('我的会员 · 至尊SVIP'),
        ),
        const SizedBox(height: 12),
        BetaGlassButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  try {
                    final message = await ref
                        .read(neteaseFeaturesProvider)
                        .signIn();
                    if (mounted) setState(() => _result = message);
                  } catch (e) {
                    if (context.mounted) showPlatformFailure(context, e);
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          child: Text(_busy ? '正在签到…' : '网易云每日签到'),
        ),
        if (_result != null)
          Padding(padding: const EdgeInsets.all(10), child: Text(_result!)),
        TextButton(
          onPressed: () => openNeteaseFeed(context, NeteaseFeed.week),
          child: const Text('网易云听歌排行'),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final feed in [NeteaseFeed.follows, NeteaseFeed.followers])
              TextButton(
                onPressed: () => openNeteaseFeed(context, feed),
                child: Text(NeteaseFeaturesRepository.titles[feed]!),
              ),
          ],
        ),
        const NeteaseFullNavigation(tab: '我的'),
      ],
    ),
  );
}

class _NeteaseResourceActionsState
    extends ConsumerState<NeteaseResourceActions> {
  bool? _subscribed;
  bool _busy = false;
  String? _error;
  late final String? _owner, _token;
  bool get _current =>
      ref.read(usesNeteaseProvider) &&
      ref.read(platformAccountProvider).value?.ownerId == _owner &&
      ref.read(platformAccountProvider).value?.token == _token;
  @override
  void initState() {
    super.initState();
    final a = ref.read(platformAccountProvider).value;
    _owner = a?.ownerId;
    _token = a?.token;
    Future.microtask(_read);
  }

  Future<void> _read() async {
    if (!_current) return;
    try {
      final value = await ref
          .read(neteaseFeaturesProvider)
          .subscribed(widget.item);
      if (mounted && _current) {
        setState(() {
          _subscribed = value;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted && _current) setState(() => _error = '收藏状态读取失败，点击重试');
    }
  }

  Future<void> _toggle() async {
    if (_busy || !_current) return;
    if (_subscribed == null) {
      await _read();
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(neteaseFeaturesProvider)
          .subscribe(widget.item, !_subscribed!);
      if (mounted && _current) setState(() => _subscribed = !_subscribed!);
    } catch (e) {
      if (mounted) showPlatformFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _more() => Navigator.of(context).push(
    MestingPageRoute<void>(
      builder: (_) => NeteaseFullHubPage(
        entityKind: widget.item.kind.name,
        seed: {
          'id': widget.item.id,
          'pid': widget.item.id,
          'ids': widget.item.id,
        },
      ),
    ),
  );

  void _comments() {
    if (widget.onComments == null && widget.item.kind == NeteaseEntity.mv) {
      Navigator.of(context, rootNavigator: true).push(
        MestingPageRoute<void>(
          builder: (_) => LinkedMvCommentsPage(
            mvId: widget.item.id,
            track: Track(
              id: 'netease_mv_${widget.item.id}',
              title: widget.item.name,
              artist: widget.item.subtitle,
              album: '',
              duration: Duration.zero,
              audioAsset: '',
              coverAsset: widget.item.cover,
              lyricsAsset: '',
              source: TrackSource.netease,
            ),
          ),
        ),
      );
      return;
    }
    if (widget.onComments != null) {
      widget.onComments!();
      return;
    }
    final account = ref.read(platformAccountProvider).value;
    if (account == null || !_current) return;
    Navigator.of(context).push(
      MestingPageRoute<void>(
        builder: (_) => PlatformCommentsPage(
          resource: PlatformCommentResource(
            kind: widget.item.kind == NeteaseEntity.mv
                ? PlatformCommentKind.mv
                : widget.item.kind == NeteaseEntity.album
                ? PlatformCommentKind.album
                : PlatformCommentKind.playlist,
            id: widget.item.id,
            name: widget.item.name,
          ),
          repository: NeteaseCommentsRepository(
            ref.read(musicPlatformApiProvider),
            account,
            ref.read(neteaseMusicRepositoryProvider),
          ),
        ),
      ),
    );
  }

  /// Compact labels keep all four operations in one row on narrow phones.
  /// The complete purpose/state remains available through tooltip/semantics.
  Widget _action(
    String id,
    String title,
    String label,
    IconData icon,
    VoidCallback? action,
  ) {
    final compact = widget.compactArtist || widget.compactPodcast;
    final button = Tooltip(
      message: label,
      child: BetaGlassButton(
        key: ValueKey('resource-action-$id'),
        label: label,
        onPressed: action,
        height: compact ? 38 : 52,
        horizontalPadding: compact ? 12 : 3,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 20,
              color: !isWindowsDesktop && id == 'more'
                  ? BetaAppearance.neteaseMenuDots
                  : null,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: MusicTypography.captionSize),
              ),
            ),
          ],
        ),
      ),
    );
    return compact ? button : Expanded(child: button);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(platformAccountProvider);
    if (!_current) return const SizedBox.shrink();
    final hasComments = {
      NeteaseEntity.mv,
      NeteaseEntity.album,
      NeteaseEntity.playlist,
    }.contains(widget.item.kind);
    final saveLabel = _busy
        ? '正在保存…'
        : _error ??
              (_subscribed == null
                  ? '读取收藏状态，点击重试'
                  : _subscribed!
                  ? (widget.item.kind == NeteaseEntity.artist ? '取消关注' : '取消收藏')
                  : widget.item.kind == NeteaseEntity.artist
                  ? '关注歌手'
                  : '收藏');
    if (widget.inHeaderMenu) {
      PopupMenuItem<VoidCallback> entry(
        String text,
        IconData icon,
        VoidCallback run, {
        bool enabled = true,
      }) => PopupMenuItem<VoidCallback>(
        value: run,
        enabled: enabled,
        child: Row(
          children: [
            Icon(icon, size: 18),
            const SizedBox(width: 10),
            Flexible(child: Text(text)),
          ],
        ),
      );
      return BetaPopupMenuButton<VoidCallback>(
        key: const ValueKey('netease-album-actions-menu'),
        tooltip: '专辑操作',
        width: 38,
        desktopMenuWidth: 174,
        overArtwork: false,
        profileMotion: true,
        icon: const Icon(CupertinoIcons.ellipsis),
        onSelected: (run) => run(),
        itemBuilder: (_) => [
          entry(
            _subscribed == true ? '取消收藏' : '收藏',
            _subscribed == true
                ? CupertinoIcons.bookmark_fill
                : CupertinoIcons.bookmark,
            _toggle,
            enabled: !_busy,
          ),
          entry('更多', CupertinoIcons.ellipsis, _more),
          entry('评论', CupertinoIcons.chat_bubble_text, _comments),
        ],
      );
    }
    final save = _action(
      'save',
      _busy
          ? '保存中'
          : _subscribed == true
          ? widget.item.kind == NeteaseEntity.artist
                ? '已关注'
                : '已收藏'
          : widget.item.kind == NeteaseEntity.artist
          ? '关注'
          : '收藏',
      saveLabel,
      _subscribed == true
          ? CupertinoIcons.bookmark_fill
          : CupertinoIcons.bookmark,
      _busy ? null : _toggle,
    );
    final more = _action(
      'more',
      '更多',
      '更多相关功能',
      CupertinoIcons.ellipsis,
      _more,
    );
    // The desktop artist masthead supplies navigation and the playback action.
    if (widget.compactArtist) {
      return Wrap(spacing: 8, runSpacing: 8, children: [save, more]);
    }
    if (widget.compactPodcast) {
      return Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          save,
          if (widget.showDownload)
            _action(
              'download',
              '下载已加载歌曲',
              '下载已加载歌曲',
              CupertinoIcons.arrow_down_circle,
              widget.onDownload,
            ),
          more,
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            key: const ValueKey('netease-resource-action-row'),
            children: [
              save,
              const SizedBox(width: 8),
              more,
              if (hasComments) ...[
                const SizedBox(width: 8),
                _action(
                  'comments',
                  '评论',
                  widget.item.kind == NeteaseEntity.mv
                      ? 'MV 评论'
                      : widget.item.kind == NeteaseEntity.album
                      ? '专辑评论'
                      : '歌单评论',
                  CupertinoIcons.chat_bubble_text,
                  _comments,
                ),
              ],
              if (widget.showDownload) ...[
                const SizedBox(width: 8),
                _action(
                  'download',
                  '下载',
                  '下载已加载歌曲',
                  CupertinoIcons.arrow_down_circle,
                  widget.onDownload,
                ),
              ],
            ],
          ),
          if (widget.item.kind == NeteaseEntity.artist) ...[
            const SizedBox(height: 8),
            _ArtistNavigation(id: widget.item.id),
          ],
          if (widget.item.kind == NeteaseEntity.mv)
            TextButton(
              onPressed: () => openNeteaseFeed(
                context,
                NeteaseFeed.similarMvs,
                id: widget.item.id,
              ),
              child: const Text('相似 MV'),
            ),
        ],
      ),
    );
  }
}

/// One compact row normally, two columns for large text/narrow windows. Full
/// destination names remain in semantics rather than taking four header rows.
class _ArtistNavigation extends StatelessWidget {
  const _ArtistNavigation({required this.id});
  final String id;
  static const entries = {
    NeteaseFeed.artistSongs: '歌曲',
    NeteaseFeed.artistAlbums: '专辑',
    NeteaseFeed.artistMvs: 'MV',
    NeteaseFeed.similarArtists: '相似歌手',
  };
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final large = MediaQuery.textScalerOf(context).scale(14) > 18;
      final columns = box.maxWidth < 280 || large ? 2 : 4;
      final width = (box.maxWidth - (columns - 1) * 4) / columns;
      return Wrap(
        key: const ValueKey('artist-navigation-compact'),
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final entry in entries.entries)
            SizedBox(
              width: width,
              child: Tooltip(
                message: NeteaseFeaturesRepository.titles[entry.key]!,
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => openNeteaseFeed(context, entry.key, id: id),
                  child: Text(entry.value, maxLines: 1),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// A single compact navigation row; menu entries retain the original routes.
class _PodcastNavigation extends StatelessWidget {
  static const feeds = [
    NeteaseFeed.podcastCategories,
    NeteaseFeed.podcastToday,
    NeteaseFeed.podcastPersonal,
    NeteaseFeed.podcastTop,
    NeteaseFeed.recommendedPrograms,
    NeteaseFeed.subscribedPodcasts,
    NeteaseFeed.recentPodcasts,
  ];
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final textStyle =
          TextButtonTheme.of(context).style?.textStyle?.resolve({}) ??
          Theme.of(context).textTheme.labelLarge;
      // Fit the actual labels, including accessibility text scaling. Equal
      // width cells could clip the longest entry even on a wide tablet.
      var requiredWidth = 0.0;
      for (final feed in feeds) {
        final painter = TextPainter(
          text: TextSpan(
            text: NeteaseFeaturesRepository.titles[feed]!,
            style: textStyle,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        requiredWidth += painter.width + 24;
        painter.dispose();
      }
      if (requiredWidth <= box.maxWidth) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final feed in feeds)
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: () => openNeteaseFeed(context, feed),
                child: Text(
                  NeteaseFeaturesRepository.titles[feed]!,
                  maxLines: 1,
                ),
              ),
          ],
        );
      }
      return BetaChoiceField<NeteaseFeed>(
        key: const ValueKey('podcast-navigation-menu'),
        isExpanded: true,
        decoration: const InputDecoration(
          hintText: '播客分类与推荐',
          contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        ),
        items: [
          for (final feed in feeds)
            DropdownMenuItem(
              value: feed,
              child: Text(NeteaseFeaturesRepository.titles[feed]!, maxLines: 1),
            ),
        ],
        onChanged: (feed) {
          if (feed != null) openNeteaseFeed(context, feed);
        },
      );
    },
  );
}
