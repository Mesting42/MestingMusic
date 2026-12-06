import '../../../shared/models/playlist_play_count.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/music_platform_providers.dart';
import 'package:flutter/material.dart';
import '../../../core/platform/windows_desktop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../../music_platform/data/platform_explore.dart';
import '../../music_platform/data/platform_recommendations.dart';
import '../../music_platform/platform_backend_providers.dart';
import '../../music_platform/guest_platform.dart';
import '../../music_platform/platform_catalog_providers.dart';
import '../../music_platform/platform_recommendation_providers.dart';
import '../../music_platform/presentation/platform_collection_play.dart';
import '../../music_platform/presentation/platform_recommendations_page.dart';
import '../../music_platform/presentation/platform_search_landing.dart'
    show PlatformExploreSongsPage;
import '../../music_platform/presentation/retained_platform_snapshot.dart';
import 'editorial_widgets.dart';
import 'discovery_playlist_showcase.dart';
import 'music_home_catalogues.dart';

/// Keep a full set of real entries for the owning account. An incomplete
/// replacement cannot remove an already visible row from the section.
class DiscoveryHighlightBatch<T> {
  List<T> _visible = const [];

  List<T> accept(Iterable<T> values, String Function(T) identity, int limit) {
    final seen = <String>{};
    final unique = values
        .where((item) => identity(item).isNotEmpty && seen.add(identity(item)))
        .take(limit)
        .toList(growable: false);
    if (unique.length >= _visible.length) _visible = unique;
    return _visible;
  }
}

class DiscoveryHighlightTransition extends StatelessWidget {
  const DiscoveryHighlightTransition({
    required this.batch,
    required this.child,
    super.key,
  });
  final Object batch;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.topCenter,
      children: [
        for (final item in previous)
          IgnorePointer(child: ExcludeSemantics(child: item)),
        ?current,
      ],
    ),
    child: KeyedSubtree(key: ObjectKey(batch), child: child),
  );
}

final _kugouHighlightBatch = Provider<DiscoveryHighlightBatch<Track>>((ref) {
  ref.watch(
    platformAccountProvider.select(
      (account) => (account.value?.ownerId, account.value?.token),
    ),
  );
  return DiscoveryHighlightBatch<Track>();
});

/// Retained across lazy scroll and tab changes. Refresh only from the discover
/// pull gesture, independently of the general recommendations' identities.
final kugouNicheDiscoveryProvider = FutureProvider<List<Track>>((ref) async {
  final batch = ref.watch(_kugouHighlightBatch);
  final owner = await ref.read(platformAccountProvider.future);
  if (!ref.mounted || owner?.platform != MusicPlatform.kugou) return const [];
  final recommendations = ref.read(platformRecommendationsProvider);
  final tracks = await recommendations.personalFm(PlatformFmStation.niche);
  if (!ref.mounted) return const [];
  return batch.accept(tracks, (track) => track.id, 3);
}, retry: (_, _) => null);

class MusicDiscoveryHighlights extends ConsumerWidget {
  const MusicDiscoveryHighlights({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(activeGuestPlatformProvider) != null) {
      return const _GuestDiscoverySection('为你精选 · 小众探索');
    }
    return RetainedPlatformSnapshot(
      cacheKey: 'home-kugou-niche',
      value: ref.watch(kugouNicheDiscoveryProvider),
      artwork: (tracks) => tracks.map((track) => track.coverAsset),
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (entries) => entries.isEmpty
          ? const SizedBox.shrink()
          : DiscoveryHighlightTransition(
              batch: entries,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const EditorialSection('为你精选 · 小众探索'),
                  for (final track in entries)
                    EditorialTrackRow(track: track, contextTracks: entries),
                ],
              ),
            ),
    );
  }
}

class _GuestDiscoverySection extends StatelessWidget {
  const _GuestDiscoverySection(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [EditorialSection(title), const EditorialEmpty('请先登录')],
  );
}

/// Build the preview once per provider update so retained artwork does not
/// prepare the same replacement again on unrelated page rebuilds.
final _desktopSongPreviewProvider = Provider.autoDispose
    .family<AsyncValue<List<Track>>, bool>((ref, netease) {
      final provider = netease ? platformFmProvider : platformDiscoveryProvider;
      return ref.watch(provider).whenData((tracks) {
        final byId = <String, Track>{};
        void add(Iterable<Track> items) {
          for (final track in items) {
            byId.putIfAbsent(track.id, () => track);
            if (byId.length == 6) break;
          }
        }

        add(tracks);
        // Some stations return two or three songs per response. Fill the
        // preview with distinct recommendations from the same platform.
        if (byId.length < 6) {
          add(ref.watch(platformDailyProvider).value ?? const []);
        }
        if (byId.length < 6) {
          add(ref.watch(platformNewSongsProvider).value ?? const []);
        }
        return byId.values.toList(growable: false);
      });
    });

/// Three-song columns provide the official feed's compact horizontal browsing
/// rhythm. This consumes existing platform recommendations and keeps their order.
class MusicDiscoverySongGroups extends ConsumerWidget {
  const MusicDiscoverySongGroups({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final netease = ref.watch(displaysNeteaseProvider);
    final title = netease ? '为你推荐的歌曲' : '猜你喜欢的歌';
    if (ref.watch(activeGuestPlatformProvider) != null) {
      return _GuestDiscoverySection(title);
    }
    final provider = netease ? platformFmProvider : platformDiscoveryProvider;
    final displayed = isWindowsDesktop
        ? ref.watch(_desktopSongPreviewProvider(netease))
        : ref.watch(provider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EditorialSection(
          title,
          onTap: () => Navigator.of(context).push(
            MestingPageRoute<void>(
              builder: (_) => PlatformRecommendationDetail(
                title: title,
                kind: netease
                    ? PlatformRecommendationKind.fm
                    : PlatformRecommendationKind.discover,
              ),
            ),
          ),
        ),
        RetainedPlatformSnapshot(
          cacheKey: 'home-song-groups',
          sweepOnLoad: true,
          value: displayed,
          artwork: (tracks) => tracks.map((t) => t.coverAsset),
          loading: () => MusicSkeletonLoading(
            label: title,
            child: const MusicSkeletonRows(count: 3, rowHeight: 78),
            onRetry: () => ref.invalidate(provider),
          ),
          error: (_, _) => EditorialEmpty(
            '推荐暂时无法加载',
            onRetry: () => ref.invalidate(provider),
          ),
          data: (tracks) => tracks.isEmpty
              ? const EditorialEmpty('平台暂未返回推荐')
              : LayoutBuilder(
                  builder: (context, constraints) {
                    if (isWindowsDesktop) {
                      return Row(
                        key: const ValueKey('windows-recommended-song-groups'),
                        spacing: 12,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final column in [tracks.take(3), tracks.skip(3)])
                            Expanded(
                              child: Column(
                                children: [
                                  for (final track in column)
                                    EditorialTrackRow(
                                      track: track,
                                      contextTracks: tracks,
                                      compactDesktop: true,
                                    ),
                                ],
                              ),
                            ),
                        ],
                      );
                    }
                    final width = constraints.maxWidth.clamp(280.0, 440.0);
                    final extra =
                        (MediaQuery.textScalerOf(context).scale(34) - 34).clamp(
                          0.0,
                          80.0,
                        );
                    return EditorialShelf(
                      padding: EdgeInsets.zero,
                      height: 234 + extra * 3,
                      children: [
                        for (
                          var index = 0;
                          index < tracks.length.clamp(0, 12);
                          index += 3
                        )
                          SizedBox(
                            width: width,
                            child: Column(
                              children: [
                                for (final track in tracks.skip(index).take(3))
                                  EditorialTrackRow(
                                    track: track,
                                    contextTracks: tracks,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class KugouDiscoveryPlaylists extends ConsumerWidget {
  const KugouDiscoveryPlaylists({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => RetainedPlatformSnapshot(
    cacheKey: 'home-featured-playlists',
    sweepOnLoad: true,
    value: ref.watch(platformFeaturedProvider),
    artwork: (rows) => rows.map(_cover),
    loading: () => MusicSkeletonLoading(
      label: '推荐歌单',
      child: const MusicSkeletonCovers(width: 174, height: 250),
      onRetry: () => ref.invalidate(platformFeaturedProvider),
    ),
    error: (_, _) => Column(
      children: [
        EditorialEmpty(
          '歌单暂时无法加载',
          onRetry: () => ref.invalidate(platformFeaturedProvider),
        ),
        const DiscoveryQuickLinks(),
      ],
    ),
    data: (rows) {
      final playlists = <DiscoveryPlaylistCard>[];
      final ids = <String>{};
      for (final row in rows) {
        final id = '${row['global_collection_id'] ?? row['gid'] ?? ''}'.trim();
        if (id.isEmpty || !ids.add(id)) continue;
        final item = PlatformExploreItem(
          id: id,
          title: '${row['name'] ?? row['specialname'] ?? '精选歌单'}',
          cover: _cover(row),
          kind: PlatformExploreKind.playlist,
        );
        playlists.add(
          DiscoveryPlaylistCard(
            title: item.title,
            cover: item.cover,
            playAction: PlatformCollectionPlayButton(item: item),
            playCount: playlistPlayCount(row),
            open: () => Navigator.of(context).push(
              MestingPageRoute<void>(
                builder: (_) => PlatformExploreSongsPage(item: item),
              ),
            ),
          ),
        );
      }
      return DiscoveryPlaylistShowcase(
        playlists: playlists,
        openPlaylists: () =>
            openMusicHomeCatalogue(context, PlatformExploreKind.playlist),
      );
    },
  );

  static String _cover(Map<String, dynamic> row) =>
      '${row['sizable_cover'] ?? row['imgurl'] ?? row['pic'] ?? ''}'.replaceAll(
        '{size}',
        '400',
      );
}
