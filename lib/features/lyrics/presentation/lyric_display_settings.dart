import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/beta_anchored_menu.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../music_platform/presentation/platform_design.dart';
import '../../themes/personal_style.dart';

/// A dedicated mobile settings page with a local sample to preview wrapping.
class LyricDisplaySettingsPage extends StatelessWidget {
  const LyricDisplaySettingsPage({super.key});

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    settingsPage: true,
    title: '歌词显示',
    child: ListView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
      children: const [LyricDisplaySettings()],
    ),
  );
}

/// Edits the same lyric preferences that the player or sidebar reads.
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
      final controller = ref.read(personalStyleProvider.notifier);
      await controller.change(values);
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
    final style = ref.watch(personalStyleProvider);
    final size =
        _previewSize ??
        (style.lyricSize > 0
            ? style.lyricSize
            : (style.lyricPresentation == LyricPresentation.clear
                  ? 20.0
                  : 24.0));
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final border = Border.all(
      color: colors.outlineVariant.withValues(alpha: .5),
    );
    final radius = BorderRadius.circular(14);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: radius,
            border: border,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                Row(
                  children: [
                    const Text('字号'),
                    Expanded(
                      child: Slider(
                        min: 20,
                        max: 40,
                        divisions: 20,
                        value: size,
                        label: '${size.round()}',
                        semanticFormatterCallback: (value) =>
                            '${value.round()}',
                        onChanged: (value) =>
                            setState(() => _previewSize = value),
                        onChangeEnd: (value) {
                          setState(() => _previewSize = null);
                          _save({'lyricSize': value});
                        },
                      ),
                    ),
                    Text('${size.round()}', style: theme.textTheme.bodyMedium),
                  ],
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      const Expanded(child: Text('样式')),
                      BetaAnchoredMenu<LyricPresentation>(
                        tooltip: '歌词样式',
                        value: style.lyricPresentation,
                        values: LyricPresentation.values,
                        label: (value) => switch (value) {
                          LyricPresentation.current => '默认',
                          LyricPresentation.focus => '聚焦',
                          LyricPresentation.clear => '清晰',
                        },
                        onSelected: (value) =>
                            _save({'lyricPresentation': value.name}),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: radius,
            border: border,
          ),
          padding: const EdgeInsets.all(20),
          child: Column(
            spacing: 9,
            children: [
              Text(
                '晚风穿过街角',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: size,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '灯光落在路上',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontSize: size * .85,
                  color: colors.onSurfaceVariant.withValues(
                    alpha: style.lyricPresentation == LyricPresentation.focus
                        ? .45
                        : .8,
                  ),
                ),
              ),
              if (style.lyricPresentation != LyricPresentation.focus)
                Text(
                  '我们一同听完这首歌',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontSize: size * .85,
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
