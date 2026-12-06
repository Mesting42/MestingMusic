import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/experience/presentation/editorial_widgets.dart';
import '../../features/experience/presentation/music_home_catalogues.dart';
import '../../features/music_platform/data/platform_explore.dart';
import '../../features/music_platform/data/platform_recommendations.dart';
import '../../features/music_platform/domain/platform_session.dart';
import '../../features/music_platform/music_platform_providers.dart';
import '../../features/music_platform/netease/netease_features_page.dart';
import '../../features/music_platform/netease/netease_features_repository.dart';
import '../../features/music_platform/presentation/platform_design.dart';
import '../../features/music_platform/presentation/platform_recommendations_page.dart';
import '../../shared/widgets/beta_content_insets.dart';
import 'windows_sidebar_preferences.dart';

/// Reuses the same destination widgets as Discover and Functions. A stored or
/// deep-linked entry is checked again when the active platform changes.
class WindowsSidebarShortcutPage extends ConsumerWidget {
  const WindowsSidebarShortcutPage({required this.name, super.key});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(windowsSidebarPlatformProvider);
    final account = ref.watch(platformAccountProvider).value;
    final item = WindowsSidebarItem.values
        .where((item) => item.name == name)
        .firstOrNull;
    if (item == null ||
        !item.supportedBy(platform) ||
        (item.needsAccount && account?.platform != platform)) {
      return PlatformPageFrame(
        title: item?.title ?? '侧边栏快捷入口',
        child: const EditorialEmpty('当前音乐平台或登录状态下无法使用此入口'),
      );
    }
    return KeyedSubtree(
      key: ValueKey((platform, item, account?.ownerId)),
      child: switch (item) {
        WindowsSidebarItem.fm => const PlatformRecommendationDetail(
          title: '私人 FM',
          kind: PlatformRecommendationKind.fm,
        ),
        WindowsSidebarItem.daily => const PlatformRecommendationDetail(
          title: '每日推荐',
        ),
        WindowsSidebarItem.cloud => const NeteaseFeaturesPage(
          feed: NeteaseFeed.cloud,
        ),
        WindowsSidebarItem.charts => const MusicHomeCataloguePage(
          kind: PlatformExploreKind.rank,
        ),
        WindowsSidebarItem.premium =>
          platform == MusicPlatform.netease
              ? const NeteaseFeaturesPage(feed: NeteaseFeed.premium)
              : const MusicHomeCataloguePage(
                  kind: PlatformExploreKind.playlist,
                ),
        WindowsSidebarItem.newReleases =>
          platform == MusicPlatform.netease
              ? const NeteaseFeaturesPage(feed: NeteaseFeed.albums)
              : const MusicHomeCataloguePage(kind: PlatformExploreKind.album),
        WindowsSidebarItem.podcasts => const NeteaseFeaturesPage(
          feed: NeteaseFeed.podcastTop,
        ),
        _ => const EditorialEmpty('此入口已在主导航中'),
      },
    );
  }
}

class WindowsSidebarEditor extends ConsumerWidget {
  const WindowsSidebarEditor({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(windowsSidebarPlatformProvider);
    final provider = windowsSidebarProvider(platform);
    final shown = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    final available = WindowsSidebarItem.values.where(
      (item) => item.supportedBy(platform) && !shown.contains(item),
    );
    return PlatformPageFrame(
      title: '自定义侧边栏',
      actions: [
        TextButton(onPressed: controller.reset, child: const Text('恢复默认')),
      ],
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          20,
          14,
          20,
          BetaContentInsets.bottomOf(context, 22),
        ),
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final visibleGroup = _SidebarItemsCard(
                title: '侧边栏中',
                description: '拖动握柄调整顺序，点击眼睛隐藏项目。',
                child: shown.isEmpty
                    ? const ListTile(title: Text('从可添加的项目中选择入口'))
                    : ReorderableListView.builder(
                        shrinkWrap: true,
                        primary: false,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        itemCount: shown.length,
                        onReorder: (oldIndex, newIndex) => controller.move(
                          oldIndex,
                          newIndex > oldIndex ? newIndex - 1 : newIndex,
                        ),
                        itemBuilder: (context, index) {
                          final item = shown[index];
                          final label = item.label(platform);
                          return ListTile(
                            key: ValueKey(item),
                            dense: true,
                            leading: Icon(item.iconFor(platform)),
                            title: Text(label),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ReorderableDragStartListener(
                                  index: index,
                                  child: MouseRegion(
                                    cursor: SystemMouseCursors.grab,
                                    child: Tooltip(
                                      message: '拖动调整$label顺序',
                                      child: const Padding(
                                        padding: EdgeInsets.all(8),
                                        child: Icon(
                                          Icons.drag_indicator_rounded,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '隐藏$label',
                                  onPressed: () =>
                                      controller.setVisible(item, false),
                                  icon: const Icon(
                                    CupertinoIcons.eye,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              );
              final availableGroup = _SidebarItemsCard(
                title: '可添加的项目',
                description: '点击加号将项目添加到侧边栏。',
                child: Column(
                  children: [
                    if (available.isEmpty)
                      const ListTile(title: Text('已添加所有项目')),
                    for (final item in available)
                      ListTile(
                        dense: true,
                        leading: Icon(item.iconFor(platform)),
                        title: Text(item.label(platform)),
                        trailing: IconButton(
                          tooltip: '添加${item.label(platform)}',
                          onPressed: () => controller.setVisible(item, true),
                          icon: const Icon(Icons.add_rounded),
                        ),
                      ),
                  ],
                ),
              );
              // Narrow and large-text windows keep every action reachable.
              if (constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(650)) {
                return Column(
                  children: [
                    visibleGroup,
                    const SizedBox(height: 18),
                    availableGroup,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: visibleGroup),
                  const SizedBox(width: 18),
                  Expanded(child: availableGroup),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SidebarItemsCard extends StatelessWidget {
  const _SidebarItemsCard({
    required this.title,
    required this.description,
    required this.child,
  });

  final String title, description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 3, 8, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(description, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const Divider(height: 1),
            child,
          ],
        ),
      ),
    );
  }
}
