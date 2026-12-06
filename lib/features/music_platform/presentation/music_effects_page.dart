import '../../../shared/widgets/music_notice.dart';
import 'kugou_official_effects_home.dart';
import 'kugou_effect_info_page.dart';
import '../data/kugou_official_effect_catalog.dart';
import '../kugou_official_pcm_providers.dart';
import '../../../shared/widgets/music_glass_segments.dart';
import '../netease/netease_official_effects.dart';
import '../qishui/qishui_providers.dart';
import '../qishui/qishui_effects_page.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../../core/cache/cached_browse_loader.dart';
import '../platform_browse_cache.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/audio/music_equalizer.dart';
import '../../../core/audio/music_equalizer_providers.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_bottom_search.dart';
import '../../../shared/widgets/beta_page_search_layout.dart';
import '../../../shared/widgets/beta_glass_scroll_body.dart';
import '../../../shared/widgets/beta_swipe_pages.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../../shared/widgets/music_feature_page.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../data/platform_effects_repository.dart';
import '../platform_effects_providers.dart';
import '../platform_backend_providers.dart';
import '../data/music_platform_api.dart';
import '../../settings/presentation/music_equalizer_page.dart';
import 'platform_design.dart';
import 'platform_feedback.dart';
import '../../themes/music_typography.dart';

class MusicEffectsPage extends ConsumerStatefulWidget {
  const MusicEffectsPage({this.localCatalogOnly = false, super.key});
  final bool localCatalogOnly;
  @override
  ConsumerState<MusicEffectsPage> createState() => _MusicEffectsPageState();
}

class _MusicEffectsPageState extends ConsumerState<MusicEffectsPage> {
  int _index = 0;
  late final _search = BetaPageSearchController(
    hintText: '筛选已加载的音效',
    onSubmitted: (_) => setState(() {}),
    onChanged: (_) => setState(() {}),
    onCleared: () => setState(() {}),
  );
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(usesQishuiProvider)) return const QishuiEffectsPage();
    if (ref.watch(usesNeteaseProvider) && !widget.localCatalogOnly) {
      return const NeteaseEffectsPage();
    }
    if (!ref.watch(usesNeteaseProvider)) {
      return const KugouOfficialEffectsHome(
        communityPage: _KugouCommunityEffects(),
      );
    }
    return BetaPageSearchLayout(
      controller: _search,
      child: MusicFeaturePage(
        settingsPage: true,
        title: ref.watch(usesNeteaseProvider) ? '酷狗音效 · 网易云副本' : '音效',
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
              child: SizedBox(
                width: double.infinity,
                child: MusicGlassSegments<int>(
                  groupValue: _index,
                  children: const {
                    0: Padding(padding: EdgeInsets.all(10), child: Text('社区')),
                    1: Text('耳机'),
                    2: Text('明星'),
                    3: Text('本地均衡器'),
                  },
                  onValueChanged: (index) {
                    if (index != null) setState(() => _index = index);
                  },
                ),
              ),
            ),
            Expanded(
              child: BetaSwipePages(
                index: _index,
                length: 4,
                onChanged: (index) {
                  if (index != _index) setState(() => _index = index);
                },
                itemBuilder: (context, index) => index == 3
                    ? const MusicEqualizerPage(embedded: true)
                    : _EffectsCatalogView(
                        key: ValueKey(MusicEffectsCatalog.values[index]),
                        catalog: MusicEffectsCatalog.values[index],
                        query: _search.text.text,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KugouCommunityEffects extends StatefulWidget {
  const _KugouCommunityEffects({this.includeHeadphones = false});
  final bool includeHeadphones;

  @override
  State<_KugouCommunityEffects> createState() => _KugouCommunityEffectsState();
}

class _KugouCommunityEffectsState extends State<_KugouCommunityEffects> {
  MusicEffectsCatalog _catalog = MusicEffectsCatalog.community;
  String _query = '';

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: CupertinoSearchTextField(
          placeholder: '筛选已加载的音效',
          onChanged: (value) => setState(() => _query = value),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: MusicGlassSegments<MusicEffectsCatalog>(
          expand: true,
          groupValue: _catalog,
          children: {
            MusicEffectsCatalog.community: const Text('社区'),
            if (widget.includeHeadphones)
              MusicEffectsCatalog.earphone: const Text('耳机'),
            MusicEffectsCatalog.artist: const Text('明星'),
          },
          onValueChanged: (catalog) {
            if (catalog != null && catalog != _catalog) {
              setState(() => _catalog = catalog);
            }
          },
        ),
      ),
      const SizedBox(height: 8),
      Expanded(
        child: _EffectsCatalogView(
          key: ValueKey(_catalog),
          catalog: _catalog,
          query: _query,
        ),
      ),
    ],
  );
}

/// The two pages share the same local NetEase audio session and keep the
/// nine native presets alongside the user's existing equalizer controls.
class NeteaseEffectsPage extends ConsumerStatefulWidget {
  const NeteaseEffectsPage({super.key});
  @override
  ConsumerState<NeteaseEffectsPage> createState() => _NeteaseEffectsPageState();
}

class _NeteaseEffectsPageState extends ConsumerState<NeteaseEffectsPage> {
  bool _busy = false;
  int _page = 0;

  void _showPage(int page) {
    if (page == _page) return;
    FocusScope.of(context).unfocus();
    setState(() => _page = page);
  }

  Future<void> _select(NeteaseOfficialEqPreset preset) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final equalizer = ref.read(musicEqualizerProvider);
      await equalizer.selectCurve(
        frequencies: NeteaseOfficialEqPreset.frequencies,
        levels: preset.levels,
        effectId: 'netease-eq:${preset.id}',
        effectName: '本地均衡 · ${preset.name}',
      );
      if (mounted) {
        if (!equalizer.state.enabled ||
            equalizer.state.effectId != 'netease-eq:${preset.id}') {
          showPlatformFailure(
            context,
            MusicPlatformException(equalizer.state.message ?? '音效未能应用，请重试'),
          );
        } else {
          showMusicNotice(
            context,
            icon: Icons.check_rounded,
            title: equalizer.state.bound
                ? '已应用${preset.name}音效'
                : '已保存，播放音乐时生效',
            message: '',
          );
        }
      }
    } on Object catch (error) {
      if (mounted) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final equalizer = ref.watch(musicEqualizerProvider);
    return PlatformPageFrame(
      settingsPage: true,
      title: '网易云音效',
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: MusicGlassSegments<int>(
              groupValue: _page,
              expand: true,
              children: const {
                0: Text('音效预设'),
                1: Text('社区与明星'),
                2: Text('本地均衡器'),
              },
              onValueChanged: (value) {
                if (value != null) _showPage(value);
              },
            ),
          ),
          Expanded(
            child: BetaSwipePages(
              index: _page,
              length: 3,
              onChanged: _showPage,
              itemBuilder: (_, page) => switch (page) {
                0 => _presets(context, equalizer),
                1 => const _KugouCommunityEffects(includeHeadphones: true),
                _ => const MusicEqualizerPage(embedded: true),
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _presets(BuildContext context, MusicEqualizerController equalizer) =>
      ListenableBuilder(
        listenable: equalizer,
        builder: (context, _) => ListView(
          key: const PageStorageKey('netease-sound-presets'),
          padding: BetaContentInsets.musicPaddingOf(
            context,
            const EdgeInsets.fromLTRB(22, 12, 22, 190),
          ),
          children: [
            const _NeteasePcmPresets(),
            const SizedBox(height: 24),
            const Text(
              '本地均衡预设',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            const Text('按设备实际频段调整声音，点击即可应用。'),
            const SizedBox(height: 12),
            if (equalizer.state.message != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(equalizer.state.message!),
              ),
            for (final preset in neteaseOfficialEqPresets)
              ListTile(
                title: Text(preset.name),
                subtitle: const Text('本机均衡器'),
                leading: const Icon(CupertinoIcons.waveform),
                trailing:
                    equalizer.state.enabled &&
                        equalizer.state.effectId == 'netease-eq:${preset.id}'
                    ? const Icon(CupertinoIcons.check_mark)
                    : const Icon(CupertinoIcons.chevron_forward),
                onTap: _busy ? null : () => _select(preset),
              ),
          ],
        ),
      );
}

class _NeteasePcmPresets extends ConsumerWidget {
  const _NeteasePcmPresets();

  static const _desktopDescriptions = {
    'A1': '增加立体声宽度和轻微空间感',
    'A2': '增强低频在整体声音中的比重',
    'A12': '用声道扩展与延时增加空间感',
    'A11': '用较长的回声模拟现场空间',
    'A9': '突出中频并加上柔和的空间感',
    'A3': '突出人声频段，收敛过多低频',
    'A6': '扩展立体声宽度和环绕感',
    'A4': '让声音在左右声道间缓慢移动',
    'A7': '柔化高频并加入很轻的唱片底噪',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final native = ref.watch(kugouOfficialPcmProvider);
    final catalog = ref.watch(kugouOfficialEffectCatalogProvider);
    final desktop = isWindowsDesktop;
    return catalog.when(
      loading: () => const PlatformFeedbackState(loading: true),
      error: (_, _) => TextButton(
        onPressed: () => ref.invalidate(kugouOfficialEffectCatalogProvider),
        child: const Text('音效预设加载失败，重试'),
      ),
      data: (items) => ListenableBuilder(
        listenable: native,
        builder: (context, _) => PlatformPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (desktop)
                Text(
                  '桌面版音效 · Windows 独立实现',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(CupertinoIcons.speaker),
                title: const Text('关闭声音预设'),
                trailing: native.selectedId == null
                    ? const Icon(CupertinoIcons.check_mark)
                    : null,
                onTap: native.busy ? null : () => native.select(null),
              ),
              for (final effect in items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: KugouEffectArtwork(effect.icon),
                  title: Text(effect.name),
                  subtitle: Text(
                    desktop
                        ? _desktopDescriptions[effect.id] ?? effect.description
                        : effect.description,
                  ),
                  selected: native.selectedId == effect.id,
                  trailing: native.selectedId == effect.id
                      ? const Icon(CupertinoIcons.check_mark)
                      : null,
                  onTap: native.busy ? null : () => native.select(effect.id),
                ),
              if (native.failure case final String message)
                Text(message, style: Theme.of(context).textTheme.bodySmall)
              else if (desktop && native.selectedId != null)
                Text(
                  native.processing ? '桌面音效正在处理声音' : '已选择，等待播放声音',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EffectsCatalogView extends ConsumerStatefulWidget {
  const _EffectsCatalogView({
    required this.catalog,
    required this.query,
    super.key,
  });
  final MusicEffectsCatalog catalog;
  final String query;
  @override
  ConsumerState<_EffectsCatalogView> createState() =>
      _EffectsCatalogViewState();
}

class _EffectsCatalogViewState extends ConsumerState<_EffectsCatalogView> {
  final _browse = CachedBrowseLoader();
  final _scroll = ScrollController();
  MusicEffectsCatalog get _catalog => widget.catalog;
  final List<MusicSoundEffect> _items = [];
  int _generation = 0, _page = 0;
  bool _loading = false, _more = true, _newest = false;
  String? _error, _brandId, _brandName;
  @override
  void initState() {
    super.initState();
    _scroll.addListener(_nearEnd);
    Future.microtask(() => _load(reset: true));
  }

  @override
  void dispose() {
    _browse.dispose();
    _generation++;
    _scroll.dispose();
    super.dispose();
  }

  void _nearEnd() {
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 360 &&
        !_loading &&
        _more &&
        _error == null) {
      _load();
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (!mounted || (_loading && !reset)) return;
    final generation = reset ? ++_generation : _generation;
    if (reset) _browse.reset();
    if (reset) revalidateBrowse(ref);
    final page = reset ? 1 : _page + 1;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _items.clear();
        _page = 0;
        _more = true;
      }
    });
    try {
      final repository = ref.read(platformEffectsRepositoryProvider);
      final brand = _brandId, newest = _newest, catalog = _catalog;
      final result = await _browse.load(
        key: page,
        request: () => repository.list(
          catalog,
          page: page,
          brandId: brand,
          newest: newest,
        ),
        onUpdate: (previous, current) {
          if (!mounted || generation != _generation) {
            return;
          }
          setState(() {
            replaceBrowsePage(
              _items,
              previous.items,
              current.items,
              (item) => item.id,
            );
            if (page == _page) _more = current.hasMore;
          });
        },
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        final seen = _items.map((e) => e.id).toSet();
        _items.addAll(result.items.where((e) => seen.add(e.id)));
        _page = page;
        _more = result.hasMore;
        _loading = false;
      });
    } on Object {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _error = '音效目录暂时无法加载，请重试。';
        });
      }
    }
  }

  Future<void> _chooseBrand() async {
    try {
      final brands = await ref.read(platformEffectsRepositoryProvider).brands();
      if (!mounted) return;
      final chosen = await showLiquidGlassBottomSheet<MusicEffectBrand>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) => SizedBox(
          height: MediaQuery.sizeOf(context).height * .65,
          child: Material(
            type: MaterialType.transparency,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 18),
                  child: Text(
                    '耳机品牌',
                    style: TextStyle(
                      fontSize: MusicTypography.sectionTitleSize,
                      fontWeight: MusicTypography.titleWeight,
                    ),
                  ),
                ),
                ListTile(
                  title: const Text('当前设备匹配'),
                  onTap: () => Navigator.pop(
                    context,
                    const MusicEffectBrand('', '当前设备匹配'),
                  ),
                ),
                for (final brand in brands)
                  ListTile(
                    title: Text(brand.name),
                    trailing: const Icon(
                      CupertinoIcons.chevron_forward,
                      size: 16,
                    ),
                    onTap: () => Navigator.pop(context, brand),
                  ),
                if (brands.isEmpty) const Text('暂未提供品牌列表。'),
              ],
            ),
          ),
        ),
      );
      if (chosen != null && mounted) {
        setState(() {
          _brandId = chosen.id.isEmpty ? null : chosen.id;
          _brandName = chosen.name;
        });
        await _load(reset: true);
      }
    } on Object {
      if (mounted) setState(() => _error = '耳机品牌加载失败，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final equalizer = ref.watch(musicEqualizerProvider);
    final scheme = Theme.of(context).colorScheme;
    final query = widget.query.trim().toLowerCase();
    final items = _items
        .where(
          (e) =>
              query.isEmpty ||
              '${e.name} ${e.author} ${e.category}'.toLowerCase().contains(
                query,
              ),
        )
        .toList();
    return ListenableBuilder(
      listenable: equalizer,
      builder: (context, _) => BetaGlassScrollBody(
        controller: _scroll,
        padding: BetaContentInsets.musicPaddingOf(
          context,
          EdgeInsets.fromLTRB(22, 0, 22, 190),
        ),
        children: [
          if (_catalog == MusicEffectsCatalog.earphone)
            Align(
              alignment: Alignment.centerLeft,
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: _chooseBrand,
                child: Text('${_brandName ?? '当前设备匹配'}  ›'),
              ),
            ),
          if (_catalog == MusicEffectsCatalog.community)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 180,
                  child: MusicGlassSegments<bool>(
                    expand: true,
                    groupValue: _newest,
                    children: const {false: Text('热门'), true: Text('最新')},
                    onValueChanged: (newest) {
                      if (newest == null || newest == _newest) return;
                      setState(() => _newest = newest);
                      _load(reset: true);
                    },
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),
          if (equalizer.state.effectName != null)
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    equalizer.state.enabled
                        ? '当前音效 · ${equalizer.state.effectName}'
                        : '已保存音效 · ${equalizer.state.effectName}',
                    style: const TextStyle(
                      fontSize: MusicTypography.calloutSize,
                      fontWeight: MusicTypography.bodyWeight,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '均衡预设：${equalizer.state.preset}${equalizer.state.bound && equalizer.state.enabled ? ' · 已生效' : ' · 等待开启或播放'}',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: MusicTypography.footnoteSize,
                    ),
                  ),
                  TextButton(
                    onPressed: equalizer.clearEffect,
                    child: const Text('取消音效'),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          Text(
            '沿用原版的免费音效目录与预设映射。应用时会开启均衡器，并保存对应的本机均衡预设。',
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: MusicTypography.footnoteSize,
              height: 1.6,
            ),
          ),
          if (equalizer.state.message != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                equalizer.state.message!,
                style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
              ),
            ),
          const SizedBox(height: 20),
          for (final effect in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // The catalogue's icon_url/model_icon/logo is the exact
                  // official per-effect artwork, never inferred from an EQ
                  // category. The common image boundary sizes decodes and
                  // retains a bounded persistent cache and failure state.
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: ArtworkImage(
                      uri: effect.cover,
                      width: 54,
                      height: 54,
                      fit: BoxFit.contain,
                      retryOnNetworkError: true,
                      persistentNetworkCacheKey: 'kugou-effect-${effect.id}',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          effect.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: MusicTypography.calloutSize,
                            fontWeight: MusicTypography.bodyWeight,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            effect.author,
                            effect.category,
                          ].where((s) => s.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: MusicTypography.captionSize,
                          ),
                        ),
                        Text(
                          '预设：${effect.preset}',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: MusicTypography.captionSize,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Semantics(
                    container: true,
                    button: true,
                    label: '应用${effect.name}音效',
                    onTap: equalizer.state.binding
                        ? null
                        : () => equalizer.selectPreset(
                            effect.preset,
                            effectId: effect.id,
                            effectName: effect.name,
                          ),
                    selected:
                        equalizer.state.enabled &&
                        equalizer.state.effectId == effect.id,
                    enabled: !equalizer.state.binding,
                    excludeSemantics: true,
                    child: Tooltip(
                      message: '应用${effect.name}音效',
                      child: CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        onPressed: equalizer.state.binding
                            ? null
                            : () => equalizer.selectPreset(
                                effect.preset,
                                effectId: effect.id,
                                effectName: effect.name,
                              ),
                        child: Icon(
                          equalizer.state.enabled &&
                                  equalizer.state.effectId == effect.id
                              ? CupertinoIcons.check_mark_circled_solid
                              : CupertinoIcons.plus_circle,
                          size: 27,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: BetaActivityIndicator()),
            ),
          if (_error != null)
            MusicFeatureMessage(
              message: _error!,
              onRetry: () => _load(reset: _items.isEmpty),
            ),
          if (!_loading && _error == null && items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                query.isEmpty ? '当前目录暂未返回可用的免费音效。' : '已加载的音效中没有匹配项。',
                style: TextStyle(color: scheme.onSurfaceVariant, height: 1.6),
              ),
            ),
          if (!_loading && _more)
            TextButton(onPressed: () => _load(), child: const Text('加载更多音效')),
        ],
      ),
    );
  }
}
