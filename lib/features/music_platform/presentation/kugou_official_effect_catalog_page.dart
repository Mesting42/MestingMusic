import '../../../shared/widgets/music_activity_indicator.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/music_glass_segments.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../core/platform/windows_desktop.dart';
import '../data/kugou_official_effect_catalog.dart';
import '../domain/platform_session.dart';
import '../kugou_official_pcm_providers.dart';
import '../music_platform_providers.dart';
import 'kugou_effect_info_page.dart';
import 'platform_design.dart';

class KugouOfficialEffectCatalogPage extends StatelessWidget {
  const KugouOfficialEffectCatalogPage({super.key});

  @override
  Widget build(BuildContext context) => const PlatformPageFrame(
    settingsPage: true,
    title: '官方音效',
    child: KugouOfficialEffectCatalogView(showSearch: true),
  );
}

class KugouOfficialEffectCatalogView extends ConsumerStatefulWidget {
  const KugouOfficialEffectCatalogView({this.showSearch = false, super.key});
  final bool showSearch;

  @override
  ConsumerState<KugouOfficialEffectCatalogView> createState() =>
      _KugouOfficialEffectCatalogPageState();
}

class _KugouOfficialEffectCatalogPageState
    extends ConsumerState<KugouOfficialEffectCatalogView> {
  String _query = '';
  KugouOfficialEffectOrder _order = KugouOfficialEffectOrder.recommended;

  Future<void> _toggle(
    KugouOfficialEffectInfo effect,
    KugouOfficialPcmController controller,
  ) async {
    if (controller.busy) return;
    final owner = ref.read(platformAccountProvider).value;
    if (owner?.platform != MusicPlatform.kugou) {
      _notice('登录酷狗后可使用这款音效。');
      return;
    }
    final next = controller.selectedId == effect.id ? null : effect.id;
    if (next != null &&
        kugouLicensedPcmEffectIds.contains(next) &&
        owner!.kugouStandardToken.isEmpty) {
      _notice('补充酷狗主版授权后可核对这款音效的账号权益。');
      return;
    }
    await controller.select(next);
    if (!mounted || ref.read(platformAccountProvider).value != owner) return;
    if (controller.failure case final message?) {
      _notice(message);
    }
  }

  void _notice(String message) => showMusicNotice(
    context,
    icon: Icons.info_outline_rounded,
    title: message,
    message: '',
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (widget.showSearch)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: CupertinoSearchTextField(
            placeholder: '搜索官方音效',
            onChanged: (value) => setState(() => _query = value.trim()),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (isWindowsDesktop) const Text('播放使用 Windows 独立音效'),
            if (ref.watch(kugouOfficialEffectCatalogProvider).value
                case final items?)
              Text('共 ${items.length} 款'),
            MusicGlassSegments<KugouOfficialEffectOrder>(
              groupValue: _order,
              children: const {
                KugouOfficialEffectOrder.recommended: Text('推荐'),
                KugouOfficialEffectOrder.newest: Text('最新'),
              },
              onValueChanged: (value) {
                if (value != null) setState(() => _order = value);
              },
            ),
          ],
        ),
      ),
      Expanded(
        child: ref
            .watch(kugouOfficialEffectCatalogProvider)
            .when(
              loading: () =>
                  const Center(child: MusicActivityIndicator.windows()),
              error: (_, _) => Center(
                child: TextButton(
                  onPressed: () =>
                      ref.invalidate(kugouOfficialEffectCatalogProvider),
                  child: const Text('重新加载音效目录'),
                ),
              ),
              data: (catalog) {
                final query = _query.toLowerCase();
                final items = orderKugouOfficialEffects(catalog, _order)
                    .where(
                      (item) => '${item.name} ${item.description}'
                          .toLowerCase()
                          .contains(query),
                    )
                    .toList(growable: false);
                if (items.isEmpty) {
                  return const Center(child: Text('没有匹配的音效'));
                }
                final controller = ref.watch(kugouOfficialPcmProvider);
                return ListView.builder(
                  padding: BetaContentInsets.musicPaddingOf(
                    context,
                    const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return ListenableBuilder(
                      listenable: controller,
                      child: KugouEffectArtwork(item.icon, size: 52),
                      builder: (context, artwork) {
                        final selected = controller.selectedId == item.id;
                        return ListTile(
                          key: ValueKey('official-effect-${item.id}'),
                          selected: selected,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 8,
                            horizontal: 4,
                          ),
                          leading: artwork,
                          title: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            selected
                                ? '已启用 · ${item.description}'
                                : item.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            key: ValueKey('official-effect-details-${item.id}'),
                            tooltip: '${item.name}详情',
                            icon: const Icon(
                              CupertinoIcons.chevron_forward,
                              size: 16,
                            ),
                            onPressed: () => Navigator.of(context).push(
                              betaContentRoute<void>(KugouEffectInfoPage(item)),
                            ),
                          ),
                          onTap:
                              controller.busy ||
                                  !kugouSupportedPcmEffectIds.contains(item.id)
                              ? null
                              : () => _toggle(item, controller),
                        );
                      },
                    );
                  },
                );
              },
            ),
      ),
    ],
  );
}
