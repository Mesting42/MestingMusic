import '../../library/favorite_pins_provider.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import 'favorite_tracks_search.dart';
import '../../music_platform/presentation/playlist_artwork.dart';
import '../../../shared/widgets/artwork_scroll_frontier.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import '../../../shared/widgets/automatic_song_paging.dart';
import '../../../shared/widgets/music_list_footer.dart';
import '../../music_platform/music_platform_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../history/listening_history_providers.dart';
import '../../library/library_providers.dart';
import '../../music_platform/data/cloud_library_repository.dart';
import '../../music_platform/platform_backend_providers.dart';
import '../../music_platform/netease/netease_features_page.dart';
import '../../music_platform/netease/netease_library_sections.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../music_platform/presentation/platform_design.dart';
import '../../music_platform/presentation/library_collection_masthead.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import '../../playlists/presentation/playlist_editor_dialog.dart';
import '../../../shared/models/track.dart';
import '../../themes/music_theme_tokens.dart';
import '../../themes/beta_appearance.dart';
import 'editorial_widgets.dart';
import '../../player/presentation/beta_playback_actions.dart';
import '../../library/presentation/library_access.dart';
import '../../themes/music_typography.dart';

/// One collection shell for Kugou, Mesting and guest. Ownership is supplied by
/// libraryRepositoryProvider, and no UI branch copies data between accounts.
class MusicLibraryPage extends ConsumerWidget {
  const MusicLibraryPage({this.view, super.key});
  final String? view;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = ref.watch(libraryRepositoryProvider);
    final cloud = repository is CloudLibraryRepository;
    if (view == 'favorites' || view == 'recent') {
      final value = view == 'favorites'
          ? ref.watch(favoriteDisplayTracksProvider)
          : ref
                .watch(recentPlaybackProvider)
                .whenData((items) => items.map((item) => item.track).toList());
      final recentWindow =
          view == 'recent' && ref.exists(historyTrackWindowProvider(false))
          ? ref.watch(historyTrackWindowProvider(false))
          : null;
      return PlatformStyle(
        child: value.when(
          loading: () => Column(
            children: [
              EditorialHeader(
                view == 'favorites' ? '我的喜欢' : '最近播放',
                back: true,
              ),
              MusicSkeletonLoading(
                label: view == 'favorites' ? '收藏' : '最近播放',
                child: const MusicSkeletonRows(count: 4, animated: false),
                onRetry: () => view == 'favorites'
                    ? ref.invalidate(favoriteTracksProvider)
                    : ref.invalidate(recentPlaybackProvider),
              ),
            ],
          ),
          error: (_, _) => EditorialEmpty(
            '歌曲暂时无法读取',
            onRetry: () => repository.synchronize(forcePull: true),
          ),
          data: (tracks) => view == 'favorites'
              ? FavoriteTracksSearch(
                  coverHeader: true,
                  onCreatePlaylist: () => createEditorialPlaylist(context, ref),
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
                      onRefresh: () => repository.synchronize(forcePull: true),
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
                            return LibraryCollectionMasthead(
                              title: '最近播放',
                              cover: tracks.isEmpty
                                  ? ''
                                  : tracks.first.coverAsset,
                              total: recentWindow?.total ?? tracks.length,
                              toolbarActions: [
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
                              return const PlatformFeedbackState(loading: true);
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
      );
    }
    final favorites = ref.watch(favoriteDisplayTracksProvider);
    final playlists = ref.watch(playlistsProvider);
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
            EditorialHeader(
              switch (view) {
                'favorites' => '我的喜欢',
                'playlists' => '我的歌单',
                'recent' => '最近播放',
                _ => '音乐库',
              },
              back: view != null,
              trailing: IconButton(
                tooltip: '新建歌单',
                onPressed: () => createEditorialPlaylist(context, ref),
                icon: Icon(
                  Icons.add_circle_outline_rounded,
                  color: Theme.of(context).colorScheme.primary,
                  size: 29,
                ),
              ),
            ),
            if (view == null) ...[
              const EditorialSection('常用音乐'),
              _LibraryLink(
                icon: Icons.favorite_rounded,
                tone: BetaFeatureTone.music,
                title: '我的喜欢',
                subtitle: cloud
                    ? '${ref.watch(platformAccountProvider).value?.platformLabel ?? '音乐'}云端收藏'
                    : '${favorites.value?.length ?? 0} 首歌曲',
                onTap: () => context.push('/music?view=favorites'),
              ),
              _LibraryLink(
                icon: Icons.download_rounded,
                tone: BetaFeatureTone.downloads,
                title: '已下载',
                subtitle: '离线播放、导出与下载任务',
                onTap: () => openAudioDownloads(context, downloadedOnly: true),
              ),
              if (ref.watch(usesNeteaseProvider)) ...[
                const NeteaseLibraryLinks(
                  section: NeteaseLibrarySection.common,
                ),
                const EditorialSection('收藏与订阅'),
                const NeteaseLibraryLinks(
                  section: NeteaseLibrarySection.collections,
                ),
              ],
              const EditorialSection('播放足迹'),
              _LibraryLink(
                icon: Icons.history_rounded,
                tone: BetaFeatureTone.insights,
                title: '最近播放',
                subtitle: '接着上一次的旋律',
                onTap: () => context.push('/music/library?view=recent'),
              ),
              _LibraryLink(
                icon: Icons.insights_rounded,
                tone: BetaFeatureTone.insights,
                title: '听歌回顾',
                subtitle: '你的每月与年度音乐足迹',
                onTap: () => context.push('/music/replay'),
              ),
              if (ref.watch(usesNeteaseProvider))
                const NeteaseLibraryLinks(
                  section: NeteaseLibrarySection.history,
                ),
              EditorialSection(
                '我的歌单',
                onTap: () => context.push('/music?view=playlists'),
              ),
            ],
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
            if (view == null && ref.watch(usesNeteaseProvider)) ...[
              const NeteaseLibraryLinks(
                section: NeteaseLibrarySection.playlists,
              ),
              const NeteaseLibraryLinks(section: NeteaseLibrarySection.other),
            ],
          ],
        ),
      ),
    );
  }
}

class _LibraryLink extends StatelessWidget {
  const _LibraryLink({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.tone = BetaFeatureTone.action,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final BetaFeatureTone tone;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Row(
        children: [
          Icon(icon, color: BetaAppearance.feature(context, tone), size: 26),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: context.musicThemeTokens.textPrimary,
                    fontSize: MusicTypography.bodySize,
                    fontWeight: MusicTypography.titleWeight,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: context.musicThemeTokens.textSecondary,
                    fontSize: MusicTypography.footnoteSize,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            color: context.musicThemeTokens.textMuted,
          ),
        ],
      ),
    ),
  );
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
    return tracks.isEmpty
        ? EditorialEmpty(empty)
        : Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: CollectionPlayAllButton(
                    total: count,
                    onPressed: () async {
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
                            !identical(
                              repository,
                              ref.read(libraryRepositoryProvider),
                            )) {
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
                          await playBetaSelection(
                            context,
                            ref,
                            all.first,
                            playAll: all,
                          );
                        }
                      } catch (error) {
                        if (context.mounted) {
                          showPlatformFailure(context, error);
                        }
                      }
                    },
                  ),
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
