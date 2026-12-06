import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../core/audio/playback_mode.dart';
import '../../../shared/widgets/beta_control_scope.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_glass_menu_item.dart';
import '../../../shared/widgets/beta_glass_popover.dart';
import '../../../shared/widgets/beta_popover_anchor.dart';

IconData queueModeIcon(PlaybackMode mode) => switch (mode) {
  PlaybackMode.sequential => Icons.playlist_play_rounded,
  PlaybackMode.list => CupertinoIcons.repeat,
  PlaybackMode.single => CupertinoIcons.repeat_1,
  PlaybackMode.random => CupertinoIcons.shuffle,
};

/// A single entry shows the current mode and all four mutually exclusive choices.
class PlaybackModeButton extends StatefulWidget {
  const PlaybackModeButton({
    required this.mode,
    required this.onSelected,
    this.immersive = false,
    this.compact = false,
    this.choices = PlaybackMode.values,
    super.key,
  });

  final PlaybackMode mode;
  final ValueChanged<PlaybackMode> onSelected;
  final bool immersive;
  final bool compact;
  final List<PlaybackMode> choices;

  @override
  State<PlaybackModeButton> createState() => _PlaybackModeButtonState();
}

class _PlaybackModeButtonState extends State<PlaybackModeButton> {
  static const double _pillRadius = 10;
  final _pillSurfaceKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final PlaybackModeButton(
      :mode,
      :onSelected,
      :immersive,
      :compact,
      :choices,
    ) = widget;
    final colors = Theme.of(context).colorScheme;
    final playerPill = compact && immersive;
    final ink = immersive ? Colors.white : colors.onSurface;
    final label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(queueModeIcon(mode), color: ink, size: playerPill ? 16 : 20),
        const SizedBox(width: 7),
        Text(
          mode.label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: ink,
            fontSize: compact && !playerPill ? 17 : 13,
          ),
        ),
        const SizedBox(width: 7),
        Icon(CupertinoIcons.chevron_down, color: ink, size: 11),
      ],
    );
    final pillDecoration = BoxDecoration(
      color: ink.withValues(alpha: .08),
      border: Border.all(color: ink.withValues(alpha: .24)),
      borderRadius: BorderRadius.circular(_pillRadius),
    );
    // The morph measures the visible pill. The enclosing CupertinoButton
    // still supplies the full 48 dp tap target, including during reopening.
    final trigger = compact
        ? KeyedSubtree(
            key: _pillSurfaceKey,
            child: Container(
              key: const ValueKey('queue-player-mode-pill'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: pillDecoration,
              child: label,
            ),
          )
        : label;
    if (BetaControlScope.appleOf(context)) {
      return Builder(
        builder: (anchorContext) {
          Future<void> choose() async {
            final box = anchorContext.findRenderObject()! as RenderBox;
            final result = await showBetaGlassPopover<PlaybackMode>(
              context: anchorContext,
              anchor: box.localToGlobal(Offset.zero) & box.size,
              width: 250,
              boundMotionToContent: true,
              builder: (menu) => SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final choice in choices)
                      Semantics(
                        selected: choice == mode,
                        child: BetaGlassMenuItem(
                          key: ValueKey('queue-mode-${choice.name}'),
                          onTap: () => Navigator.pop(menu, choice),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Icon(queueModeIcon(choice), size: 21),
                                const SizedBox(width: 12),
                                Expanded(child: Text(choice.label)),
                                const SizedBox(width: 12),
                                if (choice == mode)
                                  const Icon(
                                    CupertinoIcons.check_mark,
                                    size: 18,
                                  )
                                else
                                  const SizedBox(width: 18),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
            if (anchorContext.mounted && result != null && result != mode) {
              onSelected(result);
            }
          }

          if (compact) {
            return Semantics(
              label: '当前${mode.label}，选择播放模式',
              child: BetaPopoverAnchor(
                radius: _pillRadius,
                surfaceKey: _pillSurfaceKey,
                flatDecoration: pillDecoration,
                foreground: Center(child: label),
                child: CupertinoButton(
                  key: const ValueKey('queue-playback-mode'),
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 48),
                  onPressed: choose,
                  child: trigger,
                ),
              ),
            );
          }
          return BetaGlassButton(
            key: const ValueKey('queue-playback-mode'),
            height: 44,
            horizontalPadding: 12,
            label: '当前${mode.label}，选择播放模式',
            onPressed: choose,
            child: label,
          );
        },
      );
    }
    return PopupMenuButton<PlaybackMode>(
      key: const ValueKey('queue-playback-mode'),
      tooltip: '播放模式：${mode.label}',
      initialValue: mode,
      color: immersive ? const Color(0xFF25262C) : colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      position: PopupMenuPosition.under,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final choice in choices)
          PopupMenuItem<PlaybackMode>(
            key: ValueKey('queue-mode-${choice.name}'),
            value: choice,
            child: Semantics(
              selected: choice == mode,
              child: Row(
                children: [
                  Icon(queueModeIcon(choice), color: ink, size: 21),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(choice.label, style: TextStyle(color: ink)),
                  ),
                  const SizedBox(width: 16),
                  if (choice == mode)
                    Icon(Icons.check_rounded, color: ink, size: 19)
                  else
                    const SizedBox(width: 19),
                ],
              ),
            ),
          ),
      ],
      child: Semantics(
        button: true,
        label: '当前${mode.label}，选择播放模式',
        child: Container(
          constraints: BoxConstraints(minHeight: playerPill ? 48 : 44),
          padding: playerPill
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: compact
              ? null
              : BoxDecoration(
                  color: ink.withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(13),
                ),
          child: playerPill ? Center(widthFactor: 1, child: trigger) : trigger,
        ),
      ),
    );
  }
}
