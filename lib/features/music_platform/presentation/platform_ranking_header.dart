import '../../../shared/widgets/scroll_viewport_edges.dart';
import '../../../shared/widgets/collection_header_chrome.dart';
import '../../../shared/widgets/beta_popup_menu_button.dart';
import 'dart:async';
import '../../themes/beta_appearance.dart';
import '../../player/sharing/song_share_sheet.dart';
import '../../../core/audio/playback_mode.dart';
import '../../../core/platform/windows_desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/desktop_back_shortcuts.dart';
import '../../../shared/widgets/beta_root_tab_viewport.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import '../../../shared/widgets/collection_track_search.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../library/library_providers.dart';
import '../../player/presentation/beta_playback_actions.dart';
import '../data/platform_explore.dart';
import '../data/music_platform_api.dart';
import '../data/platform_library_repository.dart';
import '../data/platform_ranking.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import '../platform_explore_providers.dart';
import 'platform_comments_page.dart';
import 'platform_collection_play.dart';
import 'platform_feedback.dart';
import '../../themes/music_typography.dart';

/// The chart interaction boundary owns pending state; protocols and complete
/// pagination remain in repositories. Leaving this page cancels publication,
/// never implies cancellation/rollback of an already submitted cloud mutation.
class PlatformRankingHeader extends ConsumerStatefulWidget {
  const PlatformRankingHeader({
    required this.item,
    required this.tracks,
    this.total,
    super.key,
  });
  final PlatformExploreItem item;
  final List<Track> tracks;
  final int? total;
  @override
  ConsumerState<PlatformRankingHeader> createState() => _RankingHeaderState();
}

class _RankingHeaderState extends ConsumerState<PlatformRankingHeader> {
  PlatformCoverPlayLease? _playLease;
  PlatformRankingInfo? _info;
  late final PlatformSession? _owner;
  PlatformRankingRepository? _repository;
  bool _reading = false,
      _playing = false,
      _saving = false,
      _downloading = false;
  bool get _busy => _playing || _saving || _downloading;
  bool? _subscribed;
  bool _revoked = false;
  String? _error, _snapshotId;
  var _date = DateTime.now();
  bool get _current {
    if (!mounted) return false;
    final now = ref.read(platformAccountProvider).value;
    return !_revoked &&
        _owner != null &&
        now?.ownerId == _owner.ownerId &&
        now?.token == _owner.token;
  }

  bool get _netease => _owner?.platform == MusicPlatform.netease;
  @override
  void initState() {
    super.initState();
    _owner = ref.read(platformAccountProvider).value;
    if (_owner != null) {
      _repository = PlatformRankingRepository(
        api: ref.read(musicPlatformApiProvider),
        owner: _owner,
        isCurrent: () => _current,
        netease: _netease ? ref.read(neteaseMusicRepositoryProvider) : null,
      );
    }
    unawaited(Future<void>.microtask(_read));
  }

  Future<void> _read() async {
    if (!_current || _reading) return;
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final info = await _repository!.info(widget.item);
      if (!_current) return;
      setState(() {
        _info = info;
        _subscribed = info.subscribed;
      });
      final library = ref.read(libraryRepositoryProvider);
      if (!_netease && library is PlatformLibraryRepository) {
        final saved = await library.findRankingSnapshot(
          info.snapshotName(_date),
        );
        if (_current) setState(() => _snapshotId = saved);
      }
    } catch (_) {
      if (_current) setState(() => _error = '榜单资料读取失败，点击重试');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  PlatformExploreItem get _edition {
    final item = widget.item;
    return PlatformExploreItem(
      id: item.id,
      title: item.title,
      cover: item.cover,
      kind: item.kind,
      rankCid: _info?.period.isNotEmpty == true ? _info!.period : item.rankCid,
    );
  }

  Future<List<Track>> _complete() async {
    if (!_netease && (_info?.period.isEmpty ?? true)) {
      await _read();
      if (_info?.period.isEmpty ?? true) {
        throw const MusicPlatformException('请先重试榜单资料，确认本期期数后再读取完整榜单');
      }
    }
    return _repository!.complete(
      ref.read(platformExploreRepositoryProvider),
      _edition,
    );
  }

  Future<void> _play(PlaybackOrder order) async {
    if (!_current || _busy) return;
    final lease = PlatformCoverPlayLease(ref, context, () => mounted);
    _playLease = lease;
    bool current() => _current && lease.current;
    setState(() => _playing = true);
    try {
      final all = await _complete();
      if (!mounted) return;
      if (current() && all.isNotEmpty) {
        await playBetaCollection(
          context,
          ref,
          all,
          order,
          stillCurrent: current,
        );
      }
    } catch (error) {
      if (mounted && current()) showPlatformFailure(context, error);
    } finally {
      lease.dispose();
      if (identical(_playLease, lease)) _playLease = null;
      if (mounted) setState(() => _playing = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _playLease?.observePageVisibility();
    // A retained hidden tab must not later replace the visible tab's queue.
    if (!BetaTabVisibility.of(context)) {
      _playLease?.revoke();
    }
  }

  @override
  void dispose() {
    _playLease?.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_current || _busy) return;
    if (_info == null || _subscribed == null) return _read();
    // Capture the collection date at the start of this operation. A chart page
    // left open overnight must not name today's snapshot with yesterday's date.
    final today = DateTime.now();
    if (!_netease &&
        (_date.year != today.year ||
            _date.month != today.month ||
            _date.day != today.day)) {
      _date = today;
      _snapshotId = null;
    }
    setState(() => _saving = true);
    try {
      if (_netease) {
        final expected = !_subscribed!;
        await _repository!.subscribe(widget.item, expected);
        if (_current) setState(() => _subscribed = null);
        // Re-read authoritative state after success; a timeout never causes
        // an automatic second subscribe/unsubscribe mutation.
        await _read();
        if (mounted && _current && _subscribed == expected) {
          showMusicNotice(
            context,
            icon: Icons.check_rounded,
            title: expected ? '已收藏榜单' : '已取消收藏榜单',
            message: '',
            solidSurface: true,
          );
        }
      } else {
        final all = await _complete();
        if (!_current) return;
        final library = ref.read(libraryRepositoryProvider);
        if (library is! PlatformLibraryRepository) return;
        final id = await library.saveRankingSnapshot(
          draftId: 'ranking:${widget.item.id}:${_info!.snapshotName(_date)}',
          name: _info!.snapshotName(_date),
          tracks: all,
        );
        if (!mounted || !_current) return;
        setState(() => _snapshotId = id);
        showMusicNotice(
          context,
          icon: Icons.check_rounded,
          title: '已收藏本期 ${all.length} 首歌曲',
          message: '已保存到酷狗云歌单，不随榜单自动更新',
        );
      }
    } catch (error) {
      // The outcome of a remote write can be ambiguous. Clear the NetEase
      // toggle so the next tap reconciles state before making another change.
      if (mounted && _current) {
        if (_netease) setState(() => _subscribed = null);
        showPlatformFailure(context, error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _comments() async {
    if (!_current) return;
    var id = widget.item.id;
    if (!_netease) {
      if (_snapshotId == null) {
        showMusicNotice(
          context,
          icon: Icons.info_outline,
          title: '请先收藏本期榜单',
          message: '评论属于收藏后生成的酷狗云歌单',
        );
        return;
      }
      final library = ref.read(libraryRepositoryProvider);
      if (library is! PlatformLibraryRepository) return;
      try {
        id = await library.commentId(_snapshotId!);
      } catch (error) {
        if (mounted && _current) showPlatformFailure(context, error);
        return;
      }
    }
    if (mounted && _current) {
      openPlatformPlaylistComments(
        context,
        ref,
        id: id,
        name: _netease ? widget.item.title : _info!.snapshotName(_date),
      );
    }
  }

  Future<void> _share() async {
    if (!_current) return;
    final info =
        _info ??
        PlatformRankingInfo(item: widget.item, platform: _owner!.platform);
    try {
      await showPlaylistShareSheet(
        context,
        platform: _owner!.platform,
        playlistId: widget.item.id,
        title: widget.item.title,
        cover: info.cover.isEmpty ? widget.item.cover : info.cover,
        label: '榜单',
        publicUrl: info.shareUri.toString(),
      );
    } catch (error) {
      if (mounted && _current) showPlatformFailure(context, error);
    }
  }

  Future<void> _download() async {
    if (!_current || _busy) return;
    setState(() => _downloading = true);
    try {
      final all = await _complete();
      if (mounted && _current) await enqueueAudioDownloads(context, ref, all);
    } catch (error) {
      if (mounted && _current) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(platformAccountProvider);
    ref.listen(platformAccountProvider, (before, after) {
      if (before?.value?.ownerId != after.value?.ownerId ||
          before?.value?.token != after.value?.token) {
        _revoked = true;
      }
    });
    if (!_current) return const SizedBox.shrink();
    final total = _info?.total ?? widget.total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlatformCollectionMasthead(
          title: widget.item.title,
          search: CollectionTrackSearch(
            tracks: widget.tracks,
            loadAll: _complete,
            onSelected: (track) {
              if (_current) {
                playBetaSelection(
                  context,
                  ref,
                  track,
                  stillCurrent: () => _current,
                );
              }
            },
          ),
          platform: _owner!.platform,
          // Empty metadata cannot erase a valid shelf/first-song cover.
          cover:
              [
                    _info?.cover,
                    widget.item.cover,
                    widget.tracks.firstOrNull?.coverAsset,
                  ]
                  .whereType<String>()
                  .where((cover) => cover.isNotEmpty)
                  .firstOrNull ??
              '',
          coverOnly: true,
          showPlatformLabel: _owner.platform == MusicPlatform.qishui,
          updatedAt: _info?.updatedAt,
          period: _info?.period ?? '',
          actions: [
            if (!_netease)
              PlatformCollectionAction(
                id: 'save',
                label: _saving
                    ? '收藏中'
                    : _netease
                    ? (_subscribed == true ? '已收藏' : '收藏')
                    : '收藏本期',
                icon: _subscribed == true && _netease || _snapshotId != null
                    ? Icons.library_add_check_outlined
                    : Icons.library_add_outlined,
                count: _info?.collections,
                onPressed: _busy ? null : () => unawaited(_save()),
              ),
            PlatformCollectionAction(
              id: 'comments',
              label: _netease ? '评论' : '歌单评论',
              icon: Icons.chat_bubble_outline,
              count: _info?.comments,
              onPressed: _busy ? null : () => unawaited(_comments()),
            ),
            PlatformCollectionAction(
              id: 'share',
              label: '分享',
              icon: Icons.share_outlined,
              count: _info?.shares,
              onPressed: _busy ? null : () => unawaited(_share()),
            ),
            PlatformCollectionAction(
              id: 'download',
              label: '下载',
              icon: Icons.download_outlined,
              loading: _downloading,
              onPressed: _busy ? null : () => unawaited(_download()),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: TextButton(
              onPressed: _reading ? null : _read,
              child: Text(_error!),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
          child: PlaylistSongToolbar(
            playLeading: true,
            total: total,
            loadedCount: total == null ? widget.tracks.length : null,
            loading: _playing,
            loadingLabel: '读取完整榜单',
            playKey: const ValueKey('ranking-play-all'),
            onPlayWithOrder: _busy || widget.tracks.isEmpty ? null : _play,
            action: !_netease
                ? null
                : CollectionSavePlaylistButton(
                    saved: _subscribed == true,
                    onPressed: _busy || _subscribed == null ? null : _save,
                  ),
          ),
        ),
      ],
    );
  }
}

/// Presentation-only masthead: official update dates and counts are supplied by
/// the repository, never synthesized from the local clock or loaded row count.
class PlatformCollectionMasthead extends StatelessWidget {
  const PlatformCollectionMasthead({
    super.key,
    required this.title,
    required this.platform,
    required this.cover,
    required this.period,
    required this.actions,
    this.onSearch,
    this.search,
    this.onDetails,
    this.updatedAt,
    this.secondary,
    this.coverAction,
    this.coverBuilder,
    this.detailAction,
    this.description,
    this.coverOnly = true,
    this.platformLabel,
    this.showPlatformLabel = true,
    this.onBack,
    this.showBackButton = true,
    this.showNavigation = true,
    this.toolbarActions = const [],
  });
  final String? secondary;
  final Widget? search;
  final Widget? coverAction;
  final Widget Function(double size)? coverBuilder;
  final Widget? detailAction;
  final String? description;
  final bool coverOnly;
  final String? platformLabel;
  final bool showPlatformLabel;
  final List<Widget> toolbarActions;
  final String title, cover, period;
  final MusicPlatform platform;
  final DateTime? updatedAt;
  final List<PlatformCollectionAction> actions;
  final VoidCallback? onSearch, onDetails;
  final VoidCallback? onBack;
  final bool showNavigation, showBackButton;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final updated = updatedAt;
    final date =
        secondary ??
        (updated != null
            ? '${updated.month}月${updated.day}日更新'
            : period.isNotEmpty
            ? '第$period期'
            : '官方榜单');
    final owner =
        platformLabel ??
        switch (platform) {
          MusicPlatform.netease => '网易云音乐',
          MusicPlatform.kugou => '酷狗音乐',
          MusicPlatform.qishui => '汽水音乐',
        };
    final share = actions.where((item) => item.id == 'share').firstOrNull;
    final otherActions = actions.where((item) => item.id != 'share').toList();
    final showBack =
        showBackButton &&
        (!isWindowsDesktop || !DesktopShellBack.isVisibleOf(context));
    final menu = otherActions.isEmpty
        ? null
        : BetaPopupMenuButton<PlatformCollectionAction>(
            tooltip: '更多曲目操作',
            overArtwork: false,
            embeddedInPill: share != null,
            width: share == null ? 48 : CollectionHeaderMetrics.actionWidth,
            icon: Icon(
              Icons.more_horiz_rounded,
              color: isWindowsDesktop
                  ? null
                  : platform == MusicPlatform.netease
                  ? BetaAppearance.neteaseMenuDots
                  : BetaAppearance.systemRed(theme.brightness),
            ),
            onSelected: (action) => action.onPressed?.call(),
            itemBuilder: (context) => [
              for (final action in otherActions)
                PopupMenuItem(
                  key: ValueKey('ranking-action-${action.id}'),
                  value: action,
                  enabled: action.onPressed != null && !action.loading,
                  child: Row(
                    children: [
                      Icon(action.icon),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          action.count == null
                              ? action.label
                              : '${action.label} · ${action.caption}',
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = CollectionHeaderMetrics.sideBySide(bounds.maxWidth);
        final leftAligned = isWindowsDesktop && wide;
        final textAlign = leftAligned ? TextAlign.start : TextAlign.center;
        final coverSize = CollectionHeaderMetrics.artworkSize(bounds.maxWidth);
        final details = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: leftAligned
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            Text(
              title,
              key: const ValueKey('ranking-masthead-title'),
              textAlign: textAlign,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontSize: leftAligned ? 32 : 23,
                fontWeight: FontWeight.w800,
                height: 1.16,
              ),
              maxLines: isWindowsDesktop ? 3 : null,
              overflow: isWindowsDesktop ? TextOverflow.ellipsis : null,
            ),
            if (date.isNotEmpty) ...[
              const SizedBox(height: 7),
              Text(
                date,
                textAlign: textAlign,
                style: theme.textTheme.titleMedium,
              ),
            ],
            if (showPlatformLabel) ...[
              const SizedBox(height: 4),
              Text(
                owner,
                textAlign: textAlign,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            if (description case final description?
                when description.isNotEmpty) ...[
              const SizedBox(height: 9),
              Text(
                description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: textAlign,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            if (detailAction != null) ...[
              const SizedBox(height: 14),
              detailAction!,
            ],
          ],
        );
        final artwork = SizedBox.square(
          key: const ValueKey('collection-square-cover'),
          dimension: coverSize,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child:
                coverBuilder?.call(coverSize) ??
                ArtworkImage(
                  uri: cover,
                  fit: BoxFit.cover,
                  width: coverSize,
                  height: coverSize,
                  decodeWidth: coverSize * 2,
                  decodeHeight: coverSize * 2,
                ),
          ),
        );
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                scheme.primaryContainer.withValues(alpha: .22),
                scheme.surface,
              ],
            ),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              showNavigation ? MediaQuery.paddingOf(context).top + 8 : 8,
              20,
              12,
            ),
            child: Column(
              children: [
                if (showNavigation &&
                    (showBack ||
                        toolbarActions.isNotEmpty ||
                        onDetails != null ||
                        share != null ||
                        menu != null))
                  Row(
                    children: [
                      if (showBack) BetaGlassBackButton(onPressed: onBack),
                      const Spacer(),
                      ...toolbarActions,
                      if (onDetails != null)
                        BetaGlassCircleButton(
                          label: '榜单介绍',
                          icon: const Icon(Icons.info_outline_rounded),
                          onPressed: onDetails,
                        ),
                      if (share != null)
                        CollectionToolbarCapsule(
                          onShare: share.onPressed,
                          menu: menu,
                        )
                      else
                        ?menu,
                    ],
                  ),
                if (search != null || onSearch != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child:
                        search ?? CollectionSearchControl(onPressed: onSearch),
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
                if (coverAction != null)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: coverAction!,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Keep a compact title/back control available once the large masthead scrolls
/// away. Horizontal drags within the action capsule never collapse this bar.
class PlatformRankingScrollShell extends StatefulWidget {
  const PlatformRankingScrollShell({
    required this.title,
    required this.child,
    this.enabled = true,
    this.softEdges = false,
    this.onBack,
    super.key,
  });
  final String title;
  final Widget child;
  final bool enabled, softEdges;
  final VoidCallback? onBack;
  @override
  State<PlatformRankingScrollShell> createState() => _RankingScrollShellState();
}

class _RankingScrollShellState extends State<PlatformRankingScrollShell> {
  double _titleProgress = 0;
  @override
  Widget build(BuildContext context) => !widget.enabled
      ? widget.child
      : NotificationListener<ScrollNotification>(
          onNotification: (scroll) {
            if (scroll.depth == 0 && scroll.metrics.axis == Axis.vertical) {
              final next = ((scroll.metrics.pixels - 100) / 36).clamp(0.0, 1.0);
              if (next != _titleProgress) setState(() => _titleProgress = next);
            }
            return false;
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.softEdges)
                ScrollViewportEdges(child: widget.child)
              else
                widget.child,
              if (_titleProgress > 0)
                Positioned(
                  left: 0,
                  top: 0,
                  right: 0,
                  child: IgnorePointer(
                    ignoring: _titleProgress < .65,
                    child: Opacity(
                      opacity: Curves.easeOut.transform(_titleProgress),
                      child: Transform.translate(
                        offset: Offset(0, -6 * (1 - _titleProgress)),
                        child: ColoredBox(
                          color: Theme.of(context).colorScheme.surface,
                          child: SafeArea(
                            bottom: false,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                              child: Row(
                                children: [
                                  BetaGlassBackButton(
                                    key: const ValueKey(
                                      'ranking-collapsed-back',
                                    ),
                                    onPressed: widget.onBack,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Text(
                                      widget.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: MusicTypography.headingSize,
                                        fontWeight: MusicTypography.titleWeight,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
}

class PlatformCollectionAction {
  const PlatformCollectionAction({
    required this.id,
    required this.label,
    required this.icon,
    this.count,
    this.onPressed,
    this.loading = false,
  });
  final bool loading;
  final String id, label;
  final IconData icon;
  final int? count;
  final VoidCallback? onPressed;
  String get caption => count == null
      ? label
      : count! >= 100000000
      ? '${(count! / 100000000).toStringAsFixed(1)}亿'
      : count! >= 10000
      ? '${(count! / 10000).toStringAsFixed(1)}万'
      : '$count';
}
