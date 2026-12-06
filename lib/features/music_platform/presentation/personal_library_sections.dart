import '../../../shared/widgets/beta_anchored_menu.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../experience/presentation/editorial_widgets.dart';
import '../../library/library_providers.dart';
import '../../themes/beta_appearance.dart';
import '../../themes/music_typography.dart';
import '../data/cloud_library_repository.dart';
import '../data/platform_library_repository.dart';
import '../music_platform_providers.dart';
import '../netease/netease_library_repository.dart';
import 'playlist_artwork.dart';

/// The page displays only a count and the first cover, not every track field.
/// A metadata/availability update for another one of 674 favorites must not
/// rebuild the avatar, glass controls or playlist slivers.
final _personalFavoriteSummary = Provider((ref) {
  final count = ref.watch(favoriteCollectionCountProvider);
  final repository = ref.watch(libraryRepositoryProvider);
  final cloudCover = switch (repository) {
    NeteaseLibraryRepository repo => ref.watch(
      playlistsProvider.select((_) => repo.likedPlaylistCover),
    ),
    PlatformLibraryRepository repo => ref.watch(
      playlistsProvider.select((_) => repo.likedPlaylist?.coverAsset),
    ),
    _ => null,
  };
  final trackCover = ref.watch(
    favoriteTracksProvider.select(
      (value) => value.value?.firstOrNull?.coverAsset,
    ),
  );
  return (
    count: count,
    cover: cloudCover?.isNotEmpty == true ? cloudCover! : trackCover ?? '',
  );
});

class PersonalLikedPlaylist extends ConsumerWidget {
  const PersonalLikedPlaylist({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(_personalFavoriteSummary);
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox.square(
          dimension: 64,
          child: favorites.cover.isNotEmpty
              ? ArtworkImage(
                  uri: favorites.cover,
                  width: 64,
                  height: 64,
                  decodeWidth: 64,
                  decodeHeight: 64,
                  retryOnNetworkError: true,
                )
              : ColoredBox(
                  color: scheme.surfaceContainerLow,
                  child: Icon(
                    CupertinoIcons.heart_fill,
                    color: BetaAppearance.favorite(scheme.brightness),
                  ),
                ),
        ),
      ),
      title: const Text(
        '我喜欢的音乐',
        style: TextStyle(fontWeight: MusicTypography.titleWeight),
      ),
      subtitle: Text('${favorites.count} 首歌曲'),
      trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
      onTap: () => context.push('/music?view=favorites'),
    );
  }
}

enum _PlaylistOrder { directory, name }

class PersonalPlaylistGroups extends ConsumerStatefulWidget {
  const PersonalPlaylistGroups({this.showOrder = false, super.key});

  final bool showOrder;

  @override
  ConsumerState<PersonalPlaylistGroups> createState() =>
      _PersonalPlaylistGroupsState();
}

class _PersonalPlaylistGroupsState
    extends ConsumerState<PersonalPlaylistGroups> {
  _PlaylistOrder _order = _PlaylistOrder.directory;

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(playlistsProvider);
    final repository = ref.watch(libraryRepositoryProvider);
    final owner = ref.watch(
      platformAccountProvider.select((a) => a.value?.ownerId),
    );
    final lists = playlists.value ?? const <UserPlaylist>[];
    final liked = switch (repository) {
      NeteaseLibraryRepository repo => repo.likedPlaylistId,
      PlatformLibraryRepository repo => repo.likedPlaylist?.id,
      _ => null,
    };
    final owned = <UserPlaylist>[], saved = <UserPlaylist>[];
    for (final playlist in lists) {
      if (playlist.id == liked) continue;
      if (repository is! CloudLibraryRepository ||
          repository.canManage(playlist.id)) {
        owned.add(playlist);
      } else {
        saved.add(playlist);
      }
    }
    if (widget.showOrder && _order == _PlaylistOrder.name) {
      int compare(UserPlaylist a, UserPlaylist b) => a.name.compareTo(b.name);
      owned.sort(compare);
      saved.sort(compare);
    }
    Widget group(String title, List<UserPlaylist> items) => SliverMainAxisGroup(
      slivers: [
        _LibraryPart(
          child: EditorialSection(
            '$title · ${items.length}',
            fontWeight: MusicTypography.titleWeight,
          ),
        ),
        if (items.isEmpty)
          _LibraryPart(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
              child: Text(
                '还没有$title',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        SliverList.builder(
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return ListTile(
              key: ValueKey('profile-playlist:$owner:${item.id}'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 22,
                vertical: 7,
              ),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: PlaylistArtwork(playlist: item, width: 64, height: 64),
              ),
              title: Text(
                item.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: MusicTypography.titleWeight),
              ),
              subtitle: Text(title == '创建的歌单' ? '我的歌单' : '收藏的歌单'),
              trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
              onTap: () => context.push(
                '/music/playlists/${Uri.encodeComponent(item.id)}',
              ),
            );
          },
        ),
      ],
    );
    return SliverMainAxisGroup(
      slivers: [
        if (playlists.isLoading)
          const _LibraryPart(
            child: Padding(
              padding: EdgeInsets.all(22),
              child: BetaActivityIndicator(),
            ),
          ),
        if (playlists.hasError)
          _LibraryPart(
            child: EditorialEmpty(
              '歌单暂时无法加载',
              onRetry: () => ref.invalidate(playlistsProvider),
            ),
          ),
        if (widget.showOrder)
          _LibraryPart(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Align(
                alignment: Alignment.centerRight,
                child: BetaAnchoredMenu<_PlaylistOrder>(
                  tooltip: '歌单排序',
                  value: _order,
                  values: _PlaylistOrder.values,
                  label: (order) =>
                      order == _PlaylistOrder.name ? '按名称' : '默认顺序',
                  onSelected: (order) => setState(() => _order = order),
                ),
              ),
            ),
          ),
        group('创建的歌单', owned),
        group('收藏的歌单', saved),
      ],
    );
  }
}

class _LibraryPart extends StatelessWidget {
  const _LibraryPart({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      SliverToBoxAdapter(child: RepaintBoundary(child: child));
}
