import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/windows_desktop.dart';
import '../../../core/audio/music_rhythm.dart';
import '../desktop_lyric_media.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../../shared/widgets/music_glass_segments.dart';
import '../../../shared/widgets/music_notice.dart';
import 'lyric_fx_panel.dart';
import 'lyric_stage_font.dart';
import 'lyric_stage_points.dart';
import 'lyric_visual_painter.dart';
import 'lyric_visual_preferences.dart';
import 'lyric_whale_stage.dart';

/// Both player menus and the visible stage edit the same persisted settings.
Future<void> showLyricVisualOptions(BuildContext context, WidgetRef ref) async {
  final visual = ref.read(lyricVisualProvider);
  final font = ref.read(lyricStageFontProvider);
  final visuals = ref.read(lyricVisualProvider.notifier);
  final fonts = ref.read(lyricStageFontProvider.notifier);
  final selected = await showLiquidGlassBottomSheet<Object>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    desktopCloseButton: false,
    desktopMaxWidth: 1280,
    sheetAnimationStyle: isWindowsDesktop
        ? (MediaQuery.disableAnimationsOf(context)
              ? AnimationStyle.noAnimation
              : const AnimationStyle(
                  duration: Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                ))
        : null,
    waitForExit: true,
    builder: (_) => _StageOptions(visual: visual, font: font),
  );
  try {
    switch (selected) {
      case LyricVisual preset:
        await visuals.select(preset);
      case LyricStageFont preset:
        await fonts.select(preset);
        if (isWindowsDesktop &&
            context.mounted &&
            ref.read(desktopStageFontProvider).value != null) {
          await ref.read(desktopStageFontProvider.notifier).useDefault();
        }
    }
  } catch (_) {
    if (!context.mounted) return;
    showMusicNotice(
      context,
      icon: Icons.error_outline_rounded,
      title: '歌词特效设置未保存',
      message: '请重试',
    );
  }
}

class _StageOptions extends StatefulWidget {
  const _StageOptions({required this.visual, required this.font});
  final LyricVisual visual;
  final LyricStageFont font;

  @override
  State<_StageOptions> createState() => _StageOptionsState();
}

class _StageOptionsState extends State<_StageOptions> {
  int _tab = 0;

  bool get _writing => _tab == 1;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 350;
    final desktop = isWindowsDesktop;
    return FractionallySizedBox(
      heightFactor: compact || desktop ? 1 : .89,
      child: SafeArea(
        top: false,
        minimum: desktop
            ? const EdgeInsets.fromLTRB(24, 14, 24, 18)
            : const EdgeInsets.fromLTRB(14, 2, 14, 12),
        child: Column(
          children: [
            Row(
              children: [
                if (!desktop) const SizedBox(width: 48),
                Expanded(
                  child: Text(
                    '歌词特效',
                    textAlign: desktop ? TextAlign.start : TextAlign.center,
                    style: desktop
                        ? Theme.of(context).textTheme.headlineSmall
                        : Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            MusicGlassSegments<int>(
              groupValue: _tab,
              children: const {0: Text('场景'), 1: Text('字体'), 2: Text('参数')},
              onValueChanged: (value) {
                if (value != null && value != _tab) {
                  setState(() => _tab = value);
                }
              },
            ),
            const SizedBox(height: 8),
            if (desktop && _writing) const _DesktopFontActions(),
            Expanded(
              child: _tab == 2
                  ? const LyricFxPanel()
                  : LayoutBuilder(
                      builder: (context, bounds) {
                        final extent = (bounds.maxHeight - 10).clamp(
                          48.0,
                          _writing ? 97.0 : 136.0,
                        );
                        return GridView.builder(
                          key: PageStorageKey(
                            _writing
                                ? 'lyric-stage-fonts'
                                : 'lyric-stage-scenes',
                          ),
                          padding: const EdgeInsets.only(bottom: 10),
                          itemCount: _writing
                              ? LyricStageFont.values.length
                              : LyricVisual.values.length,
                          gridDelegate:
                              SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: desktop ? 210 : 172,
                                mainAxisExtent: extent,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                              ),
                          itemBuilder: (context, index) {
                            if (_writing) {
                              final style = LyricStageFont.values[index];
                              return _OptionCard(
                                id: 'lyric-font-${style.id}',
                                title: style.label,
                                selected: style == widget.font,
                                onSelect: () =>
                                    Navigator.of(context).pop(style),
                                sample: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          '夜曲  Aa',
                                          style: style.style(22),
                                        ),
                                      ),
                                    ),
                                    Flexible(
                                      child: Text(
                                        style.summary,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.labelSmall,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }
                            final scene = LyricVisual.values[index];
                            return _OptionCard(
                              id: 'lyric-visual-${scene.id}',
                              title: scene.label,
                              selected: scene == widget.visual,
                              onSelect: () => Navigator.of(context).pop(scene),
                              sample: desktop && scene.hasDesktopPreview
                                  ? Image.asset(
                                      desktopLyricPresetFrame(scene),
                                      fit: BoxFit.cover,
                                      excludeFromSemantics: true,
                                    )
                                  : _SceneSample(visual: scene),
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopFontActions extends ConsumerWidget {
  const _DesktopFontActions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final custom = ref.watch(desktopStageFontProvider).value;
    final fonts = ref.read(desktopStageFontProvider.notifier);
    Future<void> handle(Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: Icons.error_outline_rounded,
            title: '无法应用歌词字体',
            message: error.toString(),
          );
        }
      }
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            onPressed: () => handle(fonts.chooseFile),
            icon: const Icon(Icons.upload_file_rounded, size: 18),
            label: const Text('导入字体'),
          ),
          if (custom != null)
            TextButton(
              onPressed: () => handle(fonts.useDefault),
              child: const Text('使用内置字体'),
            ),
        ],
      ),
    );
  }
}

class _SceneSample extends ConsumerWidget {
  const _SceneSample({required this.visual});
  final LyricVisual visual;
  static final _clock = ValueNotifier<double>(1.4);
  static const _sample = MusicRhythmFrame(
    level: .46,
    pulse: .28,
    bands: [.6, .56, .28, .32, .4, .32, .25, .18, .4, .35, .26, .3],
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (visual == LyricVisual.blueWhale ||
        visual == LyricVisual.iridescentPhoenix) {
      return Image.asset(
        visual == LyricVisual.blueWhale
            ? lyricWhaleThumbnail
            : 'assets/lyric_stage/iridescent-phoenix-preview.webp',
        fit: BoxFit.cover,
        excludeFromSemantics: true,
      );
    }
    if (visual == LyricVisual.none) {
      return const DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            colors: [Color(0xff30222b), Color(0xff17131a), Color(0xff08080b)],
          ),
        ),
        child: Center(
          child: Text(
            '夜色漫过街灯',
            style: TextStyle(
              color: Color(0xffdfb2c5),
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      );
    }
    return ColoredBox(
      color: const Color(0xff0b0d10),
      child: CustomPaint(
        painter: LyricVisualPainter(
          visual: visual,
          rhythm: _sample,
          clock: _clock,
          economical: true,
          skull: visual == LyricVisual.requiem
              ? ref.watch(lyricSkullCloudProvider).value
              : null,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({
    required this.id,
    required this.title,
    required this.selected,
    required this.onSelect,
    required this.sample,
  });

  final String id, title;
  final bool selected;
  final VoidCallback onSelect;
  final Widget sample;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? colors.secondaryContainer : colors.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: selected
              ? BorderSide(color: colors.primary, width: 1.5)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey(id),
          onTap: onSelect,
          child: Column(
            children: [
              Expanded(
                child: ExcludeSemantics(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      sample,
                      if (selected)
                        PositionedDirectional(
                          top: 5,
                          end: 5,
                          child: Icon(
                            Icons.check_circle_rounded,
                            color: colors.primary,
                            size: 16,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 6, 4),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
