import '../../audiobooks/audiobook_models.dart';
import '../../../shared/widgets/music_glass_inputs.dart';
import '../../themes/theme_pack/theme_pack.dart';
import 'player_toolbar_glyphs.dart';
import 'player_output_dialog.dart';
import '../../music_platform/presentation/platform_quality_button.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../../shared/widgets/player_comment_glyph.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/audio/media_volume_controller.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../core/audio/playback_scrub_controller.dart';
import '../../../core/haptics/app_haptics.dart';
import '../../../shared/utils/duration_format.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../auth/presentation/beta_login_navigation.dart';
import '../../music_platform/presentation/platform_comments_page.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import '../../../core/audio/audio_output_controller.dart';
import '../../player/presentation/ip_progress_decoration.dart';
import '../../player/player_visual_style.dart';
import '../../player/presentation/nailong_progress.dart';
import '../../player/presentation/shinchan_progress_walker.dart';
import '../../queue/presentation/queue_page.dart';
import '../../themes/theme_controller.dart';
import '../../themes/music_theme_preset.dart';
import '../../themes/music_typography.dart';

/// CONTRACT: Apple Music transport from the user's pinned reference. All five
/// Beta styles share this exact component: progress, naked white glyphs, system
/// media volume, then lyrics / audio output / current queue. IP rail and character
/// preferences are independent decoration, never an alternate control layout.
class ApplePlayerControls extends ConsumerStatefulWidget {
  const ApplePlayerControls({
    this.lyricsActive = false,
    this.queueActive = false,
    this.onToggleLyrics,
    this.onToggleQueue,
    this.landscape = false,
    super.key,
  });
  final bool lyricsActive, queueActive;
  final VoidCallback? onToggleLyrics, onToggleQueue;
  final bool landscape;
  @override
  ConsumerState<ApplePlayerControls> createState() =>
      _ApplePlayerControlsState();
}

class _ApplePlayerControlsState extends ConsumerState<ApplePlayerControls> {
  final _scrub = PlaybackScrubController();
  double? _volumeDrag;
  String? _trackId;

  @override
  void initState() {
    super.initState();
    _scrub.addListener(_scrubChanged);
  }

  void _scrubChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _scrub.dispose();
    super.dispose();
  }

  Future<void> _act(Future<void> Function() operation) async {
    try {
      await operation();
    } catch (error) {
      if (mounted) showPlatformFailure(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(currentTrackProvider);
    if (_trackId != track.id) {
      _trackId = track.id;
      _scrub.reset(notify: false);
    }
    final handler = ref.watch(audioHandlerProvider);
    final playback = ref.watch(playbackStateProvider).value;
    final playing = playback?.playing ?? false;
    final busy = playback?.processingState == AudioProcessingState.loading;
    final measuredPosition = ref.watch(positionProvider).value;
    final measuredDuration = ref.watch(durationProvider).value;
    ref.listen(positionProvider, (_, next) => _scrub.observe(next.value));
    // Cold restoration deliberately defers the URL and decoder until Play.
    // Idle is therefore a valid paused session with a real resume position.
    final position = measuredPosition ?? handler.currentPosition;
    final duration =
        measuredDuration != null && measuredDuration > Duration.zero
        ? measuredDuration
        : track.duration;
    final maximum = duration.inMilliseconds.toDouble().clamp(
      1.0,
      double.infinity,
    );
    final value =
        (_scrub.previewMilliseconds ?? position.inMilliseconds.toDouble())
            .clamp(0.0, maximum);
    final visual = ref.watch(themeVisualSettingsProvider);
    final preset = ref.watch(effectiveMusicThemeProvider);
    final bikini = hasBikiniTheme(context);
    final milkTea =
        !bikini &&
        ref.watch(playerVisualStyleProvider) == PlayerVisualStyle.milkTea &&
        !widget.lyricsActive &&
        !widget.queueActive;
    final colors = Theme.of(context).colorScheme;
    final lightSand =
        (bikini || milkTea) && colors.brightness == Brightness.light;
    final ink = lightSand ? colors.onSurface : Colors.white;
    final subtle = milkTea
        ? const Color(0xFF517279)
        : lightSand
        ? const Color(0xFF5F5949)
        : Colors.white60;
    final inactive = milkTea
        ? const Color(0x99FFFFFF)
        : lightSand
        ? const Color(0xFFD6C5A2)
        : Colors.white24;
    // Apply the pack's rail locally. The saved rail and character are still
    // read when the listener leaves the pack.
    final railIp = milkTea
        ? MusicThemeIp.milkTea
        : bikini
        ? MusicThemeIp.classic
        : decorationIp(visual.progressStyle, preset);
    final characterIp = milkTea
        ? MusicThemeIp.milkTea
        : bikini
        ? MusicThemeIp.classic
        : decorationIp(visual.progressCharacter, preset);
    final classic = railIp == MusicThemeIp.classic;
    final railHeight = classic ? 5.0 : ipProgressTrackHeight;
    final sliderHeight = widget.landscape ? 32.0 : 42.0;
    // Reserve the sprite's real overflow before the panel's viewport clips it.
    final companionSize = progressCompanionSize(characterIp);
    final companionTop = progressCompanionTop(
      characterIp,
      trackCenterY: sliderHeight / 2,
      trackHeight: railHeight,
      companionSize: companionSize,
    );
    final companionInset = companionTop < 0 ? -companionTop : 0.0;
    final sideInset = (companionSize.width / 2).clamp(
      widget.landscape ? 4.0 : 26.0,
      double.infinity,
    );
    final volume = ref.watch(mediaVolumeProvider);
    final output = widget.onToggleLyrics != null
        ? ref.watch(audioOutputProvider)
        : const AudioOutput();
    final order =
        ref.watch(playbackOrderProvider).value ?? handler.playbackOrder;
    return Padding(
      key: const ValueKey('apple-player-controls'),
      // Reserve real layout space above the thumb. Shrinking artwork alone
      // cannot stop a negative-positioned companion from covering artist text.
      padding: EdgeInsets.fromLTRB(
        sideInset,
        widget.landscape
            ? companionInset
            : characterIp == MusicThemeIp.classic
            ? 0
            : companionInset.clamp(18.0, double.infinity),
        sideInset,
        widget.landscape ? 0 : 8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: sliderHeight,
            child: LayoutBuilder(
              builder: (context, box) {
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: IpProgressSliderTheme(
                        ip: railIp,
                        playing: playing,
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: railHeight,
                          trackShape: classic
                              ? const RoundedRectSliderTrackShape()
                              : IpProgressTrackShape(ip: railIp),
                          activeTrackColor: bikini
                              ? const Color(0xFFDA9E0B)
                              : classic
                              ? const Color(0xD9FFFFFF)
                              : progressTrackColorForIp(railIp),
                          inactiveTrackColor: inactive,
                          thumbColor: bikini
                              ? const Color(0xFFFFD650)
                              : Colors.white,
                          // Beta's rail stays draggable and accessible without
                          // a painted thumb; IP companions retain their layout.
                          thumbShape: bikini
                              ? const RoundSliderThumbShape(
                                  enabledThumbRadius: 6,
                                  elevation: 1,
                                )
                              : widget.onToggleLyrics == null &&
                                    characterIp == MusicThemeIp.classic
                              ? RoundSliderThumbShape(
                                  enabledThumbRadius:
                                      _scrub.previewMilliseconds == null
                                      ? 2.5
                                      : 5,
                                )
                              : SliderComponentShape.noThumb,
                          overlayShape: SliderComponentShape.noOverlay,
                        ),
                        child: MergeSemantics(
                          key: const ValueKey('playback-seek-semantics'),
                          child: Semantics(
                            label: '播放进度',
                            // Character styles retain their custom track
                            // painter; the ordinary rail uses the glass scrubber.
                            child: MusicSlider(
                              absoluteScrub: true,
                              preserveCustomTrack:
                                  !classic ||
                                  bikini ||
                                  characterIp != MusicThemeIp.classic,
                              semanticFormatterCallback: (milliseconds) =>
                                  '${_spokenTime(Duration(milliseconds: milliseconds.round()))}，共${_spokenTime(duration)}',
                              key: const ValueKey('playback-seek-slider'),
                              padding: EdgeInsets.zero,
                              value: value,
                              max: maximum,
                              onChangeStart: duration > Duration.zero
                                  ? _scrub.begin
                                  : null,
                              onChanged: duration > Duration.zero
                                  ? _scrub.update
                                  : null,
                              onChangeEnd: duration > Duration.zero
                                  ? (v) async {
                                      appHaptic(context, AppHapticEvent.impact);
                                      await _act(
                                        () => _scrub.commit(
                                          v,
                                          handler.seek,
                                          confirmedPosition: () =>
                                              handler.currentPosition,
                                        ),
                                      );
                                    }
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (characterIp == MusicThemeIp.shinchan)
                      Positioned(
                        left: progressCompanionLeft(
                          ip: characterIp,
                          progress: value / maximum,
                          availableWidth: box.maxWidth,
                          companionWidth: 56,
                        ),
                        top: companionTop,
                        child: IgnorePointer(
                          child: ShinchanProgressWalker(
                            presetId: preset.id,
                            weather: visual.shinchanWeather,
                            width: 56,
                            playing: playing,
                          ),
                        ),
                      ),
                    if (characterIp != MusicThemeIp.classic &&
                        characterIp != MusicThemeIp.shinchan)
                      Positioned(
                        left: progressCompanionLeft(
                          ip: characterIp,
                          progress: value / maximum,
                          availableWidth: box.maxWidth,
                          companionWidth: progressCompanionSize(
                            characterIp,
                          ).width,
                        ),
                        top: companionTop,
                        child: IgnorePointer(
                          child: IpProgressCompanion(
                            trackId: track.id,
                            position: Duration(milliseconds: value.round()),
                            ip: characterIp,
                            playing: playing,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  formatDuration(Duration(milliseconds: value.round())),
                  key: const ValueKey('playback-elapsed-time'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: subtle,
                    fontSize: MusicTypography.smallCaptionSize,
                  ),
                ),
              ),
              if (widget.onToggleLyrics != null && track.id != 'empty_player')
                Flexible(
                  flex: 2,
                  child: Transform.translate(
                    offset: Offset(0, widget.landscape ? 0 : -7),
                    child: PlatformQualityButton(badge: true, ink: ink),
                  ),
                ),
              Expanded(
                child: Text(
                  '-${formatDuration(Duration(milliseconds: (maximum - value).round()))}',
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: subtle,
                    fontSize: MusicTypography.smallCaptionSize,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: widget.landscape ? 3 : 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _Transport(
                label: '上一首',
                milkTea: milkTea,
                icon: CupertinoIcons.backward_fill,
                size: widget.landscape ? 26 : 35,
                onPressed: () => _act(handler.skipToPrevious),
              ),
              SizedBox(
                width: 84,
                height: widget.landscape ? 48 : 74,
                child: busy
                    ? Center(child: CupertinoActivityIndicator(color: ink))
                    : _Transport(
                        milkTea: milkTea,
                        label: playing ? '暂停' : '播放',
                        icon: playing
                            ? CupertinoIcons.pause_fill
                            : CupertinoIcons.play_fill,
                        size: bikini || widget.landscape ? 30 : 49,
                        filled: bikini,
                        onPressed: () => _act(handler.togglePlayPause),
                      ),
              ),
              _Transport(
                label: '下一首',
                milkTea: milkTea,
                icon: CupertinoIcons.forward_fill,
                size: widget.landscape ? 26 : 35,
                onPressed: () => _act(handler.skipToNext),
              ),
            ],
          ),
          ...[
            SizedBox(height: widget.landscape ? 4 : 12),
            Row(
              children: [
                Icon(
                  CupertinoIcons.volume_down,
                  color: lightSand ? subtle : Colors.white54,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        activeTrackColor: subtle,
                        inactiveTrackColor: inactive,
                        disabledActiveTrackColor: inactive,
                        disabledInactiveTrackColor: lightSand
                            ? inactive.withValues(alpha: .55)
                            : Colors.white12,
                        thumbShape: SliderComponentShape.noThumb,
                        overlayShape: SliderComponentShape.noOverlay,
                      ),
                      child: MergeSemantics(
                        key: const ValueKey('media-volume-semantics'),
                        child: Semantics(
                          label: '系统媒体音量',
                          child: MusicSlider(
                            semanticFormatterCallback: (value) =>
                                '${(value * 100).round()}%',
                            key: const ValueKey('system-media-volume'),
                            padding: EdgeInsets.zero,
                            value: _volumeDrag ?? volume.value,
                            onChangeStart: volume.available
                                ? (v) => setState(() => _volumeDrag = v)
                                : null,
                            onChanged: volume.available
                                ? (v) {
                                    setState(() => _volumeDrag = v);
                                    ref
                                        .read(mediaVolumeProvider.notifier)
                                        .setVolume(v);
                                  }
                                : null,
                            onChangeEnd: volume.available
                                ? (v) async {
                                    await ref
                                        .read(mediaVolumeProvider.notifier)
                                        .setVolume(v);
                                    if (mounted) {
                                      setState(() => _volumeDrag = null);
                                    }
                                  }
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Icon(
                  CupertinoIcons.volume_up,
                  color: lightSand ? subtle : Colors.white54,
                  size: 22,
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _Transport(
                label: widget.landscape
                    ? '显示歌词'
                    : widget.onToggleLyrics != null
                    ? '显示或隐藏歌词'
                    : bookIdentity(track) != null
                    ? '听书评论'
                    : '歌曲评论',
                glyph: widget.onToggleLyrics != null
                    ? PlayerToolbarGlyph(
                        tool: PlayerToolbarTool.lyrics,
                        foreground: milkTea ? ink : null,
                        active: widget.lyricsActive,
                      )
                    : const PlayerCommentGlyph(),
                icon: CupertinoIcons.text_quote,
                size: 26,
                onPressed:
                    widget.onToggleLyrics ??
                    () async {
                      if (bookIdentity(track) == null &&
                          ref.read(platformAccountProvider).value == null) {
                        await openBetaLogin(context, redirect: '/player');
                        if (!context.mounted) return;
                      }
                      if (context.mounted) {
                        await openPlatformSongComments(context, ref, track);
                      }
                    },
              ),
              if (widget.onToggleLyrics == null)
                const PlatformQualityButton(inline: true)
              else
                _Transport(
                  label: '音频输出，${output.name}',
                  glyph: PlayerToolbarGlyph(
                    key: const ValueKey('player-output-glyph'),
                    tool: PlayerToolbarTool.output,
                    foreground: milkTea ? ink : null,
                    headphones: output.headphones,
                    local: output.local,
                  ),
                  icon: output.headphones
                      ? Icons.headphones_rounded
                      : Icons.airplay_rounded,
                  size: 25,
                  onPressed: () => showPlayerOutputDialog(context, ref),
                ),
              _Transport(
                label: '播放队列',
                value: order.label,
                glyph: widget.onToggleQueue != null
                    ? PlayerToolbarGlyph(
                        tool: PlayerToolbarTool.queue,
                        foreground: milkTea ? ink : null,
                        active: widget.queueActive,
                        order: order,
                      )
                    : null,
                icon: CupertinoIcons.list_bullet,
                size: 27,
                onPressed:
                    widget.onToggleQueue ??
                    () => showPlaybackQueueSheet(context),
              ),
            ],
          ),
          if (widget.onToggleLyrics != null)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 20),
              child: Center(
                child: Text(
                  output.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: subtle,
                    fontSize: MusicTypography.smallCaptionSize,
                    height: 1.3,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({
    required this.label,
    required this.icon,
    required this.size,
    required this.onPressed,
    this.glyph,
    this.value,
    this.filled = false,
    this.milkTea = false,
  });
  final String label;
  final IconData icon;
  final double size;
  final VoidCallback onPressed;
  final Widget? glyph;
  final String? value;
  final bool filled;
  final bool milkTea;
  // The optical center of the asymmetric play triangle is left of its
  // bounding-box center. Pause and the track controls stay unshifted.
  Widget _centerGlyph(Widget child) => icon == CupertinoIcons.play_fill
      ? Transform.translate(offset: const Offset(1.5, 0), child: child)
      : child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    value: value,
    child: Tooltip(
      message: label,
      child: CupertinoButton(
        padding: EdgeInsets.all(milkTea ? 0 : 8),
        minimumSize: const Size(48, 48),
        onPressed: () {
          appHaptic(context, AppHapticEvent.selection);
          onPressed();
        },
        child: milkTea
            ? Container(
                width: size > 40 ? 68 : 54,
                height: size > 40 ? 68 : 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xB8F1FFFF), Color(0x6079DDE5)],
                  ),
                  border: Border.all(
                    color: const Color(0xE6FFFFFF),
                    width: 1.2,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x2243B0BD),
                      blurRadius: 12,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: _centerGlyph(
                  Icon(
                    icon,
                    size: size > 40 ? 34 : 27,
                    color: const Color(0xFF172F4D),
                  ),
                ),
              )
            : filled
            ? DecoratedBox(
                decoration: const BoxDecoration(
                  color: Color(0xFFFFD650),
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: 58,
                  child: _centerGlyph(
                    Icon(icon, size: size, color: const Color(0xFF211A08)),
                  ),
                ),
              )
            : glyph ??
                  Icon(
                    icon,
                    size: size,
                    color:
                        hasBikiniTheme(context) &&
                            Theme.of(context).brightness == Brightness.light
                        ? Theme.of(context).colorScheme.onSurface
                        : Colors.white,
                  ),
      ),
    ),
  );
}

String _spokenTime(Duration value) =>
    '${value.inMinutes}分${value.inSeconds.remainder(60)}秒';
