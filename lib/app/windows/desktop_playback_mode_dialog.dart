import 'package:flutter/material.dart';

import '../../core/audio/playback_mode.dart';
import '../../shared/widgets/beta_glass_popover.dart';
import 'desktop_glass.dart';

/// Closing the window or pressing Escape returns no draft. Only Done passes
/// the new playback order to the collection that opened the dialog.
Future<PlaybackOrder?> showDesktopPlaybackMode(
  BuildContext context,
  PlaybackOrder initial,
) => showBetaGlassDialog<PlaybackOrder>(
  context: context,
  label: '关闭播放模式',
  barrierColor: Colors.black.withValues(alpha: .51),
  builder: (_) => _PlaybackModeDialog(initial: initial),
);

class _PlaybackModeDialog extends StatefulWidget {
  const _PlaybackModeDialog({required this.initial});
  final PlaybackOrder initial;

  @override
  State<_PlaybackModeDialog> createState() => _PlaybackModeDialogState();
}

class _PlaybackModeDialogState extends State<_PlaybackModeDialog> {
  late PlaybackOrder _draft = widget.initial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = dark ? const Color(0xff80caff) : const Color(0xff076db7);
    return Dialog(
      key: const ValueKey('desktop-playback-mode'),
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: DesktopGlass(
        radius: 22,
        edgeHighlight: true,
        tint: dark ? const Color(0xb017191d) : const Color(0xd9f5f8fd),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 546),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text('播放模式', style: theme.textTheme.titleLarge),
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, size: 19),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _ModeChoices<bool>(
                  title: '播放顺序',
                  value: _draft.shuffle,
                  accent: accent,
                  choices: const [
                    (
                      value: false,
                      icon: Icons.format_list_numbered_rounded,
                      label: '顺序播放',
                    ),
                    (value: true, icon: Icons.shuffle_rounded, label: '随机播放'),
                  ],
                  onSelected: (shuffle) => setState(
                    () => _draft = _draft.copyWith(shuffle: shuffle),
                  ),
                ),
                const SizedBox(height: 12),
                _ModeChoices<PlaybackRepeat>(
                  title: '循环方式',
                  value: _draft.repeat,
                  accent: accent,
                  choices: const [
                    (
                      value: PlaybackRepeat.off,
                      icon: Icons.repeat_rounded,
                      label: '不循环',
                    ),
                    (
                      value: PlaybackRepeat.all,
                      icon: Icons.repeat_rounded,
                      label: '列表循环',
                    ),
                    (
                      value: PlaybackRepeat.one,
                      icon: Icons.repeat_one_rounded,
                      label: '单曲循环',
                    ),
                  ],
                  onSelected: (repeat) =>
                      setState(() => _draft = _draft.copyWith(repeat: repeat)),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xff0076db),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(82, 38),
                    ),
                    onPressed: () => Navigator.pop(context, _draft),
                    child: const Text('完成'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Keep equal-width buttons across a group, and wrap at large text sizes or
/// when a snapped window cannot fit all choices on the same line.
class _ModeChoices<T extends Object> extends StatelessWidget {
  const _ModeChoices({
    required this.title,
    required this.value,
    required this.accent,
    required this.choices,
    required this.onSelected,
  });

  final String title;
  final T value;
  final Color accent;
  final List<({T value, IconData icon, String label})> choices;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final minWidth = 68 + MediaQuery.textScalerOf(context).scale(14) * 4;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, area) {
            const gap = 9.0;
            final count = ((area.maxWidth + gap) / (minWidth + gap))
                .floor()
                .clamp(1, choices.length);
            final width = (area.maxWidth - gap * (count - 1)) / count;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final option in choices)
                  SizedBox(
                    width: width,
                    child: Semantics(
                      selected: value == option.value,
                      inMutuallyExclusiveGroup: true,
                      child: OutlinedButton(
                        key: ValueKey((
                          'desktop-playback-option',
                          option.value,
                        )),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          backgroundColor: value == option.value
                              ? accent.withValues(alpha: .14)
                              : colors.onSurface.withValues(alpha: .04),
                          foregroundColor: colors.onSurface,
                          side: BorderSide(
                            color: value == option.value
                                ? accent
                                : colors.onSurface.withValues(alpha: .20),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        onPressed: () => onSelected(option.value),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 7,
                          children: [
                            _ModeIcon(
                              icon: option.icon,
                              off: option.value == PlaybackRepeat.off,
                              color: value == option.value
                                  ? accent
                                  : colors.onSurfaceVariant,
                            ),
                            Flexible(
                              child: Text(
                                option.label,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _ModeIcon extends StatelessWidget {
  const _ModeIcon({required this.icon, required this.off, required this.color});
  final IconData icon;
  final bool off;
  final Color color;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Icon(icon, size: 19, color: color),
      if (off)
        Transform.rotate(
          angle: .78,
          child: ColoredBox(
            color: color,
            child: const SizedBox(width: 20, height: 1.4),
          ),
        ),
    ],
  );
}
