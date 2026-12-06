import '../../../shared/widgets/music_activity_indicator.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/music_equalizer_providers.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/music_glass_segments.dart';
import '../../../shared/widgets/beta_swipe_pages.dart';
import '../data/kugou_effect_cloud_repository.dart';
import '../data/kugou_official_effect_catalog.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../kugou_official_pcm_providers.dart';
import 'kugou_effect_info_page.dart';
import 'kugou_official_effect_catalog_page.dart';
import 'platform_design.dart';
import '../../settings/presentation/music_equalizer_page.dart';

final _cloudChoicesProvider =
    FutureProvider.autoDispose<List<KugouEffectCloudChoice>>((ref) {
      final owner = ref.watch(platformAccountProvider).value;
      if (owner?.platform != MusicPlatform.kugou ||
          owner!.kugouStandardToken.isEmpty) {
        return const [];
      }
      return ref
          .watch(kugouEffectCloudRepositoryProvider)
          .selectedSettings(owner);
    });

class KugouOfficialEffectsHome extends StatefulWidget {
  const KugouOfficialEffectsHome({required this.communityPage, super.key});

  final Widget communityPage;

  @override
  State<KugouOfficialEffectsHome> createState() =>
      _KugouOfficialEffectsHomeState();
}

class _KugouOfficialEffectsHomeState extends State<KugouOfficialEffectsHome> {
  int _page = 0;

  void _showPage(int page) {
    if (_page == page) return;
    FocusScope.of(context).unfocus();
    setState(() => _page = page);
  }

  void _open(Widget page) =>
      Navigator.of(context).push(betaContentRoute<void>(page));

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    settingsPage: true,
    title: '酷狗音效',
    actions: [
      IconButton(
        tooltip: '个人音效',
        onPressed: () => _open(const _PersonalSoundPage()),
        icon: const Icon(CupertinoIcons.person_crop_circle),
      ),
      if (_page == 0)
        IconButton(
          tooltip: '搜索音效',
          onPressed: () => _open(const KugouOfficialEffectCatalogPage()),
          icon: const Icon(CupertinoIcons.search),
        ),
    ],
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: MusicGlassSegments<int>(
            groupValue: _page,
            expand: true,
            children: const {
              0: Text('官方音效'),
              1: Text('社区与明星'),
              2: Text('本地均衡器'),
            },
            onValueChanged: (page) {
              if (page != null) _showPage(page);
            },
          ),
        ),
        Expanded(
          child: BetaSwipePages(
            index: _page,
            length: 3,
            onChanged: _showPage,
            itemBuilder: (_, index) => switch (index) {
              0 => const KugouOfficialEffectCatalogView(),
              1 => widget.communityPage,
              _ => const MusicEqualizerPage(embedded: true),
            },
          ),
        ),
      ],
    ),
  );
}

class _PersonalSoundPage extends ConsumerWidget {
  const _PersonalSoundPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final equalizer = ref.watch(musicEqualizerProvider);
    final owner = ref.watch(platformAccountProvider).value;
    final catalog =
        ref.watch(kugouOfficialEffectCatalogProvider).value ?? const [];
    final names = {for (final item in catalog) item.id: item};
    final native = owner?.platform == MusicPlatform.kugou
        ? ref.watch(kugouOfficialPcmProvider)
        : null;
    return PlatformPageFrame(
      settingsPage: true,
      title: '个人音效',
      child: ListenableBuilder(
        listenable: equalizer,
        builder: (context, _) {
          final state = equalizer.state;
          return ListView(
            padding: BetaContentInsets.musicPaddingOf(
              context,
              const EdgeInsets.all(16),
            ),
            children: [
              if (native != null)
                ListenableBuilder(
                  listenable: native,
                  builder: (context, _) {
                    final selected = names[native.selectedId];
                    if (selected == null) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: PlatformPanel(
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: KugouEffectArtwork(selected.icon),
                          title: Text(selected.name),
                          subtitle: Text(
                            native.failure ??
                                (native.processing ? '正在处理音乐声音' : '已选择'),
                          ),
                          trailing: IconButton(
                            tooltip: '关闭官方音效',
                            onPressed: native.busy
                                ? null
                                : () => native.select(null),
                            icon: const Icon(CupertinoIcons.xmark_circle),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              PlatformPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '本机音效',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      state.effectName ??
                          (state.enabled ? state.preset : '尚未保存音效'),
                    ),
                    if (state.effectName != null)
                      TextButton(
                        onPressed: equalizer.clearEffect,
                        child: const Text('清除本机音效'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (owner?.platform == MusicPlatform.kugou &&
                  owner!.kugouStandardToken.isNotEmpty)
                ref
                    .watch(_cloudChoicesProvider)
                    .when(
                      loading: () =>
                          const Center(child: MusicActivityIndicator.windows()),
                      error: (_, _) => TextButton(
                        onPressed: () => ref.invalidate(_cloudChoicesProvider),
                        child: const Text('官版音效配置读取失败，重试'),
                      ),
                      data: (items) {
                        final supported = items.where(
                          (item) =>
                              item.effectType == 1 &&
                              names.containsKey(item.effectId),
                        );
                        return PlatformPanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '官版已选音效',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              if (supported.isEmpty)
                                const Text('酷狗暂无已保存的可用音效配置'),
                              for (final item in supported)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: KugouEffectArtwork(
                                    names[item.effectId]!.icon,
                                  ),
                                  title: Text(names[item.effectId]!.name),
                                  subtitle: Text(
                                    item.enabled ? '官版已开启' : '官版已关闭',
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    )
              else
                const Text('补充酷狗主版授权后可查看官版已选音效。'),
            ],
          );
        },
      ),
    );
  }
}
