import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/artwork_image.dart';
import '../platform_artist_portrait.dart';

/// Share the same singer ID lookup and image cache between search and details.
class KugouArtistPortrait extends ConsumerWidget {
  const KugouArtistPortrait({
    required this.artistId,
    required this.cover,
    required this.size,
    super.key,
  });

  final String artistId;
  final String cover;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uri = cover.isNotEmpty
        ? cover
        : ref.watch(artistPortraitProvider(artistId)).value ?? '';
    if (uri.isNotEmpty) {
      return ArtworkImage(
        uri: uri,
        width: size,
        height: size,
        frameOwner: 'kugou-artist:$artistId',
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: Semantics(
        image: true,
        label: '歌手头像',
        child: ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: Icon(
            Icons.person_outline,
            color: scheme.onSurfaceVariant,
            size: size * .46,
          ),
        ),
      ),
    );
  }
}
