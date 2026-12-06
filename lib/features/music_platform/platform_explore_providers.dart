import 'platform_backend_providers.dart';
import 'domain/platform_session.dart';
import 'guest_platform.dart';
import 'guest_catalogue.dart';
import '../../core/cache/cached_browse_provider.dart';
import 'netease/netease_catalog_adapters.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/platform_explore.dart';
import 'music_platform_providers.dart';

/// Shared catalogues for Home and Search. Providers belong to the data boundary,
/// so a presentation route never has to import another page to fetch its data.
final platformExploreRepositoryProvider = Provider<PlatformExploreRepository>((
  ref,
) {
  // The transport object survives login changes. Its repository's fixed-feed
  // snapshots must instead belong to the exact owner/credential generation.
  ref.watch(
    platformAccountProvider.select(
      (value) => (value.value?.ownerId, value.value?.token),
    ),
  );
  final guest = ref.watch(activeGuestPlatformProvider);
  if (guest == MusicPlatform.kugou || guest == MusicPlatform.netease) {
    final api = ref.watch(guestKugouSourceProvider).api;
    // The NetEase adapter only uses its own anonymous repository for reads.
    return guest == MusicPlatform.netease
        ? NeteaseExploreAdapter(api, ref.watch(guestNeteaseRepositoryProvider))
        : PlatformExploreRepository(api);
  }
  final api = ref.watch(musicPlatformApiProvider);
  return ref.watch(usesNeteaseProvider)
      ? NeteaseExploreAdapter(api, ref.watch(neteaseMusicRepositoryProvider))
      : PlatformExploreRepository(api);
});

final platformExploreProvider =
    FutureProvider.family<List<PlatformExploreItem>, PlatformExploreKind>((
      ref,
      kind,
    ) async {
      await ref.watch(platformAccountProvider.future);
      return cachedBrowse(
        ref,
        () => ref.watch(platformExploreRepositoryProvider).list(kind),
      );
    });
