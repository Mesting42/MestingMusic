import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../core/cache/browse_response_cache.dart';
import '../../core/performance/background_json.dart';
import '../../shared/media/artwork_refresh_coordinator.dart';
import '../../shared/models/track.dart';
import '../history/listening_history_providers.dart';
import '../library/library_providers.dart';
import 'data/platform_explore.dart';
import 'music_platform_providers.dart';
import 'netease/netease_features_page.dart';
import 'netease/netease_features_repository.dart';
import 'platform_backend_providers.dart';
import 'platform_catalog_providers.dart';
import 'platform_explore_providers.dart';
import 'qishui/qishui_browse_providers.dart';
import 'qishui/qishui_models.dart';
import 'qishui/qishui_providers.dart';

/// Keeps the very same provider elements alive from disk hydration to the
/// routed app. A second ProviderScope would discard their AsyncData and expose
/// the loading frames again. No authentication or playback write lives here.
class DiscoveryStartupCache {
  final _subscriptions = <ProviderSubscription<Object?>>[];
  final _refresh = <void Function()>[];
  final _pendingReads = <void Function()>{};
  bool _resumed = false;
  bool _disposed = false;

  Future<T?> _prime<T>(
    ProviderContainer container,
    ProviderListenable<AsyncValue<T>> provider,
    void Function()? refresh, {
    bool waitForRefresh = false,
  }) async {
    if (_disposed) return null;
    final restored = Completer<T?>();
    void cancel() {
      if (!restored.isCompleted) restored.complete(null);
    }

    _pendingReads.add(cancel);
    _subscriptions.add(
      container.listen<AsyncValue<T>>(provider, (_, next) {
        if (restored.isCompleted) return;
        if (next.hasValue) {
          restored.complete(next.value);
        } else if (next.hasError && (!waitForRefresh || !next.isLoading)) {
          // A scheduled Riverpod retry retains both hasError and isLoading.
          // A missing disk snapshot has already answered this hydration read.
          // Revalidation resumes outside restoreOnly after the app is visible.
          restored.complete(null);
        }
      }, fireImmediately: true),
    );
    if (refresh != null) _refresh.add(refresh);
    try {
      return await restored.future;
    } on Object {
      // Missing/corrupt snapshots are first visits, not a reason to hold the
      // startup screen for a live request or turn a storage failure into logout.
      return null;
    } finally {
      _pendingReads.remove(cancel);
    }
  }

  /// Called after the restored app's first painted frame, outside restoreOnly.
  /// FutureProvider refresh preserves AsyncData; cover preparation already
  /// guards each replacement before the browse cache notifies its subscribers.
  void resume({void Function(void Function())? schedule}) {
    if (_resumed || _disposed) return;
    _resumed = true;
    for (final refresh in _refresh) {
      if (schedule == null) {
        refresh();
      } else {
        schedule(() {
          if (!_disposed) refresh();
        });
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final cancel in _pendingReads) {
      cancel();
    }
    _pendingReads.clear();
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    _subscriptions.clear();
  }

  static Future<DiscoveryStartupCache> prepare(
    ProviderContainer container, {
    ArtworkRefreshCoordinator? artwork,
    bool includePlayback = true,
    bool prepareLive = false,
    bool prepareArtwork = true,
    Duration firstContentBudget = const Duration(milliseconds: 1200),
  }) async {
    final lease = DiscoveryStartupCache();
    await lease._prepare(
      container,
      artwork,
      includePlayback,
      prepareLive,
      firstContentBudget,
      prepareArtwork: prepareArtwork,
    );
    return lease;
  }

  /// The same deadline covers disk indices, account restoration and artwork.
  /// On a slow launch the routed app owns loading and error presentation.
  static Future<DiscoveryStartupCache?> prepareForLaunch(
    ProviderContainer container, {
    required Future<void> storageReady,
    Duration budget = const Duration(milliseconds: 650),
  }) async {
    final lease = DiscoveryStartupCache();
    try {
      await (() async {
        await storageReady;
        if (lease._disposed) return;
        await lease._prepare(container, null, false, false, Duration.zero);
      })().timeout(budget);
      return lease;
    } on Object {
      // Re-enable live reads for providers started in the restore-only zone.
      // The abandoned operation will not subscribe to any further providers.
      try {
        lease.resume();
      } finally {
        lease.dispose();
      }
      return null;
    }
  }

  Future<void> _prepare(
    ProviderContainer container,
    ArtworkRefreshCoordinator? artwork,
    bool includePlayback,
    bool prepareLive,
    Duration firstContentBudget, {
    bool prepareArtwork = true,
  }) async {
    final lease = this;
    final covers = <String>[];
    final localCovers = <String>[];
    try {
      await container.read(platformAccountProvider.future);
      if (_disposed) return;
      lease._subscriptions.add(
        container.listen(
          platformAccountProvider.select(
            (v) => (v.value?.ownerId, v.value?.token),
          ),
          (before, after) {
            if (before != after) lease.dispose();
          },
        ),
      );
      final netease = container.read(usesNeteaseProvider);
      await BrowseResponseCache.restoreOnly(() async {
        if (container.read(usesQishuiProvider)) {
          // Soda is a third protocol, not the former Kugou fallback. Restore
          // only its default entry's disk snapshot; no feed/media resolution
          // or invisible platform providers are started by cold hydration.
          final provider = qishuiBrowseProvider('discover');
          final value = await lease._prime(
            container,
            provider,
            () => container.invalidate(provider),
          );
          if (value is List<QishuiPlaylist>) {
            covers.addAll(value.take(6).map((list) => list.cover));
          }
          return;
        }
        Future<void> tracks(
          ProviderListenable<AsyncValue<List<Track>>> provider,
          void Function() refresh,
        ) async {
          final value = await lease._prime(container, provider, refresh);
          covers.addAll(
            (value ?? const <Track>[]).take(4).map((t) => t.coverAsset),
          );
        }

        // Only first-screen/nearby modules hold startup leases. Lower shelves
        // restore their own snapshots when the lazy viewport mounts them;
        // pinning all providers here would immediately start their network
        // refreshes after launch, defeating the viewport's deferred loading.
        final rank = platformExploreProvider(PlatformExploreKind.rank);
        final nearby = <Future<Object?>>[
          _prime(container, rank, () => container.invalidate(rank)),
        ];
        if (netease) {
          // Restore first-paint rows concurrently. A slow rank disk read must
          // not consume the launch budget before today's recommendations.
          for (final feed in [
            NeteaseFeed.recommended,
            NeteaseFeed.podcastTop,
          ]) {
            final provider = neteaseFeedPreviewProvider(feed);
            nearby.add(
              _prime(container, provider, () => container.invalidate(provider)),
            );
          }
          await Future.wait([
            ...nearby,
            tracks(
              platformDailyProvider,
              () => container.invalidate(platformDailyProvider),
            ),
          ]);
        } else {
          await Future.wait(nearby);
          await lease._prime(
            container,
            platformFeaturedProvider,
            () => container.invalidate(platformFeaturedProvider),
          );
          // Local history is also on the discovery screen. Its first SQLite
          // emission must arrive before the screen becomes visible.
          final recent = await lease._prime(
            container,
            recentPlaybackProvider,
            () {},
          );
          covers.addAll((recent ?? []).take(2).map((v) => v.track.coverAsset));
          localCovers.addAll(
            (recent ?? []).take(2).map((v) => v.track.coverAsset),
          );
          if (!prepareLive && prepareArtwork) {
            final favorites = await lease._prime(
              container,
              favoriteTracksProvider,
              () => container.invalidate(favoriteTracksProvider),
            );
            if (favorites?.isNotEmpty == true) {
              localCovers.add(favorites!.first.coverAsset);
            }
          }
        }
        // Top modules go last, so their decoded pixels are available when the
        // native startup surface yields to the routed discovery screen.
        if (!netease) {
          covers.clear();
          await tracks(
            platformDailyProvider,
            () => container.invalidate(platformDailyProvider),
          );
          covers.addAll(localCovers);
          if (!prepareLive && !prepareArtwork && !_disposed) {
            // Platform handoff skips cover prewarming. The library snapshot
            // can start after the home settles, using the same account lease.
            _refresh.add(() {
              unawaited(_prime(container, favoriteTracksProvider, null));
            });
          }
        }
      });
      if (_disposed) return;
      // Restored playback mounts its capsule after the first app frame. Warm
      // that one saved cover locally too; do not predecode the whole queue or
      // start any audio/network work to obtain it.
      final owner = container.read(activeLibraryOwnerProvider);
      final playback = !includePlayback
          ? null
          : await container
                .read(appDatabaseProvider)
                .loadPlaybackSession(owner);
      if (_disposed) return;
      if (playback != null) {
        try {
          final snapshot = await decodeJsonText(playback.queueSnapshot);
          final queue =
              (snapshot is Map ? snapshot['queue'] : snapshot) as List;
          if (queue.isNotEmpty) {
            final track = Track.fromJson(
              Map<String, Object?>.from(
                queue[playback.currentIndex.clamp(0, queue.length - 1)] as Map,
              ),
            );
            covers.insert(0, track.coverAsset);
          }
        } on Object {
          /* Invalid playback bytes cannot hide a valid feed. */
        }
      }
      if (_disposed) return;
      if (prepareArtwork) {
        await (artwork ?? artworkRefreshCoordinator).prepareCached({
          'covers': [
            for (final uri in covers.take(12)) {'picUrl': uri},
          ],
        });
      }
      if (prepareLive &&
          !lease._disposed &&
          container.read(platformAccountProvider).value != null) {
        // Start cache misses while the startup surface is still visible. The
        // shared budget limits waiting, not request lifetime: the exact same
        // provider elements continue into the app if the network is slow.
        lease.resume();
        final tasks = <Future<Object?>>[];
        if (container.read(usesQishuiProvider)) {
          final provider = qishuiBrowseProvider('discover');
          tasks.add(
            lease._prime(container, provider, () {}, waitForRefresh: true),
          );
        } else {
          tasks.add(
            lease._prime(
              container,
              platformDailyProvider,
              () {},
              waitForRefresh: true,
            ),
          );
        }
        try {
          await Future.wait(tasks).timeout(firstContentBudget);
        } on TimeoutException {
          // A first visit with poor connectivity must still reach usable UI.
        }
        if (!lease._disposed) {
          // Library preparation is independent of scrolling and common to all
          // platforms. Retaining this subscription also retains its controller
          // while the user browses other root pages.
          unawaited(lease._prime(container, favoriteTracksProvider, () {}));
        }
      }
    } on Object {
      // Existing account-restoration UI remains authoritative on storage error.
      // An unreadable account is never hydrated using another account's cache.
    }
  }
}
