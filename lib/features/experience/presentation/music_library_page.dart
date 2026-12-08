import '../../../shared/widgets/scroll_viewport_edges.dart';
import '../../themes/beta_appearance.dart';
import '../../../shared/widgets/beta_popup_menu_button.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../music_platform/qishui/qishui_browse_providers.dart';
import '../../music_platform/qishui/qishui_desktop_library.dart';
import '../../music_platform/qishui/qishui_providers.dart';
import '../../music_platform/qishui/qishui_mine_widgets.dart';
import '../../music_platform/qishui/qishui_models.dart';
import '../../music_platform/qishui/qishui_playlist_dialogs.dart';
import '../../music_platform/qishui/qishui_playlist_page.dart';
import '../../../shared/widgets/beta_swipe_pages.dart';
import '../../../shared/widgets/music_glass_segments.dart';
import '../../../shared/widgets/collection_track_search.dart';
import '../../../shared/widgets/playlist_loading.dart';
import '../../library/favorite_pins_provider.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import 'favorite_tracks_search.dart';
import '../../music_platform/presentation/playlist_artwork.dart';
import '../../../shared/widgets/artwork_scroll_frontier.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import '../../../shared/widgets/automatic_song_paging.dart';
import '../../../shared/widgets/music_list_footer.dart';
import '../../music_platform/music_platform_providers.dart';
import 'package:flutter/material.dart';
import '../../../core/audio/playback_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../history/listening_history_providers.dart';
import '../../library/library_providers.dart';
import '../../music_platform/data/cloud_library_repository.dart';
import '../../music_platform/data/kugou_social_repository.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/netease/netease_features_page.dart';
import '../../music_platform/netease/netease_library_sections.dart';
import '../../music_platform/netease/netease_official_ranking_page.dart';
import '../../music_platform/presentation/personal_library_sections.dart';
import '../../music_platform/presentation/kugou_listening_profile_pages.dart';
import '../../music_platform/presentation/kugou_official_page.dart';
import '../../music_platform/presentation/kugou_playlist_import_page.dart';
import '../../music_platform/presentation/kugou_social_pages.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../music_platform/presentation/platform_design.dart';
import '../../music_platform/presentation/library_collection_masthead.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import '../../playlists/presentation/playlist_editor_dialog.dart';
import '../../../shared/models/track.dart';
import 'editorial_widgets.dart';
import 'desktop_music_library.dart';
import '../../player/presentation/beta_playback_actions.dart';
import '../../library/presentation/library_access.dart';

/// One collection shell for Kugou, Mesting and guest. Ownership is supplied by
/// libraryRepositoryProvider, and no UI branch copies data between accounts.
class MusicLibraryPage extends ConsumerWidget {
  const MusicLibraryPage({this.view, this.showBack = false, super.key});
  final String? view;
  final bool showBack;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (view == null) {
      if (isWindowsDesktop) {
        final account = ref.watch(platformAccountProvider);
        // Wait for platform restoration before opening Songs. Mounting that
        // pane first would briefly read a different platform's music library.
        if (account.isLoading && !account.hasValue) {
          return const Center(child: PlatformFeedbackState(loading: true));
        }
        if (ref.watch(usesQishuiProvider)) {
          return QishuiDesktopLibrary(
            showBack: showBack,
            key: ValueKey(account.value?.ownerId),
          );
        }
      }
      return _MusicLibraryTabs(showBack: showBack);
    }
    final tab = view!.startsWith('tab-');
    final recent = view == 'recent' || view == 'tab-recent';
    final repository = ref.watch(libraryRepositoryProvider);
    final cloud = repository is CloudLibraryRepository;
    if (view == 'favorites' || recent) {
      final value = view == 'favorites'
          ? ref.watch(favoriteDisplayTracksProvider)
          : ref
                .watch(recentPlaybackProvider)
                .whenData((items) => items.map((item) => item.track).toList());
      final recentWindow =
          recent && ref.exists(historyTrackWindowProvider(false))
          ? ref.watch(historyTrackWindowProvider(false))
          : null;
      return PlatformStyle(
        child: PlaylistLoading(
          loading: value.isLoading && !value.hasValue,
          cover: !tab,
          toolbarPadding: const EdgeInsets.fromLTRB(22, 10, 22, 16),
          mastheadToolbarActions: 1,
          loadingLabel: view == 'favorites' ? '收藏' : '最近播放',
          onRetry: () => view == 'favorites'
              ? ref.invalidate(favoriteTracksProvider)
              : ref.invalidate(recentPlaybackProvider),
          child: value.when(
            skipLoadingOnReload: true,
            loading: () => const SizedBox.shrink(),
            error: (_, _) => EditorialEmpty(
              '歌曲暂时无法读取',
              onRetry: () => repository.synchronize(forcePull: true),
            ),
            data: (tracks) => view == 'favorites'
                ? FavoriteTracksSearch(
                    coverHeader: true,
                    onCreatePlaylist: () =>
                        createEditorialPlaylist(context, ref),
                    tracks: tracks,
                    header: _CollectionTracks(
                      tracks: tracks,
                      favoriteCollection: true,
                      headerOnly: true,
                      empty: '还没有收藏，点亮爱心留住喜欢的歌。',
                    ),
                    onRefresh: () => repository.synchronize(forcePull: true),
                  )
                : ListenableBuilder(
                    listenable: recentWindow ?? const AlwaysStoppedAnimation(0),
                    builder: (context, _) => AutomaticSongPaging(
                      songListId: 'library:$view',
                      enabled:
                          recentWindow != null &&
                          recentWindow.hasMore &&
                          !recentWindow.loading &&
                          recentWindow.error == null,
                      onLoadMore: () =>
                          recentWindow?.loadMore() ?? Future.value(),
                      child: MusicRefreshIndicator(
                        onRefresh: () =>
                            repository.synchronize(forcePull: true),
                        child: ListView.builder(
                          padding: EdgeInsets.only(
                            top: 0,
                            bottom: BetaContentInsets.musicBottomOf(
                              context,
                              editorialBottomClearance,
                            ),
                          ),
                          physics: const ArtworkFrontierPhysics(
                            parent: AlwaysScrollableScrollPhysics(
                              parent: BouncingScrollPhysics(),
                            ),
                          ),
                          itemCount: tracks.length + 3,
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              final search = CollectionTrackSearch(
                                tracks: tracks,
                                loadAll: recentWindow?.complete,
                                onSelected: (track) =>
                                    playBetaSelection(context, ref, track),
                              );
                              if (tab) {
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                  ),
                                  child: search,
                                );
                              }
                              return LibraryCollectionMasthead(
                                title: '最近播放',
                                showBackButton: !isWindowsDesktop,
                                search: search,
                                cover: tracks.isEmpty
                                    ? ''
                                    : tracks.first.coverAsset,
                                total: recentWindow?.total ?? tracks.length,
                                showCount: false,
                                toolbarActions: [
                                  if (!isWindowsDesktop)
                                    IconButton(
                                      tooltip: '新建歌单',
                                      onPressed: () =>
                                          createEditorialPlaylist(context, ref),
                                      icon: const Icon(
                                        Icons.add_circle_outline_rounded,
                                      ),
                                    ),
                                ],
                              );
                            }
                            if (index == 1) {
                              return _CollectionTracks(
                                tracks: tracks,
                                headerOnly: true,
                                total: recentWindow?.total,
                                loadComplete: recentWindow?.complete,
                                empty: view == 'favorites'
                                    ? '还没有收藏，点亮爱心留住喜欢的歌。'
                                    : '播放一首歌后，在这里继续聆听。',
                              );
                            }
                            if (index == tracks.length + 2) {
                              if (recentWindow?.loading == true) {
                                return const PlatformFeedbackState(
                                  loading: true,
                                );
                              }
                              if (recentWindow?.error != null) {
                                return TextButton(
                                  onPressed: recentWindow!.loadMore,
                                  child: const Text('加载未完成，点击重试'),
                                );
                              }
                              return recentWindow?.hasMore == true
                                  ? const SizedBox(height: 12)
                                  : const MusicListEnd();
                            }
                            return EditorialTrackRow(
                              track: tracks[index - 2],
                              contextTracks: tracks,
                            );
                          },
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      );
    }
    if (view == 'tab-songs') return const _LikedSongsTab();
    final account = ref.watch(platformAccountProvider).value;
    if (isWindowsDesktop && view == 'tab-playlists') {
      return DesktopLibraryPlaylists(
        key: ValueKey(account?.ownerId),
        onOpenQishui: (playlist, owned) =>
            _openQishuiPlaylist(context, ref, playlist, owned: owned),
      );
    }
    final playlists = ref.watch(playlistsProvider);
    if (account?.platform == MusicPlatform.qishui) {
      final lists = ref.watch(qishuiBrowseProvider('playlists'));
      return EditorialScroll(
        includeTopInset: !tab,
        onRefresh: () async {
          ref.invalidate(qishuiBrowseProvider('playlists'));
        },
        children: [
          if (!tab) const EditorialHeader('歌单', back: true),
          lists.when(
            loading: () => const PlatformFeedbackState(loading: true),
            error: (_, _) => EditorialEmpty(
              '歌单暂时无法加载',
              onRetry: () => ref.invalidate(qishuiBrowseProvider('playlists')),
            ),
            data: (value) {
              final playlists = (value as List)
                  .whereType<QishuiPlaylist>()
                  .toList();
              if (playlists.isEmpty) return const EditorialEmpty('还没有歌单');
              return EditorialSliver(
                sliver: QishuiMinePlaylistList(
                  playlists: playlists,
                  open: (list) => _openQishuiPlaylist(
                    context,
                    ref,
                    list,
                    owned: list.kind == 1 || list.ownerId == account!.userId,
                  ),
                ),
              );
            },
          ),
        ],
      );
    }
    final groupedPlaylists =
        account?.platform == MusicPlatform.netease ||
        account?.platform == MusicPlatform.kugou;
    final directory = ref.exists(playlistDirectoryWindowProvider)
        ? ref.watch(playlistDirectoryWindowProvider)
        : null;
    return PlatformStyle(
      child: AutomaticSongPaging(
        enabled:
            directory != null &&
            directory.hasMore &&
            !directory.loading &&
            directory.error == null,
        onLoadMore: () => directory?.loadMore() ?? Future.value(),
        child: EditorialScroll(
          includeTopInset: !tab,
          footer: directory?.loading == true
              ? const PlatformFeedbackState(loading: true)
              : directory?.error != null
              ? TextButton(
                  onPressed: directory!.loadMore,
                  child: const Text('加载未完成，点击重试'),
                )
              : directory?.hasMore == true
              ? const SizedBox(height: 12)
              : const MusicListEnd(),
          onRefresh: () async {
            await repository.synchronize(forcePull: true);
          },
          children: [
            if (!tab)
              EditorialHeader(
                '我的歌单',
                back: true,
                trailing: IconButton(
                  tooltip: '新建歌单',
                  onPressed: () => createEditorialPlaylist(context, ref),
                  icon: const Icon(Icons.add_rounded),
                ),
              ),
            if (groupedPlaylists)
              const EditorialSliver(sliver: PersonalPlaylistGroups())
            else
              playlists.when(
                loading: () => const PlatformFeedbackState(loading: true),
                error: (_, _) => EditorialEmpty(
                  '歌单暂时无法加载',
                  onRetry: () => ref.invalidate(playlistsProvider),
                ),
                data: (items) => items.isEmpty
                    ? const EditorialEmpty('还没有歌单。\n点右上角的加号，为一段心情取个名字。')
                    : EditorialSliver(
                        sliver: SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          sliver: SliverLayoutBuilder(
                            builder: (context, constraints) {
                              final columns = constraints.crossAxisExtent >= 650
                                  ? 4
                                  : 2;
                              final width =
                                  (constraints.crossAxisExtent -
                                      (columns - 1) * 16) /
                                  columns;
                              return SliverGrid.builder(
                                itemCount: items.length,
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      crossAxisSpacing: 16,
                                      mainAxisSpacing: 24,
                                      mainAxisExtent:
                                          width +
                                          MediaQuery.textScalerOf(
                                            context,
                                          ).scale(72),
                                    ),
                                itemBuilder: (context, index) {
                                  final list = items[index];
                                  return EditorialCover(
                                    cover: list.coverAsset ?? '',
                                    coverBuilder: (width, height) =>
                                        PlaylistArtwork(
                                          playlist: list,
                                          width: width,
                                          height: height,
                                        ),
                                    title: list.name,
                                    subtitle: cloud
                                        ? '${ref.watch(platformAccountProvider).value?.platformLabel ?? '音乐'}云端歌单'
                                        : '我的歌单',
                                    width: width,
                                    onTap: () => context.push(
                                      '/music/playlists/${Uri.encodeComponent(list.id)}',
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Both layouts open the same detail route and refresh its owning directory on
/// return so edits made in the detail page appear in the current playlist view.
Future<void> _openQishuiPlaylist(
  BuildContext context,
  WidgetRef ref,
  QishuiPlaylist playlist, {
  required bool owned,
}) async {
  await Navigator.of(context).push(
    betaContentRoute<void>(
      QishuiPlaylistPage(playlist: playlist, owned: owned, navigationIndex: 3),
    ),
  );
  if (context.mounted) ref.invalidate(qishuiBrowseProvider('playlists'));
}

class _MusicLibraryTabs extends ConsumerStatefulWidget {
  const _MusicLibraryTabs({required this.showBack});
  final bool showBack;

  @override
  ConsumerState<_MusicLibraryTabs> createState() => _MusicLibraryTabsState();
}

class _MusicLibraryTabsState extends ConsumerState<_MusicLibraryTabs> {
  int _page = 0;
  static const _views = ['tab-songs', 'tab-playlists', 'tab-recent'];

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(platformAccountProvider).value;
    final netease = owner?.platform == MusicPlatform.netease;
    final qishui = owner?.platform == MusicPlatform.qishui;
    final kugou = owner?.platform == MusicPlatform.kugou ? owner : null;
    final desktop = isWindowsDesktop;
    const views = _views;
    void open(Widget page) =>
        Navigator.of(context).push(betaContentRoute<void>(page));
    Future<void> createPlaylist() async {
      if (qishui) {
        await showQishuiCreatePlaylist(context, ref);
        if (context.mounted) {
          ref.invalidate(qishuiBrowseProvider('playlists'));
        }
      } else {
        await createEditorialPlaylist(context, ref);
      }
    }

    final entries = <String, VoidCallback>{
      '新建歌单': createPlaylist,
      if (qishui)
        '导入歌单': () async {
          await showQishuiImportPlaylist(context, ref);
          if (context.mounted) {
            ref.invalidate(qishuiBrowseProvider('playlists'));
          }
        },
      '已下载': () => openAudioDownloads(context, downloadedOnly: true),
      '听歌回顾': () => context.push('/music/replay'),
      if (netease) ...{
        '网易云听歌排行': () => open(const NeteaseOfficialRankingPage()),
        '收藏与订阅': () => open(const _NeteaseLibraryLinksPage()),
      },
      if (kugou != null) ...{
        '关注的歌手': () => open(
          PlatformPageFrame(
            title: '关注的歌手',
            child: KugouContactList(
              owner: kugou,
              group: KugouContacts.following,
              initialKind: KugouFollowingKind.singer,
            ),
          ),
        ),
        '酷狗听歌统计': () => open(
          KugouListeningStatisticsPage(
            session: kugou,
            onOpenOfficial: (uri) =>
                openKugouOfficialPage(context, ref, kugou, uri),
          ),
        ),
        '导入歌单': () => open(KugouPlaylistImportPage(owner: kugou)),
      },
    };
    void selectView(int index) {
      if (index != _page) setState(() => _page = index);
    }

    final more = BetaPopupMenuButton<String>(
      tooltip: '音乐库更多操作',
      overArtwork: false,
      // Match the geometry animation used by the profile's anchored menu.
      profileMotion: desktop,
      icon: Icon(
        Icons.more_horiz_rounded,
        color: !desktop && netease ? BetaAppearance.neteaseMenuDots : null,
      ),
      onSelected: (entry) => entries[entry]?.call(),
      itemBuilder: (context) => [
        for (final label in entries.keys)
          PopupMenuItem(value: label, child: Text(label)),
      ],
    );
    return PlatformStyle(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (desktop)
            DesktopLibraryHeader(
              selected: _page,
              showBack: widget.showBack,
              onSelected: selectView,
              more: more,
            )
          else ...[
            SizedBox(height: MediaQuery.paddingOf(context).top + 10),
            EditorialHeader('音乐库', back: widget.showBack, trailing: more),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: MusicGlassSegments<int>(
                expand: true,
                groupValue: _page,
                onValueChanged: (next) {
                  if (next != null) selectView(next);
                },
                children: const {0: Text('歌曲'), 1: Text('歌单'), 2: Text('最近播放')},
              ),
            ),
          ],
          Expanded(
            child: ClipRect(
              child: BetaSwipePages(
                index: _page,
                length: views.length,
                onChanged: selectView,
                itemBuilder: (context, index) => ScrollViewportEdges(
                  key: PageStorageKey(views[index]),
                  child: MusicLibraryPage(view: views[index]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NeteaseLibraryLinksPage extends StatelessWidget {
  const _NeteaseLibraryLinksPage();

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    title: '收藏与订阅',
    child: const EditorialScroll(
      includeTopInset: false,
      children: [
        NeteaseLibraryLinks(section: NeteaseLibrarySection.collections),
        NeteaseLibraryLinks(section: NeteaseLibrarySection.history),
        NeteaseLibraryLinks(section: NeteaseLibrarySection.playlists),
        NeteaseLibraryLinks(section: NeteaseLibrarySection.common),
        NeteaseLibraryLinks(section: NeteaseLibrarySection.other),
      ],
    ),
  );
}

class _LikedSongsTab extends ConsumerWidget {
  const _LikedSongsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(favoriteDisplayTracksProvider);
    final repository = ref.watch(libraryRepositoryProvider);
    final window = ref.exists(favoriteTrackWindowProvider)
        ? ref.watch(favoriteTrackWindowProvider)
        : null;
    final rowExtent = EditorialTrackRow.fixedExtentOf(context);
    Future<void> refresh() => repository.synchronize(forcePull: true);
    return value.when(
      skipLoadingOnReload: true,
      loading: () => const PlatformFeedbackState(loading: true),
      error: (_, _) => EditorialEmpty('收藏暂时无法读取', onRetry: refresh),
      data: (tracks) => ListenableBuilder(
        listenable: window ?? const AlwaysStoppedAnimation(0),
        builder: (context, _) => AutomaticSongPaging(
          songListId: 'library:tab-songs',
          enabled:
              window != null &&
              window.hasMore &&
              !window.loading &&
              window.error == null,
          onLoadMore: () async {
            await window?.loadMore();
          },
          child: EditorialScroll(
            includeTopInset: false,
            // Limit first-entry lookahead without changing the artwork or
            // pagination policy as the user starts scrolling.
            cacheExtent: 140,
            onRefresh: refresh,
            footer: window?.loading == true
                ? const PlatformFeedbackState(loading: true)
                : window?.error != null
                ? TextButton(
                    onPressed: window!.loadMore,
                    child: const Text('继续加载收藏'),
                  )
                : const MusicListEnd(),
            children: [
              _CollectionTracks(
                tracks: tracks,
                headerOnly: true,
                favoriteCollection: true,
                empty: '还没有收藏，点亮爱心留住喜欢的歌。',
              ),
              EditorialSliver(sliver: _likedRows(tracks, rowExtent)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _likedRows(List<Track> tracks, double? rowExtent) {
    Widget row(BuildContext context, int index) =>
        EditorialTrackRow(track: tracks[index], contextTracks: tracks);
    // The shared extent check keeps natural layout under large/bold text.
    return rowExtent == null
        ? SliverList.builder(itemCount: tracks.length, itemBuilder: row)
        : SliverFixedExtentList.builder(
            itemExtent: rowExtent,
            itemCount: tracks.length,
            itemBuilder: row,
          );
  }
}

class _CollectionTracks extends ConsumerWidget {
  const _CollectionTracks({
    required this.tracks,
    required this.empty,
    this.headerOnly = false,
    this.favoriteCollection = false,
    this.loadComplete,
    this.total,
  });
  final List<Track> tracks;
  final String empty;
  final bool headerOnly, favoriteCollection;
  final Future<List<Track>> Function()? loadComplete;
  final int? total;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = favoriteCollection
        ? ref.watch(favoriteCollectionCountProvider)
        : total ?? tracks.length;
    Future<void> playAll([PlaybackOrder? order]) async {
      final repository = ref.read(libraryRepositoryProvider);
      final window = ref.exists(favoriteTrackWindowProvider)
          ? ref.read(favoriteTrackWindowProvider)
          : null;
      try {
        var all = loadComplete != null
            ? await loadComplete!()
            : favoriteCollection && window != null
            ? await window.complete()
            : tracks;
        // A completed page read must not publish another account's queue.
        if (!context.mounted ||
            !identical(repository, ref.read(libraryRepositoryProvider))) {
          return;
        }
        if (favoriteCollection) {
          all = ref
              .read(favoritePinsProvider)
              .apply(
                ref.read(activeLibraryOwnerProvider),
                all,
                all.map((t) => t.id).toSet(),
              );
        }
        if (all.isNotEmpty) {
          bool current() =>
              context.mounted &&
              identical(repository, ref.read(libraryRepositoryProvider));
          if (order == null) {
            await playBetaSelection(
              context,
              ref,
              all.first,
              playAll: all,
              stillCurrent: current,
            );
          } else {
            await playBetaCollection(
              context,
              ref,
              all,
              order,
              stillCurrent: current,
            );
          }
        }
      } catch (error) {
        if (context.mounted) {
          showPlatformFailure(context, error);
        }
      }
    }

    return tracks.isEmpty
        ? EditorialEmpty(empty)
        : Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 16),
                child: PlaylistSongToolbar(
                  total: count,
                  playLeading: true,
                  onPlayWithOrder: playAll,
                ),
              ),
              if (!headerOnly)
                for (final track in tracks)
                  EditorialTrackRow(track: track, contextTracks: tracks),
            ],
          );
  }
}

/// The repository is captured before opening the editor. If the active owner
/// changes while a user edits, saving stops rather than writing to either user.
Future<void> createEditorialPlaylist(
  BuildContext context,
  WidgetRef ref,
) async {
  if (!await ensureLibraryAccess(
        context,
        ref,
        reason: '登录后才能创建自己的歌单',
        redirect: '/music/library',
      ) ||
      !context.mounted) {
    return;
  }
  final repository = ref.read(libraryRepositoryProvider);
  final draftId = 'playlist_${DateTime.now().microsecondsSinceEpoch}';
  await showPlaylistEditorDialog(
    context,
    onSave: (draft) async {
      if (!identical(ref.read(libraryRepositoryProvider), repository)) {
        throw StateError('账号已变化，请返回后重新创建');
      }
      await repository.createPlaylist(
        id: draftId,
        name: draft.name,
        description: draft.description,
        coverAsset: draft.coverAsset,
      );
    },
  );
}
