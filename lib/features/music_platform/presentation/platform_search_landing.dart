import '../../../shared/widgets/playlist_play_count_badge.dart';
import '../../../shared/widgets/collection_track_search.dart';
import '../../../shared/widgets/playlist_loading.dart';
import 'platform_collection_play.dart';
import 'platform_public_playlist_header.dart';
import 'library_collection_masthead.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import '../../player/presentation/beta_playback_actions.dart';
import 'platform_feedback.dart';
import 'platform_display_snapshots.dart';
import 'retained_platform_snapshot.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/music_list_footer.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/route_settled_content.dart';
import 'dart:convert';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/automatic_song_paging.dart';
import '../../../core/audio/playback_mode.dart';
import '../../../core/platform/windows_desktop.dart';
import 'package:flutter/material.dart';
import '../../../shared/widgets/music_activity_indicator.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../../../core/cache/cached_browse_loader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../experience/presentation/editorial_widgets.dart';
import '../../search/search_providers.dart';
import '../data/platform_explore.dart';
import '../music_platform_providers.dart';
import '../platform_recommendation_providers.dart';
import 'platform_design.dart';
import 'platform_ranking_header.dart';
import 'apple_hot_search.dart';
import '../data/music_platform_api.dart';
import '../data/platform_recommendations.dart';
import '../platform_explore_providers.dart';
import '../platform_backend_providers.dart';
import '../qishui/qishui_discovery_sections.dart';
import '../qishui/qishui_discovery_catalog.dart';
import '../qishui/qishui_desktop_sections.dart';
import '../../../app/windows/windows_qishui_colors.dart';
import '../qishui/qishui_providers.dart';
import '../domain/platform_session.dart';
import '../guest_platform.dart';
import '../guest_catalogue.dart';
import '../netease/netease_features_page.dart';
import '../netease/netease_features_repository.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../themes/music_typography.dart';
export '../platform_explore_providers.dart';

/// Search history, real keyword boards, then upstream music exploration. A
/// keyword opens search; it is never presented as a directly playable song.
class PlatformSearchLanding extends ConsumerStatefulWidget {
  const PlatformSearchLanding({required this.onSearch, super.key});
  final ValueChanged<String> onSearch;
  @override
  ConsumerState<PlatformSearchLanding> createState() =>
      _PlatformSearchLandingState();
}

class _PlatformSearchLandingState extends ConsumerState<PlatformSearchLanding> {
  static const _hotSlot = 'desktop-search-hot';
  static const _sodaSlot = 'desktop-search-qishui-charts';
  bool _refreshing = false;
  String? _refreshStatus;

  @override
  void initState() {
    super.initState();
    if (!isWindowsDesktop) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Reopening a warm page reevaluates the observed browse responses. The
      // shared cache observes its refresh interval and updates in background.
      void recheck<T>(FutureProvider<T> provider) {
        if (ref.exists(provider) && ref.read(provider).hasValue) {
          ref.invalidate(provider);
        }
      }

      if (ref.read(qishuiNavigationProvider)) {
        recheck(
          qishuiDiscoveryChartsProvider(
            ref.read(activeGuestPlatformProvider) == MusicPlatform.qishui,
          ),
        );
      } else {
        recheck(platformHotSearchProvider);
        for (final kind in _exploreKinds(ref.read(usesNeteaseProvider))) {
          recheck(platformExploreProvider(kind));
        }
      }
    });
  }

  Iterable<PlatformExploreKind> _exploreKinds(bool netease) =>
      PlatformExploreKind.values.where(
        (kind) =>
            !netease ||
            (kind != PlatformExploreKind.scene &&
                kind != PlatformExploreKind.theme),
      );

  PlatformDisplayOwner _owner() => platformDisplayOwner(
    ref.watch(platformAccountProvider).value,
    guest: ref.watch(activeGuestPlatformProvider),
  );

  Future<void> _refreshHotSearch() async {
    if (_refreshing) return;
    final previous = ref.read(platformHotSearchProvider).value;
    final owner = ref.read(platformAccountProvider).value?.ownerId;
    setState(() {
      _refreshing = true;
      _refreshStatus = null;
    });
    try {
      final fresh = await ref.refresh(platformHotSearchProvider.future);
      if (!mounted ||
          ref.read(platformAccountProvider).value?.ownerId != owner) {
        return;
      }
      // Server ranks stay authoritative: identical results are a successful
      // refresh, not a reason to shuffle songs merely to produce movement.
      String signature(List<PlatformHotSearchBoard> items) => jsonEncode([
        for (final board in items) [board.name, board.keywords],
      ]);
      setState(
        () => _refreshStatus =
            isWindowsDesktop && fresh.isEmpty && previous?.isNotEmpty == true
            ? '未收到新热搜，已保留原榜单'
            : previous != null && signature(previous) == signature(fresh)
            ? '已是最新热搜'
            : '热搜已更新',
      );
      showMusicNotice(
        context,
        icon: Icons.check_rounded,
        title: _refreshStatus!,
        message: '',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _refreshStatus = previous?.isNotEmpty == true
              ? '刷新失败，已保留原榜单，请重试'
              : '刷新失败，请重试',
        );
        showMusicNotice(
          context,
          icon: Icons.error_outline_rounded,
          title: _refreshStatus!,
          message: '',
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Widget _qishuiDesktop(BuildContext context, bool guest) {
    final provider = qishuiDiscoveryChartsProvider(guest);
    final charts = ref.watch(provider);
    final accent = qishuiWindowsColors(Theme.of(context).brightness).accent;
    final music = ref.watch(
      guest ? guestQishuiRepositoryProvider : qishuiRepositoryProvider,
    );
    // Soda's verified catalogue supplies ranked songs. Preserve that
    // provenance and upstream ordering when using them as search shortcuts.
    List<String> keywords(List<QishuiChart> groups) {
      final chart =
          groups.where((group) => group.title.contains('热歌')).firstOrNull ??
          groups.firstOrNull;
      final tracks = chart?.tracks ?? const <Track>[];
      return tracks
          .map((track) => track.title.trim())
          .where((title) => title.isNotEmpty)
          .toSet()
          .take(10)
          .toList();
    }

    Future<void> refresh() async {
      if (_refreshing) return;
      setState(() => _refreshing = true);
      final scope = music.api.browseScope;
      final cache = music.api.browseCache;
      if (scope != null) cache.revalidateScope(scope);
      try {
        await ref.refresh(provider.future).then<void>((_) {});
        if (scope != null) await cache.settleRefreshes(scope);
      } on Object {
        // The provider owns the inline retry state.
      } finally {
        if (mounted) setState(() => _refreshing = false);
      }
    }

    final ranked = charts.whenData(keywords);
    final warm =
        ref
            .read(platformDisplaySnapshotsProvider)
            .read<List<String>>(_owner(), _sodaSlot) !=
        null;
    final retry = TextButton(
      onPressed: refresh,
      child: const Text('榜单热歌暂不可用，点击重试'),
    );
    final trending = QishuiDesktopCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QishuiDesktopHeading(
            '榜单热歌',
            action: IconButton(
              tooltip: '刷新榜单热歌',
              onPressed: _refreshing ? null : refresh,
              icon: _refreshing
                  ? const SizedBox.square(
                      dimension: 19,
                      child: MusicActivityIndicator(
                        strokeWidth: 2,
                        independent: true,
                      ),
                    )
                  : const Icon(Icons.refresh),
            ),
          ),
          RetainedPlatformSnapshot<List<String>>(
            cacheKey: _sodaSlot,
            value: ranked,
            canReplace: (items) => items.isNotEmpty,
            loading: () => const MusicSkeletonRows(
              count: 3,
              rowHeight: 38,
              artwork: false,
            ),
            error: (_, _) => retry,
            data: (ranked) => ranked.isEmpty
                ? retry
                : LayoutBuilder(
                    builder: (context, bounds) {
                      Widget rows(int start, int end) => Column(
                        children: [
                          for (var rank = start; rank < end; rank++)
                            ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              minLeadingWidth: 21,
                              minTileHeight: 34,
                              leading: Text(
                                '${rank + 1}',
                                style: TextStyle(
                                  color: rank < 3
                                      ? accent
                                      : Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              title: Text(
                                ranked[rank],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => widget.onSearch(ranked[rank]),
                            ),
                        ],
                      );
                      if (bounds.maxWidth < 385 || ranked.length < 4) {
                        return rows(0, ranked.length);
                      }
                      final midpoint = (ranked.length + 1) ~/ 2;
                      return Row(
                        spacing: 14,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: rows(0, midpoint)),
                          Expanded(child: rows(midpoint, ranked.length)),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
    return ListView(
      key: ValueKey(('desktop-qishui-search', guest, music.credential)),
      padding: BetaContentInsets.musicPaddingOf(
        context,
        const EdgeInsets.fromLTRB(14, 12, 14, 24),
      ),
      children: [
        QishuiDesktopPair(
          first: trending,
          second: QishuiDesktopCard(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: MusicSearchHistory(onSearch: widget.onSearch, stacked: true),
          ),
        ),
        const SizedBox(height: 23),
        RouteSettledContent(
          showImmediately: warm,
          builder: (_) => QishuiDiscoverySections(guest: guest, search: true),
          placeholder: const MusicSkeletonCovers(width: 132, height: 190),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop = isWindowsDesktop;
    if (desktop && ref.watch(qishuiNavigationProvider)) {
      return _qishuiDesktop(
        context,
        ref.watch(activeGuestPlatformProvider) == MusicPlatform.qishui,
      );
    }
    final boards = ref.watch(platformHotSearchProvider);
    final kinds = _exploreKinds(ref.watch(usesNeteaseProvider));
    final owner = desktop ? _owner() : null;
    final saved = desktop ? ref.read(platformDisplaySnapshotsProvider) : null;
    final warmShelves =
        owner != null &&
        kinds.any(
          (kind) =>
              saved!
                  .read<List<PlatformExploreItem>>(
                    owner,
                    _ExploreSection.slot(kind),
                  )
                  ?.isNotEmpty ==
              true,
        );
    Widget heading([Widget? pagination]) => Row(
      children: [
        Text('热门搜索', style: Theme.of(context).textTheme.titleLarge),
        const Spacer(),
        IconButton(
          tooltip: '刷新热门搜索',
          onPressed: _refreshing ? null : _refreshHotSearch,
          icon: _refreshing
              ? const SizedBox.square(
                  dimension: 20,
                  child: MusicActivityIndicator(
                    strokeWidth: 2,
                    independent: true,
                  ),
                )
              : const Icon(Icons.refresh),
        ),
        ?pagination,
      ],
    );
    Widget section(Widget content) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [heading(), content],
    );
    Widget loading() => section(
      MusicSkeletonLoading(
        label: '热门搜索',
        onRetry: () => ref.invalidate(platformHotSearchProvider),
        child: MusicSkeletonRows(
          count: desktop ? 2 : 4,
          artwork: false,
          rowHeight: desktop ? 36 : 46,
        ),
      ),
    );
    Widget error(Object _, StackTrace stack) => section(
      EditorialEmpty(
        '热搜暂时无法加载',
        onRetry: () => ref.invalidate(platformHotSearchProvider),
      ),
    );
    Widget data(List<PlatformHotSearchBoard> items) {
      if (items.isEmpty) {
        return section(
          EditorialEmpty(
            '平台暂未返回热搜',
            onRetry: () => ref.invalidate(platformHotSearchProvider),
          ),
        );
      }
      final rankings = AppleHotSearchBoards(
        boards: items,
        onSearch: widget.onSearch,
        header: desktop ? heading : null,
      );
      return desktop ? rankings : section(rankings);
    }

    final hotSearch = desktop
        ? RetainedPlatformSnapshot(
            cacheKey: _hotSlot,
            value: boards,
            canReplace: (items) => items.isNotEmpty,
            loading: loading,
            error: error,
            data: data,
          )
        : boards.when(
            skipError: true,
            loading: loading,
            error: error,
            data: data,
          );
    return ListView(
      padding: BetaContentInsets.musicPaddingOf(
        context,
        desktop
            ? const EdgeInsets.fromLTRB(14, 12, 14, 22)
            : const EdgeInsets.fromLTRB(22, 20, 22, 190),
      ),
      children: [
        MusicSearchHistory(onSearch: widget.onSearch),
        hotSearch,
        if (desktop) const Divider(height: 22),
        SizedBox(height: desktop ? 8 : 28),
        RouteSettledContent(
          // History/hot keywords stay immediately available. Cold optional
          // shelves start only after the enclosing search slide has landed.
          showImmediately: warmShelves,
          builder: (_) => Column(
            children: [for (final kind in kinds) _ExploreSection(kind: kind)],
          ),
          placeholder: const MusicSkeletonCovers(width: 132, height: 190),
        ),
      ],
    );
  }
}

/// History actions share the same typography and account-scoped store.
class MusicSearchHistory extends ConsumerWidget {
  const MusicSearchHistory({
    required this.onSearch,
    this.stacked = false,
    super.key,
  });
  final ValueChanged<String> onSearch;
  final bool stacked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(
      musicSearchControllerProvider.select((s) => s.recentSearches),
    );
    if (history.isEmpty && !stacked) return const SizedBox.shrink();
    final title = Text('搜索历史', style: Theme.of(context).textTheme.titleMedium);
    final clear = TextButton(
      onPressed: () => ref
          .read(musicSearchControllerProvider.notifier)
          .clearRecentSearches(),
      child: const Text('清空'),
    );
    final chips = [
      for (final word in history)
        ActionChip(label: Text(word), onPressed: () => onSearch(word)),
    ];
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QishuiDesktopHeading('搜索历史', action: history.isEmpty ? null : clear),
          if (history.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text('暂无搜索记录'),
            )
          else
            Wrap(spacing: 8, runSpacing: 6, children: chips),
        ],
      );
    }
    if (isWindowsDesktop) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Row(
          spacing: 12,
          children: [
            title,
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(spacing: 8, children: chips),
              ),
            ),
            clear,
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [title, const Spacer(), clear]),
        Wrap(spacing: 8, children: chips),
        const SizedBox(height: 22),
      ],
    );
  }
}

class _ExploreSection extends ConsumerWidget {
  const _ExploreSection({required this.kind});
  final PlatformExploreKind kind;
  static String slot(PlatformExploreKind kind) =>
      'desktop-search-explore-${kind.name}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = platformExploreProvider(kind);
    final value = ref.watch(provider);
    Widget loading() => MusicSkeletonLoading(
      label: kind.label,
      onRetry: () => ref.invalidate(platformExploreProvider(kind)),
      child: const MusicSkeletonCovers(width: 132, height: 190),
    );
    Widget error(Object error, StackTrace stack) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${kind.label}暂时未能加载${error is MusicPlatformException ? '\n${error.message}' : ''}',
            ),
          ),
          TextButton(
            onPressed: () => ref.invalidate(platformExploreProvider(kind)),
            child: const Text('重试'),
          ),
        ],
      ),
    );
    Widget data(List<PlatformExploreItem> items) => items.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: EdgeInsets.only(bottom: isWindowsDesktop ? 36 : 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(kind.label, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                if (kind == PlatformExploreKind.scene)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in items) Chip(label: Text(item.title)),
                    ],
                  )
                else
                  _cards(context, items),
              ],
            ),
          );
    if (!isWindowsDesktop) {
      return value.when(loading: loading, error: error, data: data);
    }
    return RetainedPlatformSnapshot(
      value: value,
      cacheKey: slot(kind),
      canReplace: (items) => items.isNotEmpty,
      artwork: (items) => items.map((item) => item.cover),
      loading: loading,
      error: error,
      data: data,
    );
  }

  Widget _cards(BuildContext context, List<PlatformExploreItem> items) {
    // Reserve two caption lines, including fractional line-height rounding.
    final captionHeight =
        10 +
        2 *
            MediaQuery.textScalerOf(
              context,
            ).scale(MusicTypography.subheadlineSize) *
            MusicTypography.subheadline.height!;
    return LayoutBuilder(
      builder: (context, bounds) {
        if (isWindowsDesktop && bounds.maxWidth >= 720) {
          const gap = 18.0;
          // A wide window gets fewer cards across and continues down the page.
          // Cap the shelf width so ultrawide screens still wrap at useful sizes.
          final width = bounds.maxWidth.clamp(0.0, 2180.0);
          final columns = ((width + gap) / 188).floor();
          final tileSize = (width - gap * (columns - 1)) / columns;
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: width,
              child: GridView.builder(
                primary: false,
                physics: const NeverScrollableScrollPhysics(),
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: gap,
                  mainAxisSpacing: gap,
                  mainAxisExtent: tileSize + captionHeight,
                ),
                itemCount: items.length,
                itemBuilder: (_, index) =>
                    _card(context, items[index], tileSize),
              ),
            ),
          );
        }
        return SizedBox(
          height: 132 + captionHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (_, index) =>
                SizedBox(width: 132, child: _card(context, items[index], 132)),
          ),
        );
      },
    );
  }

  Widget _card(BuildContext context, PlatformExploreItem item, double size) =>
      InkWell(
        onTap: kind == PlatformExploreKind.theme || item.id.isEmpty
            ? null
            : () => Navigator.of(context).push(
                MestingPageRoute<void>(
                  builder: (_) => PlatformExploreSongsPage(item: item),
                ),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                children: [
                  PlaylistPlayCountOverlay(
                    count:
                        {
                          PlatformExploreKind.playlist,
                          PlatformExploreKind.theme,
                        }.contains(item.kind)
                        ? item.playCount
                        : null,
                    child: ArtworkImage(
                      uri: item.cover,
                      width: size,
                      height: size,
                    ),
                  ),
                  if ({
                    PlatformExploreKind.rank,
                    PlatformExploreKind.playlist,
                  }.contains(item.kind))
                    Positioned(
                      right: 4,
                      bottom: 4,
                      child: PlatformCollectionPlayButton(item: item),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 9),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MusicTypography.subheadline,
            ),
          ],
        ),
      );
}

class PlatformExploreSongsPage extends ConsumerStatefulWidget {
  const PlatformExploreSongsPage({required this.item, super.key});
  final PlatformExploreItem item;
  @override
  ConsumerState<PlatformExploreSongsPage> createState() =>
      _ExploreSongsPageState();
}

class _ExploreSongsPageState extends ConsumerState<PlatformExploreSongsPage> {
  final _browse = CachedBrowseLoader();
  final _tracks = <Track>[];
  final _collections = <PlatformExploreItem>[];
  int _page = 0;
  bool _busy = false, _more = true;
  String? _error;
  String? _owner;
  String? _token;
  bool _loaded = false;
  PlatformExploreItem? _resolvedItem;
  int _sourceOffset = 0;
  int? _total;
  bool _downloadingAll = false;
  bool _playingAll = false;

  /// Scene/tag/album song pages use the same complete-collection boundary as
  /// public playlists. A late read cannot replace another page/account's queue.
  Future<void> _playAll(PlaybackOrder order) async {
    if (_playingAll || _busy || _tracks.isEmpty) return;
    final lease = PlatformCoverPlayLease(ref, context, () => mounted);
    setState(() => _playingAll = true);
    try {
      final all = await completePublicCollection(
        ref,
        _resolvedItem ?? widget.item,
        () => lease.current,
      );
      if (mounted && lease.current && all.isNotEmpty) {
        await playBetaCollection(
          context,
          ref,
          all,
          order,
          stillCurrent: () => lease.current,
        );
      }
    } catch (error) {
      if (mounted && lease.current) showPlatformFailure(context, error);
    } finally {
      lease.dispose();
      if (mounted) setState(() => _playingAll = false);
    }
  }

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_load);
  }

  Future<void> _load() async {
    if (_busy || !_more) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final account = await ref.read(platformAccountProvider.future);
      if (!mounted) return;
      final owner = account?.ownerId, token = account?.token;
      final repository = ref.read(platformExploreRepositoryProvider);
      final page = _page + 1;
      final offset = _sourceOffset;
      final batch = await _browse.load(
        key: page,
        request: () async {
          final resolved = await repository.resolveScene(widget.item);
          final collectionScene =
              resolved.kind == PlatformExploreKind.scene &&
              resolved.sceneContent == PlatformSceneContent.collections;
          final trackPage = collectionScene
              ? null
              : await repository.tracksPage(resolved, offset: offset);
          return (
            resolved: resolved,
            tracks: trackPage?.items ?? <Track>[],
            nextOffset: trackPage?.nextOffset ?? offset,
            total: trackPage?.total,
            more: trackPage?.hasMore ?? false,
            collections: collectionScene
                ? await repository.sceneCollections(resolved, page: page)
                : <PlatformExploreItem>[],
          );
        },
        onUpdate: (previous, current) {
          if (!mounted ||
              ref.read(platformAccountProvider).value?.ownerId != owner ||
              ref.read(platformAccountProvider).value?.token != token) {
            return;
          }
          setState(() {
            replaceBrowsePage(
              _tracks,
              previous.tracks,
              current.tracks,
              (track) => track.id,
              fallbackIndex: (page - 1) * 30,
            );
            replaceBrowsePage(
              _collections,
              previous.collections,
              current.collections,
              (item) => item.id,
              fallbackIndex: (page - 1) * 30,
            );
            _resolvedItem = current.resolved;
            if (page == _page) {
              _more =
                  current.resolved.sceneContent ==
                      PlatformSceneContent.collections
                  ? current.collections.length >= 30
                  : current.more;
              _sourceOffset = current.nextOffset;
              _total = current.total;
            }
          });
        },
      );
      final resolved = batch.resolved;
      final isCollectionScene =
          resolved.kind == PlatformExploreKind.scene &&
          resolved.sceneContent == PlatformSceneContent.collections;
      final fresh = batch.tracks;
      final collections = batch.collections;
      if (!mounted ||
          ref.read(platformAccountProvider).value?.ownerId != owner ||
          ref.read(platformAccountProvider).value?.token != token) {
        return;
      }
      setState(() {
        final ids = _tracks.map((e) => e.id).toSet();
        final additions = fresh.where((e) => ids.add(e.id)).toList();
        _tracks.addAll(additions);
        final collectionIds = _collections.map((item) => item.id).toSet();
        final newCollections = collections
            .where((item) => collectionIds.add(item.id))
            .toList();
        _collections.addAll(newCollections);
        _page++;
        _more = isCollectionScene
            ? collections.length >= 30 && newCollections.isNotEmpty
            : batch.more;
        _sourceOffset = batch.nextOffset;
        _total = batch.total;
        _owner = owner;
        _token = token;
        _loaded = true;
        _resolvedItem = resolved;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '歌曲加载失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _browse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(platformAccountProvider).value;
    if (_loaded && (account?.ownerId != _owner || account?.token != _token)) {
      return PlatformPageFrame(
        title: widget.item.title,
        child: const EditorialEmpty('账号已变化，请返回后重新打开'),
      );
    }
    final collectionScene =
        _resolvedItem?.sceneContent == PlatformSceneContent.collections;
    final collectionHeader = !collectionScene;
    final content = AutomaticSongPaging(
      // Playlist IDs are scoped by SongListOwnerScope. Use a new namespace
      // so old route-wide records cannot be inherited from another screen.
      songListId: widget.item.kind == PlatformExploreKind.playlist
          ? 'public-playlist:${widget.item.id}'
          : 'explore:${widget.item.kind.name}:${widget.item.id}',
      requireBookmarkMembership:
          widget.item.kind == PlatformExploreKind.playlist && !_more,
      enabled: _more && !_busy && _error == null,
      onLoadMore: _load,
      child: ListView.builder(
        cacheExtent: MediaQuery.sizeOf(context).height,
        padding: BetaContentInsets.musicPaddingOf(
          context,
          EdgeInsets.only(bottom: 190),
        ),
        itemCount: (collectionScene ? _collections.length : _tracks.length) + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            if (widget.item.kind == PlatformExploreKind.rank) {
              return PlatformRankingHeader(
                item: widget.item,
                tracks: _tracks,
                total: _total,
              );
            }
            if (widget.item.kind == PlatformExploreKind.playlist) {
              return PlatformPublicPlaylistHeader(
                item: widget.item,
                tracks: _tracks,
                total: _total,
              );
            }
            return Column(
              children: [
                if (!collectionScene) ...[
                  LibraryCollectionMasthead(
                    title: widget.item.title,
                    cover: widget.item.cover.isNotEmpty
                        ? widget.item.cover
                        : _tracks.firstOrNull?.coverAsset ?? '',
                    total: _total ?? _tracks.length,
                    showCount: false,
                    search: CollectionTrackSearch(
                      tracks: _tracks,
                      loadAll: () => completePublicCollection(
                        ref,
                        _resolvedItem ?? widget.item,
                        () =>
                            mounted &&
                            ref.read(platformAccountProvider).value?.ownerId ==
                                _owner &&
                            ref.read(platformAccountProvider).value?.token ==
                                _token,
                      ),
                      onSelected: (track) => playBetaSelection(
                        context,
                        ref,
                        track,
                        stillCurrent: () =>
                            mounted &&
                            ref.read(platformAccountProvider).value?.ownerId ==
                                _owner &&
                            ref.read(platformAccountProvider).value?.token ==
                                _token,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
                    child: PlaylistSongToolbar(
                      playLeading: true,
                      playKey: const ValueKey('explore-play-all'),
                      total: _total ?? (!_more ? _tracks.length : null),
                      loadedCount: _more && _total == null
                          ? _tracks.length
                          : null,
                      loading: _playingAll,
                      onPlayWithOrder: _busy || _tracks.isEmpty
                          ? null
                          : _playAll,
                    ),
                  ),
                ],
                if (ref.watch(usesNeteaseProvider))
                  NeteaseResourceActions(
                    item: NeteaseItem(
                      id: widget.item.id,
                      name: widget.item.title,
                      kind: widget.item.kind == PlatformExploreKind.album
                          ? NeteaseEntity.album
                          : NeteaseEntity.playlist,
                    ),
                    showDownload: !collectionScene,
                    onDownload: !_loaded || _tracks.isEmpty || _downloadingAll
                        ? null
                        : () async {
                            final current = ref
                                .read(platformAccountProvider)
                                .value;
                            if (current?.ownerId != _owner ||
                                current?.token != _token) {
                              return;
                            }
                            setState(() => _downloadingAll = true);
                            try {
                              final all = await ref
                                  .read(neteaseMusicRepositoryProvider)
                                  .exploreTracks(_resolvedItem ?? widget.item);
                              if (!context.mounted ||
                                  ref
                                          .read(platformAccountProvider)
                                          .value
                                          ?.ownerId !=
                                      _owner ||
                                  ref
                                          .read(platformAccountProvider)
                                          .value
                                          ?.token !=
                                      _token) {
                                return;
                              }
                              await enqueueAudioDownloads(context, ref, all);
                            } catch (failure) {
                              if (context.mounted) {
                                showMusicNotice(
                                  context,
                                  icon: Icons.error_outline,
                                  title: '歌曲读取未完成，请重试',
                                  message: '',
                                );
                              }
                            } finally {
                              if (mounted) {
                                setState(() => _downloadingAll = false);
                              }
                            }
                          },
                  ),
              ],
            );
          }
          index--;
          if (collectionScene && index < _collections.length) {
            final collection = _collections[index];
            return ListTile(
              key: ValueKey('scene-collection-${collection.id}'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 22,
                vertical: 10,
              ),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: PlaylistPlayCountOverlay(
                  count: collection.playCount,
                  compact: true,
                  child: ArtworkImage(
                    uri: collection.cover,
                    width: 58,
                    height: 58,
                  ),
                ),
              ),
              title: Text(
                collection.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: collection.subtitle.isEmpty
                  ? null
                  : Text(
                      collection.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                MestingPageRoute<void>(
                  builder: (_) => PlatformExploreSongsPage(item: collection),
                ),
              ),
            );
          }
          if (!collectionScene && index < _tracks.length) {
            return EditorialTrackRow(
              track: _tracks[index],
              contextTracks: _tracks,
            );
          }
          if (_busy) return const PlatformFeedbackState(loading: true);
          if (_error != null) {
            return TextButton(onPressed: _load, child: Text(_error!));
          }
          if ((collectionScene ? _collections.isEmpty : _tracks.isEmpty) &&
              !_more) {
            return EditorialEmpty(collectionScene ? '平台暂未返回歌单' : '平台暂未返回歌曲');
          }
          return _more ? const SizedBox(height: 12) : const MusicListEnd();
        },
      ),
    );
    return PlatformPageFrame(
      title: widget.item.title,
      headerInScroll: collectionHeader,
      childOwnsSongList: true,
      child: collectionHeader
          ? PlatformRankingScrollShell(
              title: widget.item.title,
              child: PlaylistLoading(
                loading: _busy && !_loaded && _tracks.isEmpty && _error == null,
                cover: true,
                playbackSecondaryCount:
                    widget.item.kind == PlatformExploreKind.playlist ||
                        (widget.item.kind == PlatformExploreKind.rank &&
                            ref.watch(usesNeteaseProvider))
                    ? 2
                    : 1,
                mastheadMetadataLines:
                    widget.item.kind == PlatformExploreKind.rank ||
                        widget.item.kind == PlatformExploreKind.playlist
                    ? 1
                    : 0,
                mastheadActionCapsule:
                    widget.item.kind == PlatformExploreKind.rank ||
                    widget.item.kind == PlatformExploreKind.playlist,
                child: content,
              ),
            )
          : content,
    );
  }
}
