import '../../../shared/widgets/beta_glass_popover.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import 'playback_settings_page.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../music_platform/domain/platform_session.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/models/track.dart';
import '../../../core/audio/playback_mode.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../core/platform/distribution_channel.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_glass_scroll_body.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_anchored_menu.dart';
import '../../../shared/widgets/beta_popover_anchor.dart';
import '../../themes/beta_appearance.dart';
import '../../music_platform/default_playback_quality.dart';
import '../../music_platform/presentation/platform_design.dart';
import '../../lyrics/status_bar_lyrics.dart';
import '../../lyrics/presentation/status_text_lyrics_settings.dart';
import '../../../core/platform/lyrics_overlay_bridge.dart';
import '../../../core/platform/lyric_presentation.dart';

class PlaybackPreferencesPage extends ConsumerStatefulWidget {
  const PlaybackPreferencesPage({this.inline = false, super.key});

  /// Let the desktop settings scroll own the viewport for these same fields.
  final bool inline;
  @override
  ConsumerState<PlaybackPreferencesPage> createState() =>
      _PlaybackPreferencesPageState();
}

class _PlaybackPreferencesPageState
    extends ConsumerState<PlaybackPreferencesPage> {
  TrackSource _source = TrackSource.netease;
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    _source = switch (ref.read(platformAccountProvider).value?.platform) {
      MusicPlatform.netease => TrackSource.netease,
      MusicPlatform.qishui => TrackSource.qishui,
      _ => TrackSource.kugou,
    };
  }

  @override
  Widget build(BuildContext context) {
    final preferences = ref.watch(defaultPlaybackQualityProvider);
    final order =
        ref.watch(playbackOrderProvider).value ?? const PlaybackOrder();
    final handler = ref.read(audioHandlerProvider);
    final savedLyricMode = ref.watch(lyricPresentationProvider);
    final lyricModes = [
      LyricPresentation.off,
      LyricPresentation.desktop,
      if (supportsStatusBarLyrics) ...[
        LyricPresentation.statusText,
        LyricPresentation.island,
      ],
    ];
    final lyricMode = lyricModes.contains(savedLyricMode)
        ? savedLyricMode
        : LyricPresentation.off;
    Future<void> apply(Future<void> Function() task) async {
      if (_saving) return;
      setState(() => _saving = true);
      try {
        await task();
      } catch (_) {
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: Icons.error_outline_rounded,
            title: '设置未保存，请重试',
            message: '',
          );
        }
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    }

    final fields = <Widget>[
      Text('默认播放音质', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      const Text(
        '按歌曲实际音源分别保存。从下一次载入音源开始生效，不会中断当前歌曲。平台账号与版权权限决定可用档位，播放器显示实际返回音质。',
      ),
      const SizedBox(height: 24),
      _PlaybackChoice<TrackSource>(
        value: _source,
        label: '音乐平台',
        platformSelector: true,
        options: const [
          (value: TrackSource.netease, label: '网易云'),
          (value: TrackSource.kugou, label: '酷狗'),
          (value: TrackSource.qishui, label: '汽水'),
        ],
        onChanged: _saving ? null : (v) => setState(() => _source = v),
      ),
      const SizedBox(height: 18),
      _PlaybackChoice<String>(
        value: preferences[_source] ?? 'auto',
        label: '默认音质',
        platformSelector: true,
        showAllOptions: true,
        options: [
          (
            value: 'auto',
            label: isWindowsDesktop && _source == TrackSource.netease
                ? '自动（优先沉浸环绕声）'
                : '最高可用音质（自动）',
          ),
          for (final q in DefaultPlaybackQuality.options(_source))
            (value: q.code, label: q.label),
        ],
        onChanged: _saving
            ? null
            : (v) => apply(
                () => ref
                    .read(defaultPlaybackQualityProvider.notifier)
                    .select(_source, v),
              ),
      ),
      const Padding(
        padding: EdgeInsets.only(top: 12),
        child: Text('所选档位不可用时，会回退到该音源可播放的档位。当前歌曲的音质按钮仍可手动切换。'),
      ),
      const SizedBox(height: 32),
      Text('播放顺序', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 14),
      _PlaybackChoice<PlaybackRepeat>(
        value: order.repeat,
        label: '循环方式',
        options: [
          for (final repeat in PlaybackRepeat.values)
            (value: repeat, label: repeat.label),
        ],
        onChanged: _saving
            ? null
            : (v) => apply(
                () => handler.setRepeatMode(switch (v) {
                  PlaybackRepeat.off => AudioServiceRepeatMode.none,
                  PlaybackRepeat.all => AudioServiceRepeatMode.all,
                  PlaybackRepeat.one => AudioServiceRepeatMode.one,
                }),
              ),
      ),
      const SizedBox(height: 8),
      BetaSwitchTile(
        contentPadding: EdgeInsets.zero,
        desktopHoverColor: Colors.transparent,
        title: const Text('随机播放'),
        subtitle: const Text('与循环方式分别设置'),
        value: order.shuffle,
        onChanged: _saving
            ? null
            : (v) => apply(() => handler.setShuffleEnabled(v)),
      ),
      if (supportsStatusBarLyrics || isWindowsDesktop) ...[
        const SizedBox(height: 22),
        _PlaybackChoice<LyricPresentation>(
          value: lyricMode,
          label: '歌词呈现方式',
          options: [
            for (final mode in lyricModes) (value: mode, label: mode.label),
          ],
          onChanged: _saving
              ? null
              : (mode) => apply(() async {
                  final bridge = ref.read(lyricsOverlayBridgeProvider);
                  if (mode == LyricPresentation.desktop) {
                    final track = ref.read(currentTrackProvider);
                    await ref
                        .read(lyricsOverlayProvider.notifier)
                        .show(
                          current: track.title,
                          next: track.artist,
                          playing:
                              ref.read(playbackStateProvider).value?.playing ??
                              false,
                        );
                    return;
                  }
                  await ref
                      .read(lyricPresentationProvider.notifier)
                      .select(mode);
                  if (mode == LyricPresentation.statusText &&
                      !await bridge.canDrawOverlays()) {
                    await bridge.requestPermission();
                  }
                  if (mode == LyricPresentation.island &&
                      !await bridge.notificationPermissionGranted()) {
                    await bridge.requestNotificationPermission();
                  }
                }),
        ),
        if (lyricMode == LyricPresentation.statusText)
          const StatusTextLyricsSettings(),
      ],
      if (supportsStatusBarLyrics && lyricMode == LyricPresentation.island) ...[
        const SizedBox(height: 14),
        _PlaybackChoice<int>(
          value: ref.watch(statusBarLyricsLeadProvider).value ?? 0,
          label: '岛歌词提前量',
          options: const [
            (value: -1000, label: '延后 1 秒'),
            (value: -500, label: '延后 0.5 秒'),
            (value: 0, label: '默认'),
            (value: 250, label: '提前 0.25 秒'),
            (value: 500, label: '提前 0.5 秒'),
            (value: 750, label: '提前 0.75 秒'),
            (value: 1000, label: '提前 1 秒'),
            (value: 1500, label: '提前 1.5 秒'),
          ],
          onChanged: _saving
              ? null
              : (value) => apply(
                  () => ref
                      .read(statusBarLyricsLeadProvider.notifier)
                      .adjust(value),
                ),
        ),
      ],
      const SizedBox(height: 28),
    ];
    if (widget.inline) {
      return Column(
        key: const ValueKey('desktop-playback-preferences'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [...fields, const PlaybackBufferControls()],
      );
    }
    return PlatformPageFrame(
      settingsPage: true,
      title: '播放设置',
      child: BetaGlassScrollBody.slivers(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 32),
        slivers: [
          SliverList.list(children: fields),
          const PlaybackBufferControls(sliver: true),
        ],
      ),
    );
  }
}

/// Playback preferences share one downward-opening glass selector.
class _PlaybackChoice<T extends Object> extends StatefulWidget {
  const _PlaybackChoice({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.platformSelector = false,
    this.showAllOptions = false,
  });

  final String label;
  final T value;
  final List<({T value, String label})> options;
  final ValueChanged<T>? onChanged;
  final bool platformSelector, showAllOptions;

  @override
  State<_PlaybackChoice<T>> createState() => _PlaybackChoiceState<T>();
}

class _PlaybackChoiceState<T extends Object> extends State<_PlaybackChoice<T>> {
  bool _opening = false;

  Future<void> _openMenu(BuildContext trigger, T selected) async {
    if (_opening || widget.onChanged == null) return;
    _opening = true;
    try {
      final options = widget.options;
      final label = '关闭${widget.label}选项';
      Widget entries(BuildContext menu) => SingleChildScrollView(
        primary: isWindowsDesktop ? false : null,
        child: Column(
          key: ValueKey('playback-choice-menu-${widget.label}'),
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final option in options)
              ListTile(
                dense: widget.showAllOptions,
                selected: option.value == selected,
                selectedColor: isWindowsDesktop
                    ? BetaAppearance.accent(Theme.of(menu).brightness)
                    : null,
                title: Text(option.label),
                trailing: option.value == selected
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.pop(menu, option.value),
              ),
          ],
        ),
      );
      final next = await (widget.showAllOptions
          ? showBetaPlatformSelector<T>(
              trigger: trigger,
              label: label,
              centerHorizontally: true,
              fillAvailableHeight: true,
              placement: BetaMenuPlacement.center,
              builder: entries,
            )
          : isWindowsDesktop
          ? showBetaAnchoredGlassMenu<T>(
              trigger: trigger,
              label: label,
              matchTriggerWidth: true,
              maxHeight: 336,
              builder: entries,
            )
          : widget.platformSelector
          ? showBetaPlatformSelector<T>(
              trigger: trigger,
              label: label,
              builder: entries,
            )
          : showBetaAnchoredGlassMenu<T>(
              trigger: trigger,
              label: label,
              builder: entries,
            ));
      if (mounted && next != null && next != widget.value) {
        widget.onChanged?.call(next);
      }
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    final label = widget.label;
    final onChanged = widget.onChanged;
    final selected = options.firstWhere(
      (option) => option.value == widget.value,
      orElse: () => options.first,
    );
    if (!DistributionChannel.isBeta) {
      return DropdownButtonFormField<T>(
        key: ValueKey((label, selected.value)),
        initialValue: selected.value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final option in options)
            DropdownMenuItem(value: option.value, child: Text(option.label)),
        ],
        onChanged: onChanged == null
            ? null
            : (next) {
                if (next != null && next != widget.value) onChanged(next);
              },
      );
    }
    final contents = Row(
      children: [
        Expanded(
          child: Text(
            selected.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 10),
        Icon(
          Icons.keyboard_arrow_down_rounded,
          size: isWindowsDesktop ? 19 : null,
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 7),
        Builder(
          builder: (anchorContext) {
            final key = ValueKey('playback-choice-$label');
            final onPressed = onChanged == null
                ? null
                : () => _openMenu(anchorContext, selected.value);
            if (isWindowsDesktop) {
              final theme = Theme.of(context);
              final colors = theme.colorScheme;
              final accent = BetaAppearance.accent(theme.brightness);
              final tint = Color.alphaBlend(
                accent.withValues(alpha: .07),
                colors.surfaceContainerHigh.withValues(alpha: .65),
              );
              return BetaPopoverAnchor(
                radius: 24,
                foreground: contents,
                surfaceTint: tint,
                child: Semantics(
                  label: label,
                  child: TextButton(
                    key: key,
                    onPressed: onPressed,
                    style: TextButton.styleFrom(
                      foregroundColor: accent,
                      backgroundColor: tint,
                      disabledBackgroundColor: colors.surfaceContainer,
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: const StadiumBorder(),
                    ),
                    child: contents,
                  ),
                ),
              );
            }
            return BetaGlassButton(
              key: key,
              label: '$label，${selected.label}',
              accent: true,
              onPressed: onPressed,
              child: contents,
            );
          },
        ),
      ],
    );
  }
}
