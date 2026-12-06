import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../themes/music_typography.dart';
import '../../themes/theme_controller.dart';
import 'beta_guide_preview.dart';
import 'beta_player_style_previews.dart';
import 'mesting_music_companions.dart';

typedef _GuidePage = ({String title, String body});

// A page starts with its heading. Later headings also track horizontal travel.
const _moduleStops = [0.0, .26, .61, 1.0];

const betaGuidePages = <_GuidePage>[
  (
    title: '发现你的音乐',
    body: '从首页查看每日推荐、新歌和榜单，在发现页试试私人 FM 或刷歌推荐。轻点搜索，可在歌曲、专辑、歌手、歌单和歌词之间切换。',
  ),
  (title: '播放与歌词', body: '轻点底部播放胶囊展开歌曲页，再点封面切换同步歌词。歌曲菜单可以查看评论、选择可用音质和更换播放器风格。'),
  (
    title: '待播与下载',
    body:
        '单点一首歌即可播放，“播放全部”将整组加入队列。在待播列表拖动排序或左滑移除。在歌曲菜单可下载有权限的音质，已完成的文件可在设置中查找。',
  ),
  (
    title: '三平台账号',
    body: '酷狗音乐、网易云音乐和汽水音乐分别使用对应平台的账号。切换平台时，各自保留登录状态。收藏、歌单和会员功能按平台及账号权限显示。',
  ),
  (
    title: '和朋友一起听',
    body: '在酷狗或网易云打开支持的一起听入口，邀请朋友同步播放。酷狗的歌手页和用户主页提供关注入口，在消息里可以查看私信和邀请。',
  ),
  (
    title: '调成你的样子',
    body:
        '在“设置 → 装扮”更换主题、启动页和进度角色。“设置 → 玻璃效果”提供轻量、完整玻璃和动态性能三档。动态性能会随滑动与转场自动调整。',
  ),
  (title: '选择播放器风格', body: '点按任一预览即可保存为你的播放器风格。也可以在装扮或歌曲菜单里随时更换。'),
  (title: '开始你的音乐之旅', body: '从首页找一首歌开始。想再看看这些操作，打开“设置 → 使用指南”。'),
];

class BetaOnboardingPage extends ConsumerStatefulWidget {
  const BetaOnboardingPage({
    required this.onFinish,
    this.replay = false,
    super.key,
  });

  final VoidCallback onFinish;

  /// Settings replay can close immediately. First-run Skip takes users to
  /// the final action, preserving the entry coordinator's completion rule.
  final bool replay;

  @override
  ConsumerState<BetaOnboardingPage> createState() => BetaOnboardingPageState();
}

class BetaOnboardingPageState extends ConsumerState<BetaOnboardingPage>
    with TickerProviderStateMixin {
  final _pager = PageController();
  late final _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 640),
  );
  late final _skip = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    value: 1,
  );
  late final Listenable _modules = Listenable.merge([_intro, _skip]);
  late final Listenable _headingMotion = Listenable.merge([_modules, _pager]);
  int _index = 0;
  int _presentedPage = 0;
  int? _skipFrom;
  bool _started = false;

  int get _last => betaGuidePages.length - 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
    } else if (!_started) {
      _intro.forward();
    }
    _started = true;
  }

  Future<void> _skipToLast() async {
    if (_index == _last || _skipFrom != null || !_pager.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pager.jumpToPage(_last);
      _present(_last);
      return;
    }
    setState(() {
      _skipFrom = _index;
      _skip.value = 0;
    });
    // Show only the current and final pages, even when skipping from page one.
    _pager.jumpToPage(_last);
    _present(_last, headingAlreadyVisible: false);
    try {
      await _skip.forward().orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted) setState(() => _skipFrom = null);
  }

  /// Android Back is also dispatched here by the app-level entry coordinator.
  void goBack() {
    if (_index > 0) _page(_index - 1);
  }

  void _page(int index) {
    if (!_pager.hasClients) return;
    if (_skipFrom != null) {
      _skip.stop();
      setState(() => _skipFrom = null);
    }
    // Start from the current swipe or button animation, including reversals.
    if (MediaQuery.disableAnimationsOf(context)) {
      _pager.jumpToPage(index);
      _present(index);
    } else {
      _pager.animateToPage(
        index,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  void _present(int page, {bool headingAlreadyVisible = true}) {
    if (page == _presentedPage) return;
    _presentedPage = page;
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
    } else {
      // The arriving heading has already faded in with the swipe. Start the
      // illustration on the very next frame and continue into the summary.
      _intro.forward(from: headingAlreadyVisible ? _moduleStops[1] : 0);
    }
  }

  bool _pageSettled(ScrollEndNotification event) {
    // The vertical scroll view belongs to each guide page. A partially dragged
    // or cancelled horizontal gesture must not start another page's modules.
    if (event.depth == 0 && event.metrics.axis == Axis.horizontal) {
      _present(_pager.page?.round() ?? _index);
    }
    return false;
  }

  @override
  void dispose() {
    _intro.dispose();
    _skip.dispose();
    _pager.dispose();
    super.dispose();
  }

  Widget _content(int index, {bool departingSkip = false}) {
    return _GuideContent(
      key: ValueKey(index),
      index: index,
      module: (stage, child) => _GuideModule(
        key: ValueKey('guide-module-$index-$stage'),
        motion: stage == 0 && !departingSkip ? _headingMotion : _modules,
        stage: stage,
        progress: () {
          if (departingSkip) return 1 - _skip.value;
          if (index == _presentedPage) return _intro.value;
          if (stage != 0 || _skipFrom != null || !_pager.hasClients) return 0;
          // Bind only the heading to swipe position. A cancelled drag winds
          // back naturally and never starts the offscreen content modules.
          final distance = (index - (_pager.page ?? _index)).abs();
          return ((.98 - distance) / .55).clamp(0.0, 1.0) * _moduleStops[1];
        },
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_index > 0) {
          goBack();
        } else {
          widget.onFinish();
        }
      },
      child: Scaffold(
        key: const ValueKey('beta10-onboarding'),
        backgroundColor: colors.surface,
        body: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  colors.primary.withValues(alpha: .12),
                  colors.surface,
                ),
                colors.surface,
                colors.surfaceContainerLow,
              ],
              stops: const [0, .52, 1],
            ),
          ),
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 10, 24, 4),
                      child: Row(
                        children: [
                          Icon(
                            CupertinoIcons.music_note,
                            size: 19,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Mesting Music',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          BetaGlassButton(
                            height: 44,
                            onPressed: widget.replay
                                ? widget.onFinish
                                : _index == _last
                                ? null
                                : _skipToLast,
                            child: Text(widget.replay ? '关闭' : '跳过'),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          NotificationListener<ScrollEndNotification>(
                            onNotification: _pageSettled,
                            child: PageView.builder(
                              controller: _pager,
                              itemCount: betaGuidePages.length,
                              onPageChanged: (value) {
                                if (value != _index) {
                                  setState(() => _index = value);
                                }
                              },
                              itemBuilder: (_, index) => TickerMode(
                                enabled: index == _index,
                                child: _content(index),
                              ),
                            ),
                          ),
                          if (_skipFrom case final from?)
                            IgnorePointer(
                              child: ExcludeSemantics(
                                child: TickerMode(
                                  enabled: false,
                                  child: _content(from, departingSkip: true),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < betaGuidePages.length; i++)
                          Semantics(
                            label: '第 ${i + 1} 页，共 ${betaGuidePages.length} 页',
                            selected: i == _index,
                            button: true,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _page(i),
                              child: SizedBox(
                                width: 29,
                                height: 44,
                                child: Center(
                                  child: AnimatedContainer(
                                    key: ValueKey('guide-progress-$i'),
                                    duration: reduced
                                        ? Duration.zero
                                        : const Duration(milliseconds: 200),
                                    width: i == _index ? 21 : 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(6),
                                      color: i == _index
                                          ? colors.primary
                                          : colors.onSurface.withValues(
                                              alpha: .22,
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 3, 24, 16),
                      child: Row(
                        children: [
                          if (_index > 0) ...[
                            BetaGlassButton(
                              width: 52,
                              height: 52,
                              label: '上一页',
                              onPressed: goBack,
                              child: const Icon(CupertinoIcons.chevron_back),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: BetaGlassButton(
                              blue: true,
                              key: const ValueKey('guide-next'),
                              onPressed: _index == _last
                                  ? widget.onFinish
                                  : () => _page(_index + 1),
                              child: Text(_index == _last ? '开始使用' : '下一步'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Adjacent intervals keep the modules distinct with no idle timing gap.
class _GuideModule extends StatelessWidget {
  const _GuideModule({
    required this.motion,
    required this.stage,
    required this.progress,
    required this.child,
    super.key,
  });

  final Listenable motion;
  final int stage;
  final double Function() progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedBuilder(
      animation: motion,
      child: RepaintBoundary(child: child),
      builder: (_, child) {
        final amount = Interval(
          _moduleStops[stage],
          _moduleStops[stage + 1],
          curve: Curves.easeOutQuart,
        ).transform(progress());
        final travel = (1 - amount) * (10 + stage * 3);
        return IgnorePointer(
          ignoring: amount == 0,
          child: Opacity(
            opacity: amount,
            child: Transform.translate(offset: Offset(0, travel), child: child),
          ),
        );
      },
    );
  }
}

class _GuideContent extends ConsumerWidget {
  const _GuideContent({required this.index, required this.module, super.key});

  final int index;
  final Widget Function(int stage, Widget child) module;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final page = betaGuidePages[index];
    final guest =
        index == 3 &&
        ref.watch(
          platformAccountProvider.select((account) => account.value == null),
        );
    final title = guest ? '游客与平台账号' : page.title;
    final body = guest
        ? '游客可浏览公开内容、搜索和播放开放资源。使用收藏、个人歌单和平台会员功能时，可以登录对应平台账号。'
        : page.body;
    final preview = switch (index) {
      6 => const BetaPlayerStylePreviews(),
      7 => const MestingMusicCompanions(height: 176),
      _ => BetaGuidePreview(index: index),
    };

    return LayoutBuilder(
      builder: (context, bounds) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 10),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (bounds.maxHeight - 24).clamp(0, double.infinity),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              module(
                0,
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      color: colors.onSurface,
                      fontSize: 34,
                      height: 1.15,
                      fontWeight: MusicTypography.titleWeight,
                      letterSpacing: -.6,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              module(1, preview),
              const SizedBox(height: 18),
              module(
                2,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      body,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: MusicTypography.bodySize,
                        height: 1.58,
                      ),
                    ),
                    if (index == 5) ...[
                      const SizedBox(height: 12),
                      const _ThemeChoices(),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeChoices extends ConsumerWidget {
  const _ThemeChoices();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(musicThemeProvider.select((theme) => theme.id));
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in [
          ('classic', '浅色'),
          ('classic-dark', '深色'),
          ('classic-system', '跟随系统'),
        ])
          BetaSelectionChip(
            label: Text(mode.$2),
            selected: selected == mode.$1,
            onSelected: (_) =>
                ref.read(musicThemeProvider.notifier).select(mode.$1),
          ),
      ],
    );
  }
}
