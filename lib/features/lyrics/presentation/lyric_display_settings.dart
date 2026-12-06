import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/music_notice.dart';
import '../../themes/personal_style.dart';
import 'lyric_style_slider.dart';

/// Edits the same lyric preferences read by the desktop sidebar.
class LyricDisplaySettings extends ConsumerStatefulWidget {
  const LyricDisplaySettings({super.key});

  @override
  ConsumerState<LyricDisplaySettings> createState() =>
      _LyricDisplaySettingsState();
}

class _LyricDisplaySettingsState extends ConsumerState<LyricDisplaySettings> {
  double? _previewSize;

  Future<void> _save(Map<String, Object?> values) async {
    try {
      await ref
          .read(personalStyleProvider.notifier)
          .changeDesktopLyrics(DesktopLyricTarget.sidebar, values);
    } catch (_) {
      if (!mounted) return;
      showMusicNotice(
        context,
        icon: Icons.error_outline_rounded,
        title: '歌词设置未保存，请重试',
        message: '',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = ref
        .watch(personalStyleProvider)
        .forDesktopLyrics(DesktopLyricTarget.sidebar);
    final size =
        (_previewSize ?? (style.lyricSize > 0 ? style.lyricSize : 24.0)).clamp(
          20.0,
          40.0,
        );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final sizing = Row(
      children: [
        const Text('字号'),
        Expanded(
          child: LyricStyleSlider(
            key: const ValueKey('desktop-lyric-size'),
            label: '歌词字号',
            min: 20,
            max: 40,
            divisions: 20,
            value: size,
            onChanged: (value) => setState(() => _previewSize = value),
            onChangeEnd: (value) {
              setState(() => _previewSize = null);
              _save({'lyricSize': value});
            },
          ),
        ),
        Text('${size.round()}', style: theme.textTheme.bodyMedium),
      ],
    );
    final presentation = Row(
      children: [
        const Text('样式'),
        const SizedBox(width: 12),
        Expanded(
          child: CupertinoSlidingSegmentedControl<LyricPresentation>(
            groupValue: style.lyricPresentation,
            backgroundColor: colors.surfaceContainerHighest,
            thumbColor: colors.secondaryContainer,
            children: {
              for (final value in LyricPresentation.values)
                value: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Text(
                    switch (value) {
                      LyricPresentation.current => '默认',
                      LyricPresentation.focus => '聚焦',
                      LyricPresentation.clear => '清晰',
                    },
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
            },
            onValueChanged: (value) {
              if (value != null && value != style.lyricPresentation) {
                _save({'lyricPresentation': value.name});
              }
            },
          ),
        ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .5)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: LayoutBuilder(
          builder: (context, constraints) =>
              constraints.maxWidth >=
                  MediaQuery.textScalerOf(context).scale(440)
              ? Row(
                  children: [
                    Expanded(child: sizing),
                    Container(
                      width: 1,
                      height: 24,
                      margin: const EdgeInsets.symmetric(horizontal: 16),
                      color: colors.outlineVariant,
                    ),
                    Expanded(child: presentation),
                  ],
                )
              : Column(children: [sizing, const Divider(), presentation]),
        ),
      ),
    );
  }
}
