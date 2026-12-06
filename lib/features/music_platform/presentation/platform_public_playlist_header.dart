import '../../../shared/widgets/collection_header_chrome.dart';
import '../../../shared/widgets/collection_track_search.dart';
import 'dart:async';
import '../../../core/audio/playback_mode.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../../core/platform/windows_desktop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/song_list_tools.dart';
import '../../player/sharing/song_share_sheet.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_root_tab_viewport.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../library/library_providers.dart';
import '../../player/presentation/beta_playback_actions.dart';
import '../data/music_platform_api.dart';
import '../data/platform_explore.dart';
import '../data/platform_library_repository.dart';
import '../data/platform_public_playlist.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import 'platform_collection_play.dart';
import 'platform_comments_page.dart';
import 'platform_feedback.dart';
import 'platform_ranking_header.dart';

/// Public discovery/search playlists share the chart presentation, while their
/// business operations keep the real playlist identity. Personal cloud pages
/// remain independent and retain all existing management controls.
class PlatformPublicPlaylistHeader extends ConsumerStatefulWidget {
  const PlatformPublicPlaylistHeader({
    required this.item,
    required this.tracks,
    this.total,
    super.key,
  });
  final PlatformExploreItem item;
  final List<Track> tracks;
  final int? total;
  @override
  ConsumerState<PlatformPublicPlaylistHeader> createState() =>
      _PublicHeaderState();
}

class _PublicHeaderState extends ConsumerState<PlatformPublicPlaylistHeader> {
  PlatformCoverPlayLease? _playLease;
  late final _owner = ref.read(platformAccountProvider).value;
  PublicPlaylistInfo? _info;
  bool _revoked = false, _reading = false, _busy = false, _playing = false;
  bool? _subscribed;
  String? _error;
  bool get _netease => _owner?.platform == MusicPlatform.netease;
  bool get _current =>
      mounted &&
      !_revoked &&
      _owner != null &&
      ref.read(platformAccountProvider).value?.ownerId == _owner.ownerId &&
      ref.read(platformAccountProvider).value?.token == _owner.token;
  bool get _mine => _info?.creatorId == _owner?.userId;
  @override
  void initState() {
    super.initState();
    unawaited(Future<void>.microtask(_read));
  }

  Future<void> _read() async {
    if (!_current || _reading) return;
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      final info = await PublicPlaylistRepository(
        api: ref.read(musicPlatformApiProvider),
        owner: _owner!,
        isCurrent: () => _current,
        netease: _netease ? ref.read(neteaseMusicRepositoryProvider) : null,
      ).info(widget.item);
      if (!_current) return;
      var subscribed = info.subscribed;
      final library = ref.read(libraryRepositoryProvider);
      if (!_netease && library is PlatformLibraryRepository) {
        subscribed = await library.publicSubscription(widget.item.id) != null;
      }
      if (_current) {
        setState(() {
          _info = info;
          _subscribed = subscribed;
        });
      }
    } catch (_) {
      if (_current) setState(() => _error = '歌单资料读取失败，点击重试');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _save() async {
    if (!_current || _busy || _mine) return;
    if (_info == null || _subscribed == null) return _read();
    final value = !_subscribed!;
    setState(() => _busy = true);
    try {
      if (_netease) {
        await ref.read(neteaseMusicRepositoryProvider).call(
          '/playlist/subscribe',
          {'id': widget.item.id, 'subscribe': value},
        );
      } else {
        final library = ref.read(libraryRepositoryProvider);
        if (library is! PlatformLibraryRepository) {
          throw const MusicPlatformException('当前歌单收藏不可用');
        }
        await library.subscribePublicPlaylist(
          globalId: widget.item.id,
          name: widget.item.title,
          creatorId: _info!.creatorId,
          creatorListId: _info!.creatorListId,
          subscribe: value,
        );
      }
      if (!mounted || !_current) return;
      setState(() => _subscribed = null);
      await _read();
      if (mounted && _current && _subscribed == value) {
        showMusicNotice(
          context,
          icon: Icons.check_rounded,
          title: value ? '已收藏歌单' : '已取消收藏歌单',
          message: '',
          solidSurface: true,
        );
      } else if (mounted && _current && _subscribed != null) {
        showMusicNotice(
          context,
          icon: Icons.warning_amber_rounded,
          title: '平台暂未确认收藏状态',
          message: '请刷新后查看',
          solidSurface: true,
        );
      }
    } catch (error) {
      if (mounted && _current) {
        setState(() => _subscribed = null);
        showPlatformFailure(context, error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _play({
    bool download = false,
    PlaybackOrder order = const PlaybackOrder(),
  }) async {
    if (!_current || _busy) return;
    final lease = download
        ? null
        : PlatformCoverPlayLease(ref, context, () => mounted);
    if (lease != null) _playLease = lease;
    bool current() => _current && (lease?.current ?? true);
    setState(() {
      _busy = true;
      _playing = !download;
    });
    try {
      final tracks = await completePublicCollection(ref, widget.item, current);
      if (!mounted) return;
      if (!current() || tracks.isEmpty) return;
      if (download) {
        await enqueueAudioDownloads(context, ref, tracks);
      } else {
        final played = await playBetaCollection(
          context,
          ref,
          tracks,
          order,
          stillCurrent: current,
          collection: (
            id: 'public:${widget.item.kind.name}:${widget.item.id}',
            title: widget.item.title,
            cover: widget.item.cover,
          ),
        );
        if (mounted && played && current()) {
          final id = ref.read(audioHandlerProvider).mediaItem.value?.id;
          final track = tracks.where((track) => track.id == id).firstOrNull;
          if (track != null) SongListTools.remember(context, track);
        }
      }
    } catch (error) {
      if (mounted && current()) showPlatformFailure(context, error);
    } finally {
      lease?.dispose();
      if (identical(_playLease, lease)) _playLease = null;
      if (mounted) {
        setState(() {
          _busy = false;
          _playing = false;
        });
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _playLease?.observePageVisibility();
    if (!BetaTabVisibility.of(context)) {
      _playLease?.revoke();
    }
  }

  @override
  void dispose() {
    _playLease?.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    if (!_current || widget.item.id.trim().isEmpty) return;
    try {
      await showPlaylistShareSheet(
        context,
        platform: _owner!.platform,
        playlistId: widget.item.id,
        title: widget.item.title,
        cover: _info?.cover ?? widget.item.cover,
      );
    } catch (error) {
      if (mounted && _current) showPlatformFailure(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(platformAccountProvider);
    ref.listen(platformAccountProvider, (previous, next) {
      if (previous?.value?.ownerId != next.value?.ownerId ||
          previous?.value?.token != next.value?.token) {
        _revoked = true;
      }
    });
    if (!_current) return const SizedBox.shrink();
    final count = _info?.total ?? widget.total;
    final transport = PlaylistSongToolbar(
      playLeading: true,
      playKey: const ValueKey('playlist-play-all'),
      total: count,
      loadedCount: count == null ? widget.tracks.length : null,
      loading: _playing,
      loadingLabel: '读取完整歌单',
      onPlayWithOrder: _busy || widget.tracks.isEmpty
          ? null
          : (order) => _play(order: order),
      action: _mine
          ? null
          : CollectionSavePlaylistButton(
              key: const ValueKey('collection-save-playlist'),
              saved: _subscribed == true,
              onPressed: _busy || _subscribed == null ? null : _save,
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlatformCollectionMasthead(
          title: widget.item.title,
          search: CollectionTrackSearch(
            tracks: widget.tracks,
            loadAll: () =>
                completePublicCollection(ref, widget.item, () => _current),
            onSelected: (track) async {
              if (!_current) return;
              final played = await playBetaSelection(
                context,
                ref,
                track,
                stillCurrent: () => _current,
              );
              if (played && context.mounted && _current) {
                SongListTools.remember(context, track);
              }
            },
          ),
          platform: _owner!.platform,
          showPlatformLabel: _owner.platform == MusicPlatform.qishui,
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
          period: '',
          secondary: _info?.creator ?? '',
          detailAction: isWindowsDesktop ? transport : null,
          coverOnly: true,
          actions: [
            PlatformCollectionAction(
              id: 'comments',
              label: '评论',
              icon: Icons.chat_bubble_outline,
              count: _info?.comments,
              onPressed: _busy
                  ? null
                  : () => openPlatformPlaylistComments(
                      context,
                      ref,
                      id: widget.item.id,
                      name: widget.item.title,
                    ),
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
              icon: CupertinoIcons.arrow_down_to_line,
              loading: _busy && !_playing,
              onPressed: _busy || widget.tracks.isEmpty
                  ? null
                  : () => unawaited(_play(download: true)),
            ),
          ],
        ),
        if (_error != null)
          TextButton(onPressed: _reading ? null : _read, child: Text(_error!)),
        if (!isWindowsDesktop)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
            child: transport,
          ),
      ],
    );
  }
}
