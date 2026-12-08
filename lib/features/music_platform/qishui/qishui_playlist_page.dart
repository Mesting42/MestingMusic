import '../../../shared/widgets/scroll_viewport_edges.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import '../../../shared/widgets/collection_header_chrome.dart';
import '../../../shared/widgets/collection_track_search.dart';
import '../../../shared/widgets/beta_text_editing.dart';
import '../../../shared/widgets/beta_popup_menu_button.dart';
import '../../themes/music_typography.dart';
import 'dart:async';

import '../../../shared/widgets/playlist_loading.dart';
import 'dart:math' show max;
import 'package:flutter/material.dart';
import '../../../core/audio/playback_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/playback_providers.dart';
import '../../../core/cache/browse_response_cache.dart';
import '../../player/sharing/song_share_sheet.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_secondary_music_layout.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../../shared/widgets/music_activity_indicator.dart';
import '../../../shared/widgets/music_feature_page.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../downloads/audio_downloads_page.dart';
import '../music_platform_providers.dart';
import '../domain/platform_session.dart';
import '../presentation/platform_feedback.dart';
import '../presentation/platform_ranking_header.dart';
import 'qishui_models.dart';
import 'qishui_page_scope.dart';
import 'qishui_playlist_batch_page.dart';
import 'qishui_playlist_tools.dart';
import 'qishui_providers.dart';
import 'qishui_repository.dart';
import 'qishui_playlist_cover_page.dart';
import 'qishui_playlist_paging.dart';
import 'qishui_song_actions.dart';
import 'qishui_library_repository.dart';
import '../../library/library_providers.dart';
import '../../../core/cache/collection_snapshot_store.dart';

/// The official collection layout sits on Mesting's existing material and
/// player. Its draft selection, read requests and mutations have separate
/// owners; opening a list never creates an additional player or local library.
class QishuiPlaylistPage extends ConsumerStatefulWidget {
  const QishuiPlaylistPage({
    required this.playlist,
    this.owned = false,
    this.navigationIndex,
    super.key,
  });

  final QishuiPlaylist playlist;
  final bool owned;

  /// Stable shell branch (0 Discover, 1 Music, 3 Mine). Personal collections
  /// belong to Mine even when this page is mounted outside the retained shell.
  final int? navigationIndex;

  @override
  ConsumerState<QishuiPlaylistPage> createState() => _QishuiPlaylistPageState();
}

enum _PlaylistSort { original, title, artist, reverse }

class _QishuiPlaylistPageState extends ConsumerState<QishuiPlaylistPage>
    with QishuiOwnedPage<QishuiPlaylistPage> {
  late final QishuiRepository _music = ref.read(qishuiRepositoryProvider);
  late final QishuiPlaylistPaging _paging;
  final _query = TextEditingController();
  _PlaylistSort _sort = _PlaylistSort.original;
  bool _searching = false;
  bool _busy = false;
  int _playIntent = 0;
  bool? _isPrivate;
  QishuiPlaylist? _updatedPlaylist;
  QishuiPlaylist get _playlist => _updatedPlaylist ?? widget.playlist;

  @override
  void initState() {
    super.initState();
    _isPrivate = widget.playlist.isPrivate;
    _paging = QishuiPlaylistPaging(
      request: (cursor, abort) => _music.playlistPage(
        widget.playlist.id,
        cursor: cursor,
        abortTrigger: abort,
      ),
      current: () => ownerCurrent && _music.current,
      pageAbort: pageAbort,
      prepareAll: true,
      sharedCollection:
          widget.playlist.kind == 1 &&
              ref.read(libraryRepositoryProvider) is QishuiLibraryRepository
          ? ref.read(favoriteTrackWindowProvider)
          : null,
      snapshots: CollectionSnapshotStore(
        ref.read(appDatabaseProvider),
        ref.read(activeLibraryOwnerProvider),
      ),
      collectionId: widget.playlist.kind == 1
          ? 'favorites'
          : 'playlist:${widget.playlist.id}',
    );
    unawaited(Future<void>.microtask(_paging.reload));
  }

  Future<void> _reload() async {
    if (!ownerCurrent) return;
    final scope = _music.api.browseScope;
    if (scope != null) _music.api.browseCache.revalidateScope(scope);
    if (widget.playlist.kind == 1) {
      await ref.read(libraryRepositoryProvider).synchronize(forcePull: true);
    }
    await _paging.reload();
  }

  /// Opening/scrolling only reads pages. Whole-collection actions must obtain
  /// all remaining tracks explicitly, outside the presentation cache observer.
  /// This keeps Play All, random choice, search, sorting, batch and download
  /// semantics from silently shrinking to the currently loaded prefix.
  Future<List<Track>> _completeTracks() async {
    if (_paging.complete) return _paging.items;
    if (_paging.prepareAll) return _paging.preparedTracks();
    final tracks = await BrowseResponseCache.live(
      () => _music.playlist(widget.playlist.id, abortTrigger: pageAbort),
    );
    if (!ownerCurrent || !_music.current) return const [];
    _paging.useComplete(tracks);
    return tracks;
  }

  final _titleProgress = ValueNotifier<double>(0);

  void _updateTitle(ScrollMetrics metrics) {
    if (metrics.axis == Axis.vertical) {
      _titleProgress.value = ((metrics.pixels - 100) / 36).clamp(0.0, 1.0);
    }
  }

  void _nearEnd(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical ||
        metrics.extentAfter > metrics.viewportDimension ||
        !_paging.canLoadMore ||
        !TickerMode.valuesOf(context).enabled) {
      return;
    }
    // Metrics are produced during layout. Start the next page after the frame
    // and recheck ownership/loading; one viewport is the entire prefetch budget.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ownerCurrent && _paging.canLoadMore) {
        unawaited(_paging.loadMore());
      }
    });
  }

  Future<void> _searchPlaylist() => _act(() async {
    if (!_searching) await _completeTracks();
    if (!ownerCurrent) return;
    setState(() {
      _searching = !_searching;
      if (!_searching) _query.clear();
    });
  });

  Future<void> _sortPlaylist(_PlaylistSort sort) => _act(() async {
    await _completeTracks();
    if (ownerCurrent) setState(() => _sort = sort);
  });

  @override
  void dispose() {
    ++_playIntent;
    _titleProgress.dispose();
    _paging.dispose();
    _query.dispose();
    super.dispose();
  }

  /// A single-flight action prevents double taps from duplicating writes.
  /// Unknown outcomes are reported by the repository; this page never retries
  /// a mutation automatically and never announces success before readback.
  Future<void> _act(Future<void> Function() action) async {
    if (_busy || !ownerCurrent) return;
    setState(() => _busy = true);
    try {
      await action();
    } on Object catch (error) {
      if (mounted && ownerCurrent) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Track>? _visibleInput;
  List<Track> _visibleRows = const [];
  String? _visibleQuery;
  _PlaylistSort? _visibleSort;
  List<Track> _visible(List<Track> values) {
    final query = _query.text.trim().toLowerCase();
    if (identical(values, _visibleInput) &&
        query == _visibleQuery &&
        _sort == _visibleSort) {
      return _visibleRows;
    }
    _visibleInput = values;
    _visibleQuery = query;
    _visibleSort = _sort;
    if (query.isEmpty && _sort == _PlaylistSort.original) {
      return _visibleRows = values;
    }
    final result = values
        .where(
          (track) =>
              query.isEmpty ||
              '${track.title} ${track.artist} ${track.album}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    switch (_sort) {
      case _PlaylistSort.title:
        result.sort((a, b) => a.title.compareTo(b.title));
      case _PlaylistSort.artist:
        result.sort((a, b) => a.artist.compareTo(b.artist));
      case _PlaylistSort.reverse:
        return _visibleRows = result.reversed.toList();
      case _PlaylistSort.original:
        break;
    }
    return _visibleRows = result;
  }

  Future<void> _play(
    List<Track> tracks, {
    int index = 0,
    PlaybackOrder order = const PlaybackOrder(),
    bool playAll = false,
  }) => _act(() async {
    if (tracks.isEmpty) return;
    final intent = ++_playIntent;
    final selection = playAll ? _visible(await _completeTracks()) : tracks;
    if (!ownerCurrent || selection.isEmpty) return;
    final queue = List<Track>.of(selection);
    // The handler and resolver retain the original Qishui track identity;
    // this action has no fallback source or anonymous substitute URL.
    bool current() => ownerCurrent && _music.current && intent == _playIntent;
    final handler = ref.read(audioHandlerProvider);
    if (playAll) {
      await handler.replaceQueue(
        queue,
        initialIndex: order.startIndex(queue.length),
        playbackOrder: order,
        ownerCurrent: current,
      );
    } else {
      final selected = queue[index];
      await handler.playSingleTrack(
        selected,
        playbackContext: [selected],
        discardRecommendations: true,
        isCurrent: current,
      );
    }
  });

  Future<void> _manage(List<Track> tracks) async {
    if (_busy || !ownerCurrent) return;
    List<Track> complete = const [];
    await _act(() async => complete = await _completeTracks());
    if (!mounted || !ownerCurrent || complete.isEmpty) return;
    final changed = await Navigator.of(context, rootNavigator: true).push<bool>(
      betaContentRoute<bool>(
        QishuiPlaylistBatchPage(
          playlist: _playlist,
          tracks: complete,
          owned: widget.owned,
        ),
      ),
    );
    if (changed == true && ownerCurrent) await _act(_reload);
  }

  Future<void> _add() async {
    if (!widget.owned || _busy || !ownerCurrent) return;
    final selected = await Navigator.of(context, rootNavigator: true)
        .push<List<Track>>(
          betaContentRoute<List<Track>>(const QishuiPlaylistAddSongsPage()),
        );
    if (selected == null || selected.isEmpty || !ownerCurrent) return;
    await _act(() async {
      await _music.addPlaylistTracks(widget.playlist.id, selected);
      if (!ownerCurrent) return;
      await _reload();
      if (mounted && ownerCurrent) {
        showMusicNotice(
          context,
          icon: Icons.check_rounded,
          title: '已添加到歌单',
          message: '汽水歌单状态已核对',
        );
      }
    });
  }

  Future<void> _remove(List<Track> tracks) async {
    if (!widget.owned || _busy || !ownerCurrent) return;
    if (!await confirmQishuiPlaylistRemoval(context, tracks.length) ||
        !ownerCurrent) {
      return;
    }
    await _act(() async {
      await _music.removePlaylistTracks(widget.playlist.id, tracks);
      if (ownerCurrent) await _reload();
    });
  }

  Future<void> _privacy() async {
    if (!widget.owned || _busy || !ownerCurrent) return;
    final next = await showQishuiPlaylistPrivacy(context, _isPrivate);
    if (next == null || !ownerCurrent) return;
    await _act(() async {
      await _music.setPlaylistPrivate(widget.playlist.id, next);
      if (!mounted || !ownerCurrent) return;
      setState(() => _isPrivate = next);
      showMusicNotice(
        context,
        icon: Icons.check_rounded,
        title: next ? '已设为隐私歌单' : '已设为公开歌单',
        message: '汽水歌单状态已核对',
      );
    });
  }

  Future<void> _menu(List<Track> tracks) async {
    if (_busy || !ownerCurrent) return;
    final action = await showLiquidGlassBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => Consumer(
        builder: (context, watch, _) {
          watch.watch(platformAccountProvider);
          if (!ownerCurrent) {
            return const Padding(
              padding: EdgeInsets.all(28),
              child: Text('账号已变化，请关闭后重新操作'),
            );
          }
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * .8,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  QishuiPlaylistSheetHeading(
                    playlist: _playlist,
                    currentCount: _paging.complete
                        ? tracks.length
                        : max(_playlist.count, tracks.length),
                  ),
                  const SizedBox(height: 24),
                  if (widget.owned)
                    ListTile(
                      leading: const Icon(Icons.image_outlined),
                      title: const Text('更换歌单封面'),
                      onTap: _playlist.kind == 1
                          ? null
                          : () => Navigator.pop(sheet, 'cover'),
                    ),
                  if (widget.owned)
                    ListTile(
                      leading: const Icon(Icons.playlist_add),
                      title: const Text('添加歌曲'),
                      onTap: () => Navigator.pop(sheet, 'add'),
                    ),
                  ListTile(
                    leading: const Icon(Icons.checklist_rounded),
                    title: const Text('批量管理歌曲'),
                    onTap: () => Navigator.pop(sheet, 'manage'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.download_rounded),
                    title: const Text('下载歌单内歌曲'),
                    onTap: tracks.isEmpty
                        ? null
                        : () => Navigator.pop(sheet, 'download'),
                  ),
                  if (widget.owned)
                    ListTile(
                      leading: Icon(
                        _isPrivate == true
                            ? Icons.lock_outline_rounded
                            : Icons.lock_open_rounded,
                      ),
                      title: const Text('设置歌单隐私'),
                      subtitle: _isPrivate == null
                          ? null
                          : Text(_isPrivate! ? '当前仅自己可见' : '当前公开'),
                      onTap: () => Navigator.pop(sheet, 'privacy'),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (action == null || !mounted || !ownerCurrent) return;
    switch (action) {
      case 'cover':
        final updated = await Navigator.of(context, rootNavigator: true)
            .push<QishuiPlaylist>(
              betaContentRoute<QishuiPlaylist>(
                QishuiPlaylistCoverPage(playlist: _playlist),
              ),
            );
        if (updated != null && mounted && ownerCurrent) {
          setState(() => _updatedPlaylist = updated);
          showMusicNotice(
            context,
            icon: Icons.check_rounded,
            title: '歌单封面已保存',
            message: '汽水云端封面已核对',
          );
        }
      case 'add':
        await _add();
      case 'manage':
        await _manage(tracks);
      case 'download':
        await _act(() async {
          final complete = await _completeTracks();
          if (mounted && ownerCurrent) {
            await enqueueAudioDownloads(context, ref, complete);
          }
        });
      case 'privacy':
        await _privacy();
    }
  }

  Future<void> _share() => _act(
    () => showPlaylistShareSheet(
      context,
      title: widget.playlist.name,
      cover: widget.playlist.cover,
      description: '汽水音乐歌单',
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!watchOwner()) return changedAccount();
    final scheme = Theme.of(context).colorScheme;
    return BetaSecondaryMusicLayout.wrap(
      context,
      Scaffold(
        backgroundColor: scheme.surface,
        body: SafeArea(
          bottom: false,
          child: AnimatedBuilder(
            animation: _paging,
            builder: (context, _) {
              final tracks = _paging.items;
              final visible = _visible(tracks);
              final total = _paging.complete
                  ? tracks.length
                  : _playlist.count > 0
                  ? _playlist.count
                  : null;
              final cover = _playlist.cover.isNotEmpty
                  ? _playlist.cover
                  : tracks.firstOrNull?.coverAsset ?? '';
              return PlaylistLoading(
                loading:
                    !_paging.ready && _paging.error == null && tracks.isEmpty,
                cover: true,
                mastheadMetadataLines: 2,
                mastheadToolbarActions: 1,
                mastheadActionCapsule: true,
                child: MusicRefreshIndicator(
                  windowsOnly: true,
                  onRefresh: () => _act(_reload),
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (event) {
                      if (event.depth == 0) _nearEnd(event.metrics);
                      return false;
                    },
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (event) {
                        if (event.depth == 0) {
                          _nearEnd(event.metrics);
                          _updateTitle(event.metrics);
                        }
                        return false;
                      },
                      child: ScrollViewportEdges(
                        topInset: kToolbarHeight,
                        child: CustomScrollView(
                          slivers: [
                            SliverAppBar(
                              pinned: true,
                              automaticallyImplyLeading: false,
                              title: ValueListenableBuilder<double>(
                                valueListenable: _titleProgress,
                                child: Text(
                                  _playlist.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                builder: (context, progress, child) =>
                                    ExcludeSemantics(
                                      excluding: progress < .5,
                                      child: Opacity(
                                        opacity: Curves.easeOut.transform(
                                          progress,
                                        ),
                                        child: Transform.translate(
                                          offset: Offset(
                                            0,
                                            -6 * (1 - progress),
                                          ),
                                          child: child,
                                        ),
                                      ),
                                    ),
                              ),
                              backgroundColor: scheme.surface,
                              leadingWidth: 68,
                              leading: const Center(
                                child: BetaGlassBackButton(),
                              ),
                              actions: [
                                BetaGlassCircleButton(
                                  label: '批量管理',
                                  onPressed: _busy || tracks.isEmpty
                                      ? null
                                      : () => _manage(tracks),
                                  icon: const Icon(Icons.checklist_rounded),
                                ),
                                const SizedBox(width: 8),
                                CollectionToolbarCapsule(
                                  onShare: _busy ? null : _share,
                                  menu: CollectionToolbarMoreButton(
                                    label: '歌单菜单',
                                    onPressed: _busy
                                        ? null
                                        : () => _menu(tracks),
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ],
                            ),
                            SliverToBoxAdapter(
                              child: PlatformCollectionMasthead(
                                title: _playlist.name,
                                platform: MusicPlatform.qishui,
                                platformLabel: '汽水音乐',
                                showNavigation: false,
                                search: _searching
                                    ? BetaGlassField(
                                        child: TextField(
                                          autofocus: true,
                                          contextMenuBuilder:
                                              buildBetaEditingMenu,
                                          selectionControls:
                                              mestingTextSelectionControls,
                                          controller: _query,
                                          onChanged: (_) => setState(() {}),
                                          decoration: InputDecoration(
                                            labelText: '搜索本歌单',
                                            prefixIcon: const Icon(
                                              musicSearchIcon,
                                            ),
                                            suffixIcon: IconButton(
                                              tooltip: '关闭搜索',
                                              icon: const Icon(
                                                Icons.close_rounded,
                                              ),
                                              onPressed: _searchPlaylist,
                                            ),
                                          ),
                                        ),
                                      )
                                    : CollectionSearchControl(
                                        onPressed: _busy
                                            ? null
                                            : _searchPlaylist,
                                      ),
                                period: '',
                                cover: cover,
                                secondary: [
                                  if (_playlist.ownerName.isNotEmpty)
                                    _playlist.ownerName,
                                  if (_isPrivate != null)
                                    _isPrivate! ? '隐私歌单' : '公开歌单',
                                ].join(' · '),
                                actions: const [],
                              ),
                            ),
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              sliver: SliverToBoxAdapter(
                                child: Column(
                                  children: [
                                    if (_playlist.description.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          top: 12,
                                          bottom: 6,
                                        ),
                                        child: Text(
                                          _playlist.description,
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    Wrap(
                                      spacing: 4,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        if (widget.playlist.likeCount != null)
                                          _ReturnedCount(
                                            icon:
                                                widget.playlist.collected ==
                                                    true
                                                ? Icons.favorite_rounded
                                                : Icons.favorite_border,
                                            count: widget.playlist.likeCount!,
                                            label: '收藏',
                                          ),
                                        if (widget.playlist.commentCount !=
                                            null)
                                          _ReturnedCount(
                                            icon: Icons.mode_comment_outlined,
                                            count:
                                                widget.playlist.commentCount!,
                                            label: '评论',
                                          ),
                                        BetaPopupMenuButton<_PlaylistSort>(
                                          tooltip: '排序',
                                          onSelected: _sortPlaylist,
                                          icon: const Icon(Icons.sort_rounded),
                                          itemBuilder: (_) => [
                                            for (final item in const [
                                              (
                                                _PlaylistSort.original,
                                                '歌单原始顺序',
                                              ),
                                              (_PlaylistSort.title, '按歌曲名'),
                                              (_PlaylistSort.artist, '按歌手'),
                                              (_PlaylistSort.reverse, '倒序显示'),
                                            ])
                                              CheckedPopupMenuItem(
                                                value: item.$1,
                                                checked: _sort == item.$1,
                                                child: Text(item.$2),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    PlaylistSongToolbar(
                                      playLeading: true,
                                      total: total,
                                      loadedCount: total == null
                                          ? tracks.length
                                          : null,
                                      loading: _busy,
                                      onPlayWithOrder: visible.isEmpty || _busy
                                          ? null
                                          : (order) => _play(
                                              visible,
                                              playAll: true,
                                              order: order,
                                            ),
                                    ),
                                    const SizedBox(height: 20),
                                  ],
                                ),
                              ),
                            ),
                            if (_paging.error != null)
                              SliverToBoxAdapter(
                                child: MusicFeatureMessage(
                                  message: _paging.error!,
                                  onRetry: () => _act(_reload),
                                ),
                              ),
                            if (_paging.ready && visible.isEmpty)
                              SliverToBoxAdapter(
                                child: MusicFeatureMessage(
                                  message: _query.text.trim().isEmpty
                                      ? '歌单里还没有歌曲'
                                      : '本歌单没有匹配的歌曲',
                                ),
                              )
                            else
                              SliverList.builder(
                                itemCount: visible.length,
                                itemBuilder: (context, index) => ListTile(
                                  key: ValueKey(
                                    'qishui-playlist-${visible[index].id}',
                                  ),
                                  contentPadding: const EdgeInsets.fromLTRB(
                                    20,
                                    10,
                                    12,
                                    10,
                                  ),
                                  leading: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: TrackArtwork(
                                      track: visible[index],
                                      width: 48,
                                      height: 48,
                                    ),
                                  ),
                                  title: Text(
                                    visible[index].title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: MusicTypography.titleWeight,
                                    ),
                                  ),
                                  subtitle: Text(
                                    [
                                          visible[index].artist,
                                          visible[index].album,
                                        ]
                                        .where((value) => value.isNotEmpty)
                                        .join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: IconButton(
                                    tooltip: '${visible[index].title}更多操作',
                                    onPressed: _busy
                                        ? null
                                        : () => showQishuiSongActions(
                                            context,
                                            ref,
                                            visible[index],
                                            extras: [
                                              if (widget.owned)
                                                (
                                                  '从歌单移除',
                                                  Icons.playlist_remove,
                                                  () =>
                                                      _remove([visible[index]]),
                                                ),
                                            ],
                                          ),
                                    icon: const Icon(Icons.more_vert),
                                  ),
                                  onTap: _busy
                                      ? null
                                      : () => _play(visible, index: index),
                                ),
                              ),
                            if (_paging.ready && _paging.hasMore)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Column(
                                    children: [
                                      Text('已加载 ${tracks.length} 首，下滑继续读取'),
                                      const SizedBox(height: 8),
                                      _paging.loading
                                          ? const Center(
                                              child: MusicActivityIndicator(),
                                            )
                                          : TextButton(
                                              onPressed: _busy
                                                  ? null
                                                  : _paging.error == null
                                                  ? _paging.loadMore
                                                  : _paging.retry,
                                              child: Text(
                                                _paging.error == null
                                                    ? '加载更多歌曲'
                                                    : '重试加载后续歌曲',
                                              ),
                                            ),
                                    ],
                                  ),
                                ),
                              ),
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height: BetaContentInsets.musicBottomOf(
                                  context,
                                ),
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
        ),
      ),
      selectedIndex: widget.navigationIndex ?? (widget.owned ? 3 : 1),
    );
  }
}

class _ReturnedCount extends StatelessWidget {
  const _ReturnedCount({
    required this.icon,
    required this.count,
    required this.label,
  });
  final IconData icon;
  final int count;
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 12),
    child: Semantics(
      label: '$label $count',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 5),
          Text('$count'),
        ],
      ),
    ),
  );
}
