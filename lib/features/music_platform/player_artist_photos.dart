import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/platform_artwork.dart';
import 'music_platform_providers.dart';

/// The embedded provider resolves an image gallery for this recording hash.
final playerArtistPhotosProvider = FutureProvider.autoDispose
    .family<List<String>, String>((ref, hash) async {
      final abort = Completer<void>();
      ref.onDispose(abort.complete);
      try {
        final result = await ref
            .watch(musicPlatformApiProvider)
            .get(
              '/images/audio',
              query: {'hash': hash, 'count': '12'},
              abortTrigger: abort.future,
            );
        return playerArtistPhotoUrls(result['data']);
      } on Exception {
        // A missing gallery must leave the current song cover available.
        return const [];
      }
    });

/// The response groups photos first by artist and then by image size.
List<String> playerArtistPhotoUrls(Object? data) {
  if (data is! List) return const [];
  final photos = <String>{};
  for (final group in data) {
    for (final entry in group is List ? group : [group]) {
      final sizes = entry is Map ? entry['imgs'] : null;
      if (sizes is! Map) continue;
      for (final images in sizes.values.whereType<List>()) {
        for (final image in images.whereType<Map>()) {
          final url = PlatformArtwork.normalize(image['sizable_portrait']);
          if (url.isNotEmpty) photos.add(url);
          if (photos.length == 12) return photos.toList(growable: false);
        }
      }
    }
  }
  return photos.toList(growable: false);
}
