import '../../../core/platform/windows_desktop.dart';
import '../../themes/theme_pack/bikini_scene.dart';
import 'music_discovery_sections.dart';
import 'discovery_playlist_showcase.dart';
import 'discovery_catalogue.dart';
import '../../music_platform/platform_backend_providers.dart';
import '../../music_platform/guest_platform.dart';
import '../../music_platform/platform_recommendation_providers.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../music_platform/platform_browse_cache.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../music_platform/platform_catalog_providers.dart';
import '../../music_platform/presentation/platform_design.dart';
import 'editorial_widgets.dart';
import '../../music_platform/presentation/platform_recommendations_page.dart';
import '../../music_platform/data/platform_explore.dart';
import '../../music_platform/platform_explore_providers.dart';
import 'music_home_catalogues.dart';
import '../../music_platform/netease/netease_features_page.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/platform_capabilities.dart';
import '../../audiobooks/audiobook_discovery_card.dart';

/// Home and discovery share presentation primitives, never the same content
/// composition. All recommendation data still comes from the concept adapter.
class MusicLandingPage extends ConsumerStatefulWidget {
  const MusicLandingPage({this.discovery = false, super.key});
  final bool discovery;

  @override
  ConsumerState<MusicLandingPage> createState() => _MusicLandingPageState();
}

class _MusicLandingPageState extends ConsumerState<MusicLandingPage> {
  static const _tabs = [
    PlatformExploreKind.rank,
    PlatformExploreKind.playlist,
    PlatformExploreKind.theme,
    PlatformExploreKind.scene,
  ];
  int _selected = 0;
  var _catalogue = GlobalKey<DiscoveryCatalogueState>();
  Object _accountPage = Object();

  void _select(int index) {
    if (index == _selected) return;
    setState(() {
      _selected = index;
      _catalogue = GlobalKey<DiscoveryCatalogueState>();
    });
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(platformAccountProvider).value;
    ref.listen(platformAccountProvider, (old, next) {
      if (old?.value?.ownerId != next.value?.ownerId ||
          old?.value?.token != next.value?.token) {
        setState(() {
          _accountPage = Object();
          _selected = 0;
          _catalogue = GlobalKey<DiscoveryCatalogueState>();
        });
      }
    });
    final guest = ref.watch(activeGuestPlatformProvider);
    if (ref.watch(displaysNeteaseProvider)) {
      return NeteaseDiscoveryPage(key: ObjectKey(_accountPage));
    }
    if (widget.discovery) return const PlatformRecommendationHome();
    final category = _selected == 0 ? null : _tabs[_selected - 1];
    return PlatformStyle(
      child: EditorialScroll(
        scene: isWindowsDesktop ? null : BikiniScene.discover,
        discovery: true,
        footer: const SizedBox.shrink(),
        onRefresh: category != null
            ? () => refreshBrowse(ref, [
                if (_catalogue.currentState case final catalogue?)
                  () {
                    ref.invalidate(platformExploreProvider(category));
                    return catalogue.reload();
                  },
              ])
            : () => refreshBrowse(ref, [
                if (guest == null)
                  () => ref.refresh(platformDailyProvider.future),
                if (ref.exists(platformFmProvider))
                  () => ref.refresh(platformFmProvider.future),
                if (ref.exists(platformDiscoveryProvider))
                  () => ref.refresh(platformDiscoveryProvider.future),
                if (ref.exists(kugouNicheDiscoveryProvider))
                  () => ref.refresh(kugouNicheDiscoveryProvider.future),
                if (ref.exists(platformFeaturedProvider))
                  () => ref.refresh(platformFeaturedProvider.future),
                for (final kind in musicHomeCatalogueOrder)
                  if (ref.exists(platformExploreProvider(kind)))
                    () => ref.refresh(platformExploreProvider(kind).future),
              ]),
        children: [
          if (!isWindowsDesktop) const EditorialHeader('发现'),
          if (!isWindowsDesktop)
            DiscoveryBrowseBar(
              labels: const ['推荐', '排行榜', '精选', '主题', '场景'],
              selected: _selected,
              onSelected: _select,
              fillWidth: owner == null || owner.platform == MusicPlatform.kugou,
            ),
          if (category != null)
            EditorialSliver(
              sliver: DiscoveryCatalogue(
                key: _catalogue,
                textOnly: category == PlatformExploreKind.scene,
                load: (page, _) async {
                  // The same provider supplies the first page and the shelves.
                  final items = page == 1
                      ? await ref.read(platformExploreProvider(category).future)
                      : await ref
                            .read(platformExploreRepositoryProvider)
                            .list(category, page: page);
                  if (!context.mounted) {
                    return const DiscoveryCatalogueBatch([]);
                  }
                  return discoveryExploreBatch(context, category, items);
                },
              ),
            )
          else ...[
            const KugouDiscoveryPlaylists(),
            const MusicDiscoveryHighlights(),
            if (supportsPlatformFeature(
              owner?.platform ?? guest,
              PlatformFeature.audiobooks,
            ))
              AudiobookDiscoveryCard(
                onOpen: () => context.push('/music/audiobooks'),
              ),
            const MusicDiscoverySongGroups(),
            const MusicHomeCatalogueShelf(PlatformExploreKind.rank),
            const MusicHomeCatalogueShelf(PlatformExploreKind.album),
            const MusicHomeCatalogueShelf(PlatformExploreKind.theme),
            const MusicHomeCatalogueShelf(PlatformExploreKind.scene),
          ],
        ],
      ),
    );
  }
}
