import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/cache/cached_browse_provider.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../data/platform_explore.dart';
import '../data/platform_public_playlist.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../netease/netease_item_artwork.dart';

typedef SharedPlaylistIdentity = ({MusicPlatform platform, String id});

/// Resolve only visible cards whose message has no cover. Identity and the
/// current platform session bound the existing catalogue metadata request.
final sharedPlaylistCoverProvider = FutureProvider.autoDispose
    .family<String, SharedPlaylistIdentity>((ref, identity) async {
      final owner = ref.watch(platformAccountProvider).value;
      if (owner == null || owner.platform != identity.platform) return '';
      if (identity.platform == MusicPlatform.netease) {
        final artwork = ref.watch(neteaseArtworkRepositoryProvider);
        final covers = await cachedBrowse(
          ref,
          () => artwork.playlist(identity.id),
        );
        return covers.firstOrNull ?? '';
      }
      final api = ref.watch(musicPlatformApiProvider);
      final repo = PublicPlaylistRepository(
        api: api,
        owner: owner,
        isCurrent: () =>
            ref.mounted &&
            identical(ref.read(platformAccountProvider).value, owner),
      );
      final result = await cachedBrowse(
        ref,
        () => repo.info(
          PlatformExploreItem(
            id: identity.id,
            title: '',
            cover: '',
            kind: PlatformExploreKind.playlist,
          ),
        ),
      );
      return result.cover;
    }, retry: (_, _) => null);

class SharedPlaylistChatCard extends ConsumerWidget {
  const SharedPlaylistChatCard({
    required this.identity,
    required this.title,
    required this.onOpen,
    this.cover = '',
    this.note = '',
    this.label = '歌单',
    this.loadPlaylistCover = true,
    this.style,
    super.key,
  });
  final SharedPlaylistIdentity identity;
  final String title, cover, note, label;
  final bool loadPlaylistCover;
  final VoidCallback? onOpen;
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coverRequest = sharedPlaylistCoverProvider(identity);
    final resolved = cover.isEmpty && loadPlaylistCover
        ? ref.watch(coverRequest)
        : null;
    final uri = resolved?.value ?? cover;
    final ink = style?.color ?? DefaultTextStyle.of(context).style.color;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          key: const ValueKey('shared-playlist-card'),
          borderRadius: BorderRadius.circular(10),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: ArtworkImage(
                    key: const ValueKey('shared-playlist-cover'),
                    uri: uri,
                    width: 50,
                    height: 50,
                    awaitingSource: resolved?.isLoading ?? false,
                    retryOnNetworkError:
                        identity.platform == MusicPlatform.kugou,
                    persistentNetworkCacheKey:
                        identity.platform == MusicPlatform.kugou
                        ? 'public-artwork-v1'
                        : null,
                    onRetry: resolved == null
                        ? null
                        : () => ref.invalidate(coverRequest),
                    frameOwner:
                        'chat-playlist:${identity.platform.name}:${identity.id}',
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: style,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(label, style: style?.copyWith(fontSize: 12)),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(CupertinoIcons.chevron_right, size: 16, color: ink),
              ],
            ),
          ),
        ),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: SelectableText(note, style: style),
          ),
      ],
    );
  }
}
