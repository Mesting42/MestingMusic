import '../../../shared/widgets/collection_track_search.dart';
import '../../../shared/widgets/playlist_loading.dart';
import 'platform_search_landing.dart' show PlatformExploreSongsPage;
import '../data/platform_explore.dart';
import '../../../shared/widgets/music_list_footer.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../platform_backend_providers.dart';
import '../domain/platform_session.dart';
import '../../../core/audio/playback_mode.dart';
import 'package:flutter/material.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../core/cache/cached_browse_loader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/models/track.dart';
import 'library_collection_masthead.dart';
import 'desktop_artist_masthead.dart';
import 'kugou_artist_portrait.dart';
import '../../../shared/widgets/artwork_image.dart';
import 'platform_ranking_header.dart';
import '../../../shared/widgets/automatic_song_paging.dart';
import '../../experience/presentation/editorial_widgets.dart';
import '../music_platform_providers.dart';
import '../data/platform_catalog.dart';
import '../data/platform_category_search.dart';
import '../data/music_platform_api.dart';
import 'platform_design.dart';
import '../netease/netease_features_page.dart';
import '../netease/netease_features_repository.dart';
import '../netease/netease_user_providers.dart';
import '../../../shared/widgets/music_glass_segments.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import 'platform_play_all_button.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import '../../player/presentation/beta_playback_actions.dart';
import 'platform_feedback.dart';

/// Read-only real catalogue details; selected songs use the shared audio owner
/// and account-guarded library actions. No surrounding list is an implicit queue.
class PlatformCatalogDetailPage extends ConsumerStatefulWidget {
  const PlatformCatalogDetailPage({
    required this.hit,
    this.compactAlbumActions = false,
    super.key,
  });
  final PlatformSearchHit hit;
  final bool compactAlbumActions;
  @override
  ConsumerState<PlatformCatalogDetailPage> createState() =>
      _PlatformCatalogDetailPageState();
}

class _PlatformCatalogDetailPageState
    extends ConsumerState<PlatformCatalogDetailPage> {
  final _browse = CachedBrowseLoader();
  final _tracks = <Track>[];
  bool _busy = false, _more = true, _playingAll = false;
  int _page = 0;
  String? _error;
  int _sourceOffset = 0;
  String _artistSection = '音乐';
  Future<NeteaseBatch>? _artistAlbums;
  Future<List<String>>? _artistActivity;
  late final String? _owner, _token;
  @override
  void initState() {
    super.initState();
    final account = ref.read(platformAccountProvider).value;
    _owner = account?.ownerId;
    _token = account?.token;
    if (widget.hit.kind != PlatformSearchKind.playlists) {
      Future<void>.microtask(_load);
    }
  }

  Future<void> _load() async {
    if (_busy || !_more) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ref.read(musicPlatformApiProvider);
    final identity = ref.read(platformAccountProvider).value;
    try {
      final hit = widget.hit;
      if (hit.kind == PlatformSearchKind.playlists && hit.globalId.isEmpty) {
        throw const MusicPlatformException('平台未返回可打开的歌单标识，请返回后重试');
      }
      final List<Track> fresh;
      final int rowCount;
      bool? sourceMore;
      if (identity?.platform == MusicPlatform.netease) {
        final repository = ref.read(neteaseMusicRepositoryProvider);
        final start = _sourceOffset;
        final page = await _browse.load(
          key: 'netease-tracks:$start',
          request: () => repository.categoryTrackPage(hit, offset: start),
          onUpdate: (previous, current) {
            if (!mounted ||
                ref.read(platformAccountProvider).value?.ownerId != _owner ||
                ref.read(platformAccountProvider).value?.token != _token) {
              return;
            }
            setState(() {
              replaceBrowsePage(
                _tracks,
                previous.items,
                current.items,
                (track) => track.id,
                fallbackIndex: start,
              );
              if (_sourceOffset == previous.nextOffset) {
                _sourceOffset = current.nextOffset;
                _more = current.hasMore;
              }
            });
          },
        );
        fresh = page.items;
        rowCount = page.nextOffset - start;
        _sourceOffset = page.nextOffset;
        sourceMore = page.hasMore;
      } else {
        final page = _page + 1;
        final path = switch (hit.kind) {
          PlatformSearchKind.artists => '/artist/audios',
          PlatformSearchKind.albums => '/album/songs',
          _ => '/playlist/track/all',
        };
        final query = <String, String>{
          if (hit.kind == PlatformSearchKind.artists) 'id': hit.id,
          if (hit.kind == PlatformSearchKind.albums) 'album_id': hit.id,
          if (hit.kind == PlatformSearchKind.playlists)
            'global_collection_id': hit.globalId,
          'page': '$page',
          'pagesize': '30',
        };
        final payload = await _browse.load(
          key: page,
          request: () => api.get(path, query: query, expectedSession: identity),
          onUpdate: (previous, current) {
            if (!mounted ||
                ref.read(platformAccountProvider).value?.ownerId != _owner ||
                ref.read(platformAccountProvider).value?.token != _token) {
              return;
            }
            setState(() {
              replaceBrowsePage(
                _tracks,
                PlatformCatalog.tracks(PlatformCatalog.rows(previous)),
                PlatformCatalog.tracks(PlatformCatalog.rows(current)),
                (track) => track.id,
                fallbackIndex: (page - 1) * 30,
              );
              if (page == _page) {
                _more = PlatformCatalog.rows(current).length >= 30;
              }
            });
          },
        );
        final rows = PlatformCatalog.rows(payload);
        fresh = PlatformCatalog.tracks(rows);
        rowCount = rows.length;
      }
      if (!mounted ||
          ref.read(platformAccountProvider).value?.ownerId !=
              identity?.ownerId ||
          ref.read(platformAccountProvider).value?.token != identity?.token) {
        return;
      }
      setState(() {
        final ids = _tracks.map((t) => t.id).toSet();
        final added = fresh.where((t) => ids.add(t.id)).toList();
        _tracks.addAll(added);
        _page++;
        _more = sourceMore ?? (rowCount >= 30 && added.isNotEmpty);
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is MusicPlatformException
              ? error.message
              : '加载未完成，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _browse.dispose();
    super.dispose();
  }

  bool get _currentCollection =>
      mounted &&
      ref.read(platformAccountProvider).value?.ownerId == _owner &&
      ref.read(platformAccountProvider).value?.token == _token;

  Future<List<Track>> _completeTracks() async {
    while (_more && _currentCollection) {
      final before = _page;
      final itemCount = _tracks.length;
      await _load();
      if (_error != null) throw StateError(_error!);
      if (_more && _page == before) throw StateError('完整歌曲列表尚未加载，请重试');
      if (_more && _tracks.length == itemCount) {
        throw StateError('来源重复返回相同内容，请重试');
      }
    }
    return _currentCollection ? List<Track>.of(_tracks) : <Track>[];
  }

  Future<void> _playAll([PlaybackOrder? order]) async {
    if (_busy || _playingAll) return;
    setState(() => _playingAll = true);
    try {
      final queue = await _completeTracks();
      if (mounted && _currentCollection && queue.isNotEmpty) {
        if (order == null) {
          await playBetaSelection(
            context,
            ref,
            queue.first,
            playAll: queue,
            stillCurrent: () => _currentCollection,
          );
        } else {
          await playBetaCollection(
            context,
            ref,
            queue,
            order,
            stillCurrent: () => _currentCollection,
          );
        }
      }
    } catch (error) {
      if (mounted) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _playingAll = false);
    }
  }

  /// Artist information has its own compact navigation. Album/song collection
  /// headers must not push the artist's album/MV/follow actions out of reach.
  Widget _artistHeader(BuildContext context) => ref.watch(usesNeteaseProvider)
      ? _neteaseArtistHeader(context)
      : Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(50),
                    child: KugouArtistPortrait(
                      artistId: widget.hit.id,
                      cover: widget.hit.cover,
                      size: 80,
                    ),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (widget.hit.subtitle.isNotEmpty) ...[
                          Text(
                            widget.hit.subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 8),
                        ],
                        PlatformPlayAllButton(
                          loading: _playingAll,
                          onPressed: _busy || _tracks.isEmpty ? null : _playAll,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );

  Widget _neteaseArtistHeader(BuildContext context) {
    final hit = widget.hit;
    final info = ref.watch(neteaseArtistProfileProvider(hit.id)).value;
    final desktop = isWindowsDesktop;
    final name = info?.name.isNotEmpty == true ? info!.name : hit.title;
    final cover = info?.cover.isNotEmpty == true ? info!.cover : hit.cover;
    final portrait = [
      info?.portrait,
      hit.cover,
      cover,
    ].whereType<String>().firstWhere((uri) => uri.isNotEmpty, orElse: () => '');
    final role = info?.role.isNotEmpty == true ? info!.role : hit.subtitle;
    final subtitle = [
      if (role.isNotEmpty) role,
      if (info?.fans case final int fans) '$fans 粉丝',
    ].join(' · ');
    final uid = info?.userId;
    final features = NeteaseFeaturesRepository(
      ref.watch(neteaseMusicRepositoryProvider),
    );
    Future<NeteaseBatch> albums() =>
        features.load(NeteaseFeed.artistAlbums, id: hit.id);
    Future<List<String>> activity() =>
        ref.read(neteaseUserRepositoryProvider).publicActivity(uid!);
    void selectSection(String section) {
      setState(() {
        _artistSection = section;
        if (section == '专辑') _artistAlbums ??= albums();
        if (section == '动态' && uid != null) {
          _artistActivity ??= activity();
        }
      });
    }

    void pushFeed(NeteaseFeed feed) =>
        openNeteaseFeed(context, feed, id: hit.id);
    final playAll = PlatformPlayAllButton(
      loading: _playingAll,
      onPressed: _busy || _tracks.isEmpty ? null : _playAll,
    );
    final resourceActions = NeteaseResourceActions(
      compactArtist: desktop,
      item: NeteaseItem(id: hit.id, name: name, kind: NeteaseEntity.artist),
    );
    return Padding(
      padding: desktop
          ? const EdgeInsets.fromLTRB(24, 16, 24, 8)
          : const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (desktop) ...[
            DesktopArtistMasthead(
              name: name,
              portrait: portrait,
              subtitle: subtitle,
              biography: info?.bio ?? '',
              actions: [playAll, resourceActions],
            ),
            const SizedBox(height: 18),
            DesktopArtistSections(
              selected: _artistSection,
              sections: {
                '音乐': () => selectSection('音乐'),
                '专辑': () => selectSection('专辑'),
                'MV': () => pushFeed(NeteaseFeed.artistMvs),
                '动态': () => selectSection('动态'),
                '相似歌手': () => pushFeed(NeteaseFeed.similarArtists),
              },
            ),
          ] else ...[
            if (cover.isNotEmpty) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: ArtworkImage(
                  uri: cover,
                  height: 150,
                  width: double.infinity,
                ),
              ),
              const SizedBox(height: 14),
            ],
            Text(name, style: Theme.of(context).textTheme.headlineSmall),
            if (subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(subtitle),
              ),
            if (info?.bio.isNotEmpty == true)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  info!.bio,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            resourceActions,
            const SizedBox(height: 6),
            MusicGlassSegments<String>(
              expand: true,
              groupValue: _artistSection,
              children: const {
                '音乐': Text('音乐'),
                '专辑': Text('专辑'),
                '动态': Text('动态'),
              },
              onValueChanged: (section) {
                if (section != null) selectSection(section);
              },
            ),
          ],
          const SizedBox(height: 14),
          if (_artistSection == '音乐') ...[
            if (desktop)
              Text('歌曲', style: Theme.of(context).textTheme.titleLarge)
            else
              playAll,
          ] else if (_artistSection == '专辑')
            FutureBuilder<NeteaseBatch>(
              future: _artistAlbums,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: () => setState(() => _artistAlbums = albums()),
                    child: const Text('专辑读取失败，重试'),
                  );
                }
                final page = snapshot.data;
                if (page == null) {
                  return const Center(child: BetaActivityIndicator());
                }
                if (page.items.isEmpty) return const Text('暂无公开专辑');
                return Column(
                  children: [
                    for (final item in page.items)
                      ListTile(
                        leading: ArtworkImage(
                          uri: item.cover,
                          width: 44,
                          height: 44,
                        ),
                        title: Text(item.name),
                        onTap: () => openNeteaseItem(context, item),
                      ),
                    if (page.more)
                      TextButton(
                        onPressed: () => openNeteaseFeed(
                          context,
                          NeteaseFeed.artistAlbums,
                          id: hit.id,
                        ),
                        child: const Text('查看全部专辑'),
                      ),
                  ],
                );
              },
            )
          else if (uid == null)
            const Text('平台暂未提供关联的动态主页')
          else
            FutureBuilder<List<String>>(
              future: _artistActivity ??= activity(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: () =>
                        setState(() => _artistActivity = activity()),
                    child: const Text('动态读取失败，重试'),
                  );
                }
                final posts = snapshot.data;
                if (posts == null) {
                  return const Center(child: BetaActivityIndicator());
                }
                return posts.isEmpty
                    ? const Text('暂无可查看的公开动态')
                    : Column(
                        children: posts
                            .map((post) => ListTile(title: Text(post)))
                            .toList(),
                      );
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hit.kind == PlatformSearchKind.playlists) {
      return PlatformExploreSongsPage(
        item: PlatformExploreItem(
          id: widget.hit.globalId.isEmpty ? widget.hit.id : widget.hit.globalId,
          title: widget.hit.title,
          cover: widget.hit.cover,
          kind: PlatformExploreKind.playlist,
        ),
      );
    }
    final account = ref.watch(platformAccountProvider).value;
    if (account?.ownerId != _owner || account?.token != _token) {
      return PlatformPageFrame(
        title: widget.hit.title,
        child: const EditorialEmpty('账号已变化，请返回后重新打开'),
      );
    }
    final coverHeader = widget.hit.kind != PlatformSearchKind.artists;
    final netease = ref.watch(usesNeteaseProvider);
    final albumMenu =
        isWindowsDesktop &&
        netease &&
        widget.compactAlbumActions &&
        widget.hit.kind == PlatformSearchKind.albums;
    final desktopArtist =
        isWindowsDesktop && !coverHeader && ref.watch(usesNeteaseProvider);
    final tracksVisible =
        coverHeader ||
        account?.platform != MusicPlatform.netease ||
        _artistSection == '音乐';
    return PlatformPageFrame(
      title: widget.hit.title,
      headerInScroll: coverHeader || desktopArtist,
      child: PlatformRankingScrollShell(
        softEdges: widget.hit.kind == PlatformSearchKind.playlists,
        title: widget.hit.title,
        enabled: coverHeader,
        child: PlaylistLoading(
          loading: coverHeader && _busy && _tracks.isEmpty && _error == null,
          cover: true,
          child: AutomaticSongPaging(
            songListId:
                'catalog:${widget.hit.kind.name}:${widget.hit.globalId.isEmpty ? widget.hit.id : widget.hit.globalId}',
            enabled:
                tracksVisible &&
                _more &&
                !_busy &&
                !_playingAll &&
                _error == null,
            onLoadMore: _load,
            child: ListView.builder(
              cacheExtent: MediaQuery.sizeOf(context).height,
              key: PageStorageKey(
                'catalog-${widget.hit.kind.name}-${widget.hit.id}',
              ),
              padding: BetaContentInsets.musicPaddingOf(
                context,
                EdgeInsets.only(bottom: 190),
              ),
              itemCount: tracksVisible ? _tracks.length + 2 : 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  if (!coverHeader) return _artistHeader(context);
                  final play = PlaylistSongToolbar(
                    playLeading: true,
                    loading: _playingAll,
                    total: _more ? null : _tracks.length,
                    loadedCount: _more ? _tracks.length : null,
                    onPlayWithOrder: _busy || _tracks.isEmpty ? null : _playAll,
                  );
                  final resourceActions = netease
                      ? NeteaseResourceActions(
                          item: NeteaseItem(
                            id: widget.hit.id,
                            name: widget.hit.title,
                            kind: NeteaseEntity.album,
                          ),
                          inHeaderMenu: albumMenu,
                        )
                      : null;
                  return Column(
                    children: [
                      LibraryCollectionMasthead(
                        title: widget.hit.title,
                        cover: widget.hit.cover.isNotEmpty
                            ? widget.hit.cover
                            : _tracks.firstOrNull?.coverAsset ?? '',
                        total: _tracks.length,
                        detailAction: isWindowsDesktop ? play : null,
                        toolbarActions: [if (albumMenu) resourceActions!],
                        showCount: false,
                        hidePlaylistPlatformLabel:
                            widget.hit.kind == PlatformSearchKind.playlists,
                        search: CollectionTrackSearch(
                          tracks: List<Track>.of(_tracks),
                          loadAll: _busy ? null : _completeTracks,
                          onSelected: (track) => playBetaSelection(
                            context,
                            ref,
                            track,
                            stillCurrent: () =>
                                mounted &&
                                ref
                                        .read(platformAccountProvider)
                                        .value
                                        ?.ownerId ==
                                    _owner &&
                                ref
                                        .read(platformAccountProvider)
                                        .value
                                        ?.token ==
                                    _token,
                          ),
                        ),
                      ),
                      if (!isWindowsDesktop)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
                          child: play,
                        ),
                      if (!albumMenu) ?resourceActions,
                    ],
                  );
                }
                if (index <= _tracks.length) {
                  return EditorialTrackRow(
                    track: _tracks[index - 1],
                    contextTracks: _tracks,
                  );
                }
                if (_busy) return const PlatformFeedbackState(loading: true);
                if (_error != null) {
                  return TextButton(onPressed: _load, child: Text(_error!));
                }
                return _tracks.isEmpty
                    ? const EditorialEmpty('平台暂未返回歌曲')
                    : _more
                    ? const SizedBox(height: 12)
                    : const MusicListEnd();
              },
            ),
          ),
        ),
      ),
    );
  }
}
