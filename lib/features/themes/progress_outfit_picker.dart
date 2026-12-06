import '../../core/platform/windows_desktop.dart';
import '../player/presentation/shinchan_progress_walker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/music_notice.dart';
import '../player/presentation/ip_progress_decoration.dart';
import 'music_theme_preset.dart';
import 'music_typography.dart';
import 'progress_decoration_picker.dart';
import 'theme_controller.dart';

/// One role catalogue is the normal entry point. Customization replaces that
/// catalogue with rail previews, keeping the current character unchanged.
class ProgressOutfitPicker extends ConsumerStatefulWidget {
  const ProgressOutfitPicker({this.collapsible = false, super.key});

  /// The gallery keeps the selected outfit in view while the catalog is closed.
  final bool collapsible;

  @override
  ConsumerState<ProgressOutfitPicker> createState() =>
      _ProgressOutfitPickerState();
}

class _ProgressOutfitPickerState extends ConsumerState<ProgressOutfitPicker> {
  bool _catalogOpen = false;
  bool _customizing = false;
  bool _saving = false;

  Future<void> _select(ProgressDecoration value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final controller = ref.read(themeVisualSettingsProvider.notifier);
      if (_customizing) {
        await controller.setProgressStyle(value);
      } else {
        await controller.setProgressOutfit(value);
      }
    } on Object {
      if (mounted) {
        showMusicNotice(
          context,
          icon: Icons.error_outline_rounded,
          title: '装扮未保存',
          message: '请稍后重试',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(themeVisualSettingsProvider);
    final preset = ref.watch(effectiveMusicThemeProvider);
    final character = settings.progressCharacter;
    final style = settings.progressStyle;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final desktopCatalog = isWindowsDesktop && widget.collapsible;
    final summary = Text(
      '${progressDecorationLabel(character)} · ${progressTrackLabel(style)}轨道',
      key: const ValueKey('progress-outfit-summary'),
      style: theme.textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    );
    final actionLabel = _catalogOpen ? '收起角色与轨道' : '选择角色与轨道';
    final actionIcon = Icon(
      _catalogOpen ? Icons.expand_less_rounded : Icons.expand_more_rounded,
    );
    void toggleCatalog() => setState(() => _catalogOpen = !_catalogOpen);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('progress-outfit-preview'),
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            children: [
              if (desktopCatalog) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('进度条装扮', style: theme.textTheme.titleMedium),
                            summary,
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: FilledButton(
                            key: const ValueKey('progress-outfit-catalog'),
                            onPressed: toggleCatalog,
                            style: FilledButton.styleFrom(
                              backgroundColor: scheme.surfaceContainerHighest,
                              foregroundColor: scheme.onSurface,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                            ),
                            child: Wrap(
                              spacing: 4,
                              alignment: WrapAlignment.center,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [Text(actionLabel), actionIcon],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
              ],
              _OutfitPreview(settings: settings, preset: preset),
              if (!desktopCatalog) summary,
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (widget.collapsible && !desktopCatalog)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('progress-outfit-catalog'),
              onPressed: toggleCatalog,
              icon: actionIcon,
              label: Text(actionLabel),
            ),
          ),
        TweenAnimationBuilder<double>(
          tween: Tween(
            begin: !widget.collapsible || _catalogOpen ? 1.0 : 0.0,
            end: !widget.collapsible || _catalogOpen ? 1.0 : 0.0,
          ),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          // Retain the catalog while animating, then remove the fully closed
          // subtree from layout and accessibility traversal.
          builder: (context, factor, child) => Offstage(
            offstage: factor == 0,
            child: TickerMode(
              enabled: factor > 0,
              child: ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: factor,
                  child: child,
                ),
              ),
            ),
          ),
          child: IgnorePointer(
            ignoring: widget.collapsible && !_catalogOpen,
            child: ExcludeSemantics(
              excluding: widget.collapsible && !_catalogOpen,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(
                        _customizing ? '自定义轨道' : '选择角色',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      TextButton.icon(
                        key: const ValueKey('progress-outfit-customize'),
                        onPressed: _saving
                            ? null
                            : () =>
                                  setState(() => _customizing = !_customizing),
                        icon: Icon(
                          _customizing
                              ? Icons.check_rounded
                              : Icons.tune_rounded,
                        ),
                        label: Text(_customizing ? '完成搭配' : '自定义搭配'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    _customizing ? '只更换轨道，保留当前角色。' : '选择角色时，会同时搭配同系列轨道。',
                    style: TextStyle(
                      fontSize: MusicTypography.footnoteSize,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  IgnorePointer(
                    ignoring: _saving,
                    child: ProgressDecorationPicker(
                      selected: _customizing ? style : character,
                      character: !_customizing,
                      preset: preset,
                      onSelected: _select,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The same track shape, character size and optical alignment as the player.
/// A single paused preview lets users compare saved mixes without starting
/// animation loops in the catalogue or writing defaults during a rebuild.
class _OutfitPreview extends StatelessWidget {
  const _OutfitPreview({required this.settings, required this.preset});
  final ThemeVisualSettings settings;
  final MusicThemePreset preset;

  @override
  Widget build(BuildContext context) {
    final ip = decorationIp(settings.progressCharacter, preset);
    final size = progressCompanionSize(ip);
    return ExcludeSemantics(
      child: SizedBox(
        height: 72,
        child: LayoutBuilder(
          builder: (context, bounds) => Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 16,
                right: 16,
                top: 36,
                child: ProgressTrackPreview(
                  ip: decorationIp(settings.progressStyle, preset),
                ),
              ),
              if (ip == MusicThemeIp.classic)
                Positioned(
                  left: 16 + (bounds.maxWidth - 32) * .68 - 4.5,
                  top: 43.5,
                  child: Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: progressTrackColorForIp(
                        decorationIp(settings.progressStyle, preset),
                      ),
                      shape: BoxShape.circle,
                    ),
                  ),
                )
              else
                Positioned(
                  left:
                      16 +
                      progressCompanionLeft(
                        ip: ip,
                        progress: .68,
                        availableWidth: bounds.maxWidth - 32,
                        companionWidth: size.width,
                      ),
                  top: progressCompanionTop(ip, trackCenterY: 48),
                  child: ip == MusicThemeIp.shinchan
                      ? ShinchanProgressWalker(
                          width: size.width,
                          presetId: preset.id,
                          weather: settings.shinchanWeather,
                          playing: false,
                        )
                      : IpProgressCompanion(ip: ip, playing: false),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
