import '../../../core/platform/windows_desktop.dart';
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
    // Platform playlist artwork can have a heart baked into the image.
    cover: isWindowsDesktop
        ? trackCover ?? ''
        : (cloudCover?.isNotEmpty == true ? cloudCover! : trackCover ?? ''),
  );
});

class PersonalLikedPlaylist extends ConsumerWidget {
  const PersonalLikedPlaylist({this.desktopCard = false, super.key});
  final bool desktopCard;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(_personalFavoriteSummary);
    final scheme = Theme.of(context).colorScheme;
    Widget cover(double size) => favorites.cover.isNotEmpty
        ? ArtworkImage(
            uri: favorites.cover,
            width: size,
            height: size,
            decodeWidth: size,
            fit: desktopCard ? BoxFit.contain : BoxFit.cover,
            retryOnNetworkError: true,
          )
        : ColoredBox(
            color: scheme.surfaceContainerHigh,
            child: Center(
              child: Icon(
                desktopCard
                    ? CupertinoIcons.music_note
                    : CupertinoIcons.heart_fill,
                size: size * .28,
                color: desktopCard
                    ? scheme.onSurfaceVariant
                    : BetaAppearance.favorite(scheme.brightness),
              ),
            ),
          );
    void open() => context.push('/music?view=favorites');
    if (desktopCard) {
      return ProfilePlaylistCard(
        title: '我喜欢的音乐',
        subtitle: '${favorites.count} 首歌曲',
        artwork: LayoutBuilder(builder: (_, size) => cover(size.maxWidth)),
        onOpen: open,
      );
    }
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox.square(dimension: 64, child: cover(64)),
      ),
      title: const Text(
        '我喜欢的音乐',
        style: TextStyle(fontWeight: MusicTypography.titleWeight),
      ),
      subtitle: Text('${favorites.count} 首歌曲'),
      trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
      onTap: open,
    );
  }
}

class ProfilePlaylistCard extends StatelessWidget {
  const ProfilePlaylistCard({
    required this.title,
    required this.artwork,
    required this.onOpen,
    this.subtitle,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget artwork;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radius = BorderRadius.circular(12);
    return InkWell(
      borderRadius: radius,
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: radius,
            child: AspectRatio(aspectRatio: 1, child: artwork),
          ),
          const SizedBox(height: 7),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
          if (subtitle case final value?)
            Text(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class PersonalPlaylistGroups extends ConsumerWidget {
  const PersonalPlaylistGroups({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
        if (isWindowsDesktop && items.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                final count = (constraints.crossAxisExtent / 155).floor().clamp(
                  1,
                  6,
                );
                final width =
                    (constraints.crossAxisExtent - 14 * (count - 1)) / count;
                return SliverGrid.builder(
                  itemCount: items.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: count,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 16,
                    mainAxisExtent:
                        width + MediaQuery.textScalerOf(context).scale(40),
                  ),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return ProfilePlaylistCard(
                      key: ValueKey('profile-playlist:$owner:${item.id}'),
                      title: item.name,
                      artwork: PlaylistArtwork(
                        playlist: item,
                        width: width,
                        height: width,
                      ),
                      onOpen: () => context.push(
                        '/music/playlists/${Uri.encodeComponent(item.id)}',
                      ),
                    );
                  },
                );
              },
            ),
          )
        else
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
                  style: const TextStyle(
                    fontWeight: MusicTypography.titleWeight,
                  ),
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
