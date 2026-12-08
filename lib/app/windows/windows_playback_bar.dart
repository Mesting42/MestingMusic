import 'dart:math' as math;
import '../../features/music_platform/netease/together/netease_together_controller.dart';
import '../../features/music_platform/netease/together/desktop_netease_together_room.dart';
import '../../features/music_platform/netease/together/together_room_members.dart';
import '../../features/kugou_together/kugou_friend_listen_controller.dart';
import '../../features/music_platform/presentation/platform_avatar.dart';
import '../../features/player/presentation/ip_progress_decoration.dart';
import '../../features/player/presentation/nailong_progress.dart';
import '../../features/player/presentation/shinchan_progress_walker.dart';
import '../../features/themes/music_theme_preset.dart';
import '../../features/themes/theme_controller.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/audio/media_volume_controller.dart';
import '../../core/audio/playback_mode.dart';
import '../../core/audio/playback_providers.dart';
import '../../shared/utils/duration_format.dart';
import '../../shared/widgets/track_artwork.dart';
import '../../shared/widgets/track_loading_rail.dart';
import '../../shared/widgets/music_notice.dart';
import '../../shared/models/track.dart';
import '../../features/music_platform/domain/platform_session.dart';
import '../../features/music_platform/guest_platform.dart';
import '../../features/music_platform/music_platform_providers.dart';
import '../../features/music_platform/presentation/platform_app_icon.dart';
import '../../features/music_platform/presentation/platform_feedback.dart';
import '../../features/music_platform/presentation/song_actions_sheet.dart';
import '../../features/themes/desktop_music_typography.dart';
import 'desktop_glass.dart';
import 'windows_qishui_colors.dart';

/// The floating transport leaves the artwork and timeline in one track group.
class WindowsPlaybackBar extends ConsumerWidget {
  const WindowsPlaybackBar({
    required this.lyricsSelected,
    required this.queueSelected,
    required this.onLyrics,
    required this.onQueue,
    this.sampleBackdrop = false,
    super.key,
  });

  static const height = 68.0;
  static const bottomMargin = 8.0;

  static double heightOf(BuildContext context) =>
      height +
      2 * (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0.0, 22.0);

  final bool lyricsSelected;
  final bool queueSelected;
  final VoidCallback onLyrics;
  final VoidCallback onQueue;
  final bool sampleBackdrop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider);
    final hasTrack = ref.watch(
      currentMediaItemProvider.select((item) => item.value != null),
    );
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final accent = theme.colorScheme.primary;
    final platform =
        ref.watch(
          platformAccountProvider.select((account) => account.value?.platform),
        ) ??
        ref.watch(activeGuestPlatformProvider) ??
        MusicPlatform.kugou;
    final dark = theme.brightness == Brightness.dark;
    final qishui = platform == MusicPlatform.qishui;
    final platformInk = qishui
        ? qishuiWindowsColors(theme.brightness).accent
        : desktopPlatformControlColor(platform, darkBackdrop: dark);
    // Mode and more actions use the platform color. The two inspectors each
    // reflect their own selection state and share the neutral default ink.
    final inspectorInk = qishui && dark ? Colors.white : ink;
    final dockHeight = heightOf(context);
    return DesktopGlass.playbackDock(
      radius: dockHeight / 2,
      sampleBackdrop: sampleBackdrop,
      child: SizedBox(
        height: dockHeight,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final compact = bounds.maxWidth < 540;
            final groupGap = compact ? 6.0 : 9.0;
            final actionSlot = compact ? 31.0 : 36.0;
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 9),
              child: Row(
                children: [
                  WindowsTransport(
                    ink: ink,
                    accent: platformInk,
                    compact: compact,
                    dock: true,
                  ),
                  SizedBox(width: groupGap),
                  Expanded(
                    child: _DockTrack(
                      track: track,
                      ink: ink,
                      compact: compact,
                      onOpen: hasTrack ? () => context.push('/player') : null,
                    ),
                  ),
                  SizedBox(width: groupGap),
                  _control(
                    CupertinoIcons.ellipsis,
                    '更多歌曲操作',
                    platform == MusicPlatform.netease ? ink : platformInk,
                    hasTrack
                        ? () => showSongActions(context, ref, track)
                        : null,
                    dockWidth: compact ? 28 : 26,
                    dockIconSize: 17,
                  ),
                  SizedBox(width: groupGap),
                  _DockTools(
                    slot: actionSlot,
                    ink: ink,
                    lyricsInk: lyricsSelected ? platformInk : inspectorInk,
                    queueInk: queueSelected
                        ? (qishui ? platformInk : accent)
                        : inspectorInk,
                    onLyrics: onLyrics,
                    onQueue: onQueue,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The seek rail spans the cover and metadata and stops before the action group.
class _DockTrack extends StatelessWidget {
  const _DockTrack({
    required this.track,
    required this.ink,
    required this.compact,
    required this.onOpen,
  });

  final Track track;
  final Color ink;
  final bool compact;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    // Typography still distinguishes the artist from the title when cover
    // details show through the clearer material.
    final artistInk = ink.withValues(alpha: .95);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: compact ? 5 : 9,
            children: [
              _DockArtwork(track: track, compact: compact, onOpen: onOpen),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
                  onTap: onOpen,
                  child: Transform.translate(
                    offset: const Offset(0, -3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 1,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: DesktopMusicTypography.dockTitle.copyWith(
                            color: ink,
                          ),
                        ),
                        if (!compact)
                          _DockTrackSubtitle(
                            artist: track.artist,
                            color: artistInk,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          WindowsSeekBar(ink: ink, compact: true),
        ],
      ),
    );
  }
}

/// Only the second metadata line changes for a joined KuGou room.
class _DockTrackSubtitle extends ConsumerWidget {
  const _DockTrackSubtitle({required this.artist, required this.color});
  final String artist;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final room = ref.watch(kugouFriendListenControllerProvider);
    final style = DesktopMusicTypography.metadata.copyWith(color: color);
    final fallback = Text(
      artist,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (room == null) return fallback;
    return ListenableBuilder(
      listenable: room,
      child: fallback,
      builder: (context, child) {
        final peer = room.peer;
        if (peer == null || room.room == null) return child!;
        return Row(
          key: const ValueKey('dock-kugou-together-status'),
          spacing: 5,
          children: [
            SizedBox(
              width: 26,
              height: 15,
              child: Stack(
                children: [
                  PlatformAvatar(
                    url: room.repository.owner.avatarUrl,
                    size: 15,
                  ),
                  Positioned(
                    right: 0,
                    child: PlatformAvatar(url: peer.avatar, size: 15),
                  ),
                ],
              ),
            ),
            Flexible(
              child: Text(
                '2 人正在一起听',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Room presence redraws the artwork slot independently of playback controls.
class _DockArtwork extends ConsumerWidget {
  const _DockArtwork({
    required this.track,
    required this.compact,
    required this.onOpen,
  });
  final Track track;
  final bool compact;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final room = ref.watch(neteaseTogetherControllerProvider);
    final cover = compact
        ? const SizedBox.shrink()
        : InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onOpen,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: TrackArtwork(track: track, width: 38, height: 38),
            ),
          );
    if (room == null) return cover;
    return ListenableBuilder(
      listenable: room,
      child: cover,
      builder: (context, cover) {
        final friend = room.active ? room.peers.firstOrNull : null;
        if (friend == null) return cover!;
        final self =
            room.members
                .where((member) => member.id == room.self.id)
                .firstOrNull ??
            room.self;
        return Tooltip(
          message: '打开一起听房间',
          child: InkWell(
            key: const ValueKey('dock-together-room'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => showDesktopNeteaseTogetherRoom(context, ref),
            child: SizedBox(
              width: compact ? 47 : 57,
              height: 40,
              child: Center(
                child: TogetherAvatarPair(
                  self: self,
                  peer: friend,
                  size: compact ? 28 : 35,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

Widget _control(
  IconData icon,
  String label,
  Color ink,
  VoidCallback? onPressed, {
  bool prominent = false,
  bool compact = false,
  bool large = false,
  double? dockWidth,
  double dockIconSize = 19,
  bool emphasizedGlyph = false,
  FocusNode? focusNode,
  Key? key,
}) => IconButton(
  key: key,
  focusNode: focusNode,
  tooltip: label,
  onPressed: onPressed,
  style:
      IconButton.styleFrom(
        foregroundColor: ink,
        overlayColor: Colors.transparent,
        minimumSize: Size.square(
          dockWidth == null
              ? (prominent ? (large ? 50 : 40) : (compact ? 30 : 36))
              : 0,
        ),
        fixedSize: dockWidth == null ? null : Size(dockWidth, 36),
        maximumSize: dockWidth == null ? null : Size(dockWidth, 36),
        visualDensity: dockWidth == null ? null : VisualDensity.standard,
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: Colors.transparent,
      ).copyWith(
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return ink.withValues(alpha: .3);
          }
          if (states.contains(WidgetState.pressed)) {
            return ink.withValues(alpha: .65);
          }
          return ink;
        }),
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? BorderSide(color: ink.withValues(alpha: .45))
              : BorderSide.none,
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
      ),
  icon: Transform.translate(
    // Center the asymmetric play triangle without moving its hit target.
    offset: icon == CupertinoIcons.play_fill
        ? const Offset(1.5, 0)
        : Offset.zero,
    child: Icon(
      icon,
      shadows: emphasizedGlyph
          ? [Shadow(color: ink.withValues(alpha: .7), blurRadius: 1.2)]
          : null,
      size: dockWidth != null
          ? dockIconSize
          : (prominent ? (large ? 32 : 25) : (large ? 23 : 19)),
    ),
  ),
);

/// Layout shared with rooms that use their own synchronized transport.
typedef DesktopRoomTransport = ({
  PlaybackMode mode,
  VoidCallback? previous,
  VoidCallback? toggle,
  VoidCallback? next,
  VoidCallback? shuffle,
  VoidCallback? repeat,
});

/// Shared controls keep the expanded player and dock on the same audio state.
class WindowsTransport extends ConsumerWidget {
  const WindowsTransport({
    required this.ink,
    required this.accent,
    this.compact = false,
    this.large = false,
    this.dock = false,
    this.room,
    super.key,
  });

  final Color ink;
  final Color accent;
  final bool compact;
  final bool large;
  final bool dock;
  final DesktopRoomTransport? room;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasTrack = ref.watch(
      currentMediaItemProvider.select((item) => item.value != null),
    );
    final playing = ref.watch(
      playbackStateProvider.select((state) => state.value?.playing ?? false),
    );
    final handler = ref.read(audioHandlerProvider);
    final controls = room;
    final order = controls == null
        ? ref.watch(playbackOrderProvider).value ?? const PlaybackOrder()
        : PlaybackOrder.fromLegacy(controls.mode);
    final mode = order.legacy;
    IconData modeGlyph(PlaybackMode mode) => switch (mode) {
      PlaybackMode.single => CupertinoIcons.repeat_1,
      PlaybackMode.random => CupertinoIcons.shuffle,
      _ => CupertinoIcons.repeat,
    };
    Future<void> togglePlayback() async {
      try {
        await handler.togglePlayPause();
      } catch (error) {
        if (context.mounted) showPlatformFailure(context, error);
      }
    }

    Future<void> selectNextMode() async {
      final next = handler.playbackOrder.legacy.next;
      try {
        await handler.setPlaybackMode(next);
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: modeGlyph(next),
            iconColor: accent,
            title: next.label,
            message: '',
          );
        }
      } catch (error) {
        if (context.mounted) showPlatformFailure(context, error);
      }
    }

    return Row(
      mainAxisSize: large ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: large
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.start,
      children: [
        if (!dock && !compact)
          _control(
            CupertinoIcons.shuffle,
            order.shuffle ? '关闭随机播放' : '开启随机播放',
            order.shuffle ? accent : ink.withValues(alpha: .65),
            controls == null
                ? () => handler.setShuffleEnabled(!order.shuffle)
                : controls.shuffle,
            large: large,
            dockWidth: dock ? 28 : null,
            dockIconSize: 16,
          ),
        _control(
          CupertinoIcons.backward_fill,
          '上一首',
          ink,
          controls == null
              ? (hasTrack ? handler.skipToPrevious : null)
              : controls.previous,
          compact: compact,
          large: large,
          dockWidth: dock ? 28 : null,
          dockIconSize: 22,
        ),
        _control(
          playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
          playing ? '暂停' : '播放',
          ink,
          controls == null
              ? (hasTrack ? togglePlayback : null)
              : controls.toggle,
          prominent: true,
          large: large,
          dockWidth: dock ? 36 : null,
          dockIconSize: 23,
        ),
        _control(
          CupertinoIcons.forward_fill,
          '下一首',
          ink,
          controls == null
              ? (hasTrack ? handler.skipToNext : null)
              : controls.next,
          compact: compact,
          large: large,
          dockWidth: dock ? 28 : null,
          dockIconSize: 22,
        ),
        if (dock)
          _control(
            modeGlyph(mode),
            '播放模式 · ${mode.label}',
            accent,
            selectNextMode,
            dockWidth: 28,
            dockIconSize: 17,
          )
        else if (!compact)
          _control(
            order.repeat == PlaybackRepeat.one
                ? CupertinoIcons.repeat_1
                : CupertinoIcons.repeat,
            '播放循环 · ${order.repeat.label}',
            order.repeat == PlaybackRepeat.off
                ? ink.withValues(alpha: .65)
                : accent,
            controls == null ? handler.cycleRepeat : controls.repeat,
            large: large,
            dockWidth: dock ? 28 : null,
            dockIconSize: 16,
          ),
      ],
    );
  }
}

class WindowsSeekBar extends ConsumerStatefulWidget {
  const WindowsSeekBar({
    required this.ink,
    this.compact = false,
    this.smallThumb = false,
    super.key,
  });
  final Color ink;
  final bool compact, smallThumb;

  @override
  ConsumerState<WindowsSeekBar> createState() => _DesktopSeekBarState();
}

class _DesktopSeekBarState extends ConsumerState<WindowsSeekBar> {
  double? _preview;
  String? _dragTrack;

  @override
  Widget build(BuildContext context) {
    final trackId = ref.watch(
      currentMediaItemProvider.select((s) => s.value?.id),
    );
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final measured = ref.watch(durationProvider).value;
    final catalog = ref.watch(
      currentTrackProvider.select((track) => track.duration),
    );
    final duration = measured != null && measured > Duration.zero
        ? measured
        : catalog;
    final seekable = trackId != null && duration > Duration.zero;
    final maximum = seekable ? duration.inMilliseconds.toDouble() : 1.0;
    final progress =
        ((_dragTrack == trackId ? _preview : null) ??
                position.inMilliseconds.toDouble())
            .clamp(0.0, maximum);
    final labelStyle = DesktopMusicTypography.duration.copyWith(
      color: widget.ink.withValues(alpha: .75),
    );
    void seek(double value) => unawaited(
      ref
          .read(audioHandlerProvider)
          .seek(Duration(milliseconds: value.round())),
    );
    final theme = ref.watch(effectiveMusicThemeProvider);
    final outfit = ref.watch(themeVisualSettingsProvider);
    final rail = decorationIp(outfit.progressStyle, theme);
    // The compact dock uses the selected rail without a companion. The full
    // player reserves a separate lane for characters and their motion.
    final character = widget.compact
        ? MusicThemeIp.classic
        : decorationIp(outfit.progressCharacter, theme);
    final decorated =
        !widget.smallThumb &&
        (rail != MusicThemeIp.classic || character != MusicThemeIp.classic);
    final seekControl = Slider(
      padding: widget.compact
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 5),
      value: progress,
      max: maximum,
      semanticFormatterCallback: (value) => '${(value / 1000).round()} 秒',
      onChangeStart: seekable
          ? (_) => setState(() => _dragTrack = trackId)
          : null,
      onChanged: seekable
          ? (value) {
              // Keyboard and accessibility changes do not initiate a drag.
              if (_dragTrack == null) {
                seek(value);
              } else {
                setState(() => _preview = value);
              }
            }
          : null,
      onChangeEnd: seekable
          ? (value) {
              final sameTrack = _dragTrack == trackId;
              setState(() {
                _preview = null;
                _dragTrack = null;
              });
              if (sameTrack) seek(value);
            }
          : null,
    );
    final slider = SizedBox(
      height: widget.compact ? 20 : (decorated ? 48 : 28),
      child: Stack(
        fit: StackFit.expand,
        alignment: Alignment.center,
        children: [
          decorated
              ? _DesktopProgressOutfit(
                  rail: rail,
                  character: character,
                  presetId: theme.id,
                  trackId: trackId,
                  position: Duration(milliseconds: progress.round()),
                  fraction: progress / maximum,
                  ink: widget.ink,
                  compact: widget.compact,
                  child: seekControl,
                )
              : DesktopLineSlider(
                  ink: widget.ink,
                  dragging: _dragTrack == trackId && _dragTrack != null,
                  compact: widget.compact,
                  smallThumb: widget.smallThumb,
                  child: seekControl,
                ),
          Align(
            alignment: Alignment.center,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: widget.compact ? 2 : 7),
              child: TrackLoadingRail(color: widget.ink),
            ),
          ),
        ],
      ),
    );
    if (widget.compact) return Semantics(label: '播放进度', child: slider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(label: '播放进度', child: slider),
        if (seekable)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDuration(Duration(milliseconds: progress.round())),
                style: labelStyle,
              ),
              Text(
                '−${formatDuration(Duration(milliseconds: (maximum - progress).round()))}',
                style: labelStyle,
              ),
            ],
          ),
      ],
    );
  }
}

/// Paint the selected rail and companion around the existing accessible slider.
class _DesktopProgressOutfit extends ConsumerWidget {
  const _DesktopProgressOutfit({
    required this.rail,
    required this.character,
    required this.presetId,
    required this.trackId,
    required this.position,
    required this.fraction,
    required this.ink,
    required this.compact,
    required this.child,
  });

  final MusicThemeIp rail, character;
  final String presetId;
  final String? trackId;
  final Duration position;
  final double fraction;
  final Color ink;
  final bool compact;
  final Slider child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(
      playbackStateProvider.select((state) => state.value?.playing ?? false),
    );
    final railHeight = rail == MusicThemeIp.classic
        ? 3.0
        : (compact ? 4.0 : ipProgressTrackHeight);
    return LayoutBuilder(
      builder: (context, bounds) {
        final isShinchan = character == MusicThemeIp.shinchan;
        final sourceSize = progressCompanionSize(character, shinchanWidth: 56);
        final standing =
            character == MusicThemeIp.shinchan ||
            character == MusicThemeIp.nailong ||
            character == MusicThemeIp.tomJerry;
        // The decorated rail sits low inside the existing dock. In the player,
        // the taller seek area reserves an entire lane below the quality row.
        final trackCenter = standing
            ? bounds.maxHeight - (compact ? 7.0 : 9.0)
            : bounds.maxHeight / 2;
        final maxBodyHeight = compact ? 21.0 : trackCenter - railHeight / 2;
        final baseScale = compact ? .76 : 1.35;
        final scale = standing
            ? math.min(baseScale, maxBodyHeight / sourceSize.height)
            : (compact ? .58 : .85);
        final size = sourceSize * scale;
        final padding = compact ? 0.0 : 5.0;
        final available = (bounds.maxWidth - 2 * padding).clamp(
          0.0,
          bounds.maxWidth,
        );
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: trackCenter - bounds.maxHeight / 2,
              height: bounds.maxHeight,
              child: IpProgressSliderTheme(
                ip: rail,
                playing: playing,
                data: SliderTheme.of(context).copyWith(
                  trackHeight: railHeight,
                  trackShape: rail == MusicThemeIp.classic
                      ? const RoundedRectSliderTrackShape()
                      : IpProgressTrackShape(ip: rail),
                  activeTrackColor: rail == MusicThemeIp.classic
                      ? ink
                      : progressTrackColorForIp(rail),
                  inactiveTrackColor: ink.withValues(alpha: .24),
                  thumbShape: SliderComponentShape.noThumb,
                  overlayShape: SliderComponentShape.noOverlay,
                  showValueIndicator: ShowValueIndicator.never,
                ),
                child: child,
              ),
            ),
            if (trackId != null &&
                character != MusicThemeIp.classic &&
                bounds.maxWidth >= size.width)
              Positioned(
                left:
                    (padding +
                            progressCompanionLeft(
                              progress: fraction,
                              availableWidth: available,
                              companionWidth: size.width,
                              ip: character,
                            ))
                        .clamp(0.0, bounds.maxWidth - size.width),
                top: progressCompanionTop(
                  character,
                  trackCenterY: trackCenter,
                  trackHeight: railHeight,
                  companionSize: size,
                ),
                width: size.width,
                height: size.height,
                child: IgnorePointer(
                  child: FittedBox(
                    fit: BoxFit.contain,
                    child: isShinchan
                        ? ShinchanProgressWalker(
                            presetId: presetId,
                            playing: playing,
                            width: 56,
                          )
                        : IpProgressCompanion(
                            ip: character,
                            trackId: trackId!,
                            position: position,
                            playing: playing,
                            shinchanWidth: 56,
                          ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Keep Flutter's slider hit area, arrow keys, and semantics. On desktop only
/// the thickness of the rail changes with interaction.
class DesktopLineSlider extends StatefulWidget {
  const DesktopLineSlider({
    required this.child,
    this.ink,
    this.dragging = false,
    this.compact = false,
    this.smallThumb = false,
    this.activeInk,
    super.key,
  });

  final Slider child;
  final Color? ink, activeInk;
  final bool dragging, compact, smallThumb;

  @override
  State<DesktopLineSlider> createState() => _DesktopLineSliderState();
}

class _DesktopLineSliderState extends State<DesktopLineSlider> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final ink = widget.ink ?? Theme.of(context).colorScheme.onSurface;
    final active =
        widget.child.onChanged != null &&
        (_hovered || _focused || _pressed || widget.dragging);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (value) => setState(() => _focused = value),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Listener(
          onPointerDown: (_) => setState(() => _pressed = true),
          onPointerUp: (_) => setState(() => _pressed = false),
          onPointerCancel: (_) => setState(() => _pressed = false),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: active ? 5 : (widget.compact ? 2 : 3)),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 130),
            curve: Curves.easeOutCubic,
            child: widget.child,
            builder: (context, thickness, child) => SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: thickness,
                trackShape: const RoundedRectSliderTrackShape(),
                activeTrackColor:
                    widget.activeInk ??
                    ink.withValues(alpha: active ? .96 : .82),
                inactiveTrackColor: ink.withValues(alpha: .24),
                disabledInactiveTrackColor: ink.withValues(alpha: .14),
                thumbColor: ink,
                thumbShape: widget.smallThumb
                    ? const RoundSliderThumbShape(
                        enabledThumbRadius: 3.5,
                        disabledThumbRadius: 2.5,
                        elevation: 0,
                        pressedElevation: 0,
                      )
                    : SliderComponentShape.noThumb,
                overlayShape: SliderComponentShape.noOverlay,
                tickMarkShape: SliderTickMarkShape.noTickMark,
                showValueIndicator: ShowValueIndicator.never,
              ),
              child: child!,
            ),
          ),
        ),
      ),
    );
  }
}

IconData _volumeGlyph(double volume) => switch (volume) {
  <= .001 => CupertinoIcons.speaker_slash_fill,
  < .35 => CupertinoIcons.speaker_1_fill,
  < .70 => CupertinoIcons.speaker_2_fill,
  _ => CupertinoIcons.speaker_3_fill,
};

/// Expanding in place preserves the dock footprint. Lyrics and queue return
/// when the pointer leaves or the user dismisses the volume rail with Escape.
class _DockTools extends ConsumerStatefulWidget {
  const _DockTools({
    required this.slot,
    required this.ink,
    required this.lyricsInk,
    required this.queueInk,
    required this.onLyrics,
    required this.onQueue,
  });

  final double slot;
  final Color ink, lyricsInk, queueInk;
  final VoidCallback onLyrics, onQueue;

  @override
  ConsumerState<_DockTools> createState() => _DockToolsState();
}

class _DockToolsState extends ConsumerState<_DockTools> {
  bool _expanded = false;
  final _volumeFocus = FocusNode(debugLabel: 'Windows dock volume');

  @override
  void dispose() {
    _volumeFocus.dispose();
    super.dispose();
  }

  void _collapse() {
    if (_expanded) setState(() => _expanded = false);
  }

  @override
  Widget build(BuildContext context) {
    final level = ref.watch(
      mediaVolumeProvider.select((volume) => volume.value),
    );
    final controller = ref.read(mediaVolumeProvider.notifier);
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (!_expanded ||
            event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.escape) {
          return KeyEventResult.ignored;
        }
        _collapse();
        return KeyEventResult.handled;
      },
      child: MouseRegion(
        onExit: (_) => _collapse(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 1,
          children: [
            if (_expanded)
              SizedBox(
                width: widget.slot * 2 + 1,
                child: _VolumeSlider(ink: widget.ink),
              )
            else ...[
              _control(
                CupertinoIcons.quote_bubble,
                '歌词',
                widget.lyricsInk,
                widget.onLyrics,
                dockWidth: widget.slot,
                dockIconSize: 21,
                emphasizedGlyph: true,
              ),
              _control(
                CupertinoIcons.list_bullet,
                '播放列表',
                widget.queueInk,
                widget.onQueue,
                dockWidth: widget.slot,
                dockIconSize: 21,
                emphasizedGlyph: true,
              ),
            ],
            _control(
              _volumeGlyph(level),
              !_expanded
                  ? '音量'
                  : level <= .001
                  ? '取消静音'
                  : '静音',
              widget.ink,
              () {
                if (_expanded) {
                  unawaited(controller.toggleMuted());
                } else {
                  setState(() => _expanded = true);
                  _volumeFocus.requestFocus();
                }
              },
              dockWidth: widget.slot,
              dockIconSize: 22,
              emphasizedGlyph: true,
              focusNode: _volumeFocus,
              key: const ValueKey('windows-dock-volume'),
            ),
          ],
        ),
      ),
    );
  }
}

class WindowsVolumeControl extends ConsumerWidget {
  const WindowsVolumeControl({
    this.compact = false,
    this.ink,
    this.speakerOffset = Offset.zero,
    super.key,
  });
  final bool compact;
  final Color? ink;
  final Offset speakerOffset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(
      mediaVolumeProvider.select((volume) => volume.value),
    );
    final icon = _volumeGlyph(level);
    if (compact) {
      return MenuAnchor(
        menuChildren: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: SizedBox(width: 170, child: WindowsVolumeControl()),
          ),
        ],
        builder: (context, menu, child) {
          void toggle() => menu.isOpen ? menu.close() : menu.open();
          return IconButton(
            tooltip: '音量',
            visualDensity: VisualDensity.compact,
            onPressed: toggle,
            icon: Icon(icon, size: 19, color: ink),
          );
        },
      );
    }
    return Row(
      children: [
        Expanded(child: _VolumeSlider(ink: ink)),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Transform.translate(
            offset: speakerOffset,
            child: Icon(icon, size: 19, color: ink),
          ),
        ),
      ],
    );
  }
}

class _VolumeSlider extends ConsumerWidget {
  const _VolumeSlider({this.ink});
  final Color? ink;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final volume = ref.watch(mediaVolumeProvider);
    return Semantics(
      label: '应用音量',
      child: DesktopLineSlider(
        ink: ink,
        child: Slider(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          value: volume.value,
          onChanged: volume.available
              ? ref.read(mediaVolumeProvider.notifier).setVolume
              : null,
          semanticFormatterCallback: (value) => '${(value * 100).round()}%',
        ),
      ),
    );
  }
}
