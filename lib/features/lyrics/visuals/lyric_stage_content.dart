import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/music_rhythm.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_glass_rendering.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../experience/presentation/player_album_backdrop.dart';
import '../../themes/personal_style.dart';
import '../domain/lyrics_document.dart';
import '../desktop_lyric_media.dart';
import '../lyric_timing.dart';
import 'lyric_fx_settings.dart';
import 'lyric_glyph_transition.dart';
import 'lyric_stage_camera.dart';
import 'lyric_stage_font.dart';
import 'lyric_stage_points.dart';
import 'lyric_visual_layer.dart';
import 'lyric_visual_preferences.dart';
import 'lyric_whale_stage.dart';
import 'lyric_phoenix_stage.dart';

const _stageGradient = RadialGradient(
  radius: .85,
  colors: [Color(0xFF30222B), Color(0xFF100E15), Color(0xFF08080B)],
);

/// A cheap and opaque cover shared by the rotation and renderer handoff.
class LyricStageBackdrop extends ConsumerWidget {
  const LyricStageBackdrop({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visual = ref.watch(lyricVisualProvider);
    if (visual == LyricVisual.blueWhale) {
      return const ColoredBox(color: lyricWhaleBackground);
    }
    if (visual == LyricVisual.iridescentPhoenix) {
      return const ColoredBox(color: lyricPhoenixBackground);
    }
    if (visual == LyricVisual.none) {
      return const DecoratedBox(
        decoration: BoxDecoration(gradient: _stageGradient),
      );
    }
    final track = ref.watch(currentTrackProvider);
    if (isWindowsDesktop) {
      // Reuse the player's baked wash at the entry seam. A sharp enlarged
      // thumbnail would flash between the reading pane and the WebView.
      return RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xff0c1420)),
            PlayerAlbumBackdrop(track: track),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: .85,
                  colors: [Color(0xAB0B1119), Color(0xF305080D)],
                ),
              ),
            ),
          ],
        ),
      );
    }
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(gradient: _stageGradient),
          ),
          TrackArtwork(
            track: track,
            decodeWidth: 224,
            decodeHeight: 224,
            retryOnNetworkError: false,
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xB807080A), Color(0xEA07080A)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Separate the timed lyric from the scene painter so position ticks do not
/// rebuild the point cloud. Both use the same manually controlled camera.
class LyricStageContent extends ConsumerStatefulWidget {
  const LyricStageContent({
    this.preview = false,
    this.showVisuals = true,
    this.animateVisuals = true,
    this.showTimedLyrics = true,
    this.useStageBackdrop = false,
    this.desktopEntry,
    this.onDisplayable,
    super.key,
  });

  final bool preview, showVisuals, animateVisuals, showTimedLyrics;
  final bool useStageBackdrop;

  /// Present only for the desktop full-screen stage, including the return.
  final Animation<double>? desktopEntry;
  final VoidCallback? onDisplayable;

  @override
  ConsumerState<LyricStageContent> createState() => _LyricStageContentState();
}

class _LyricStageContentState extends ConsumerState<LyricStageContent> {
  final _palette = ValueNotifier<({String track, Color color})?>(null);

  @override
  void dispose() {
    _palette.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(currentTrackProvider);
    final visual = ref.watch(lyricVisualProvider);
    final font = ref.watch(lyricStageFontProvider);
    final personal = isWindowsDesktop
        ? ref
              .watch(personalStyleProvider)
              .forDesktopLyrics(DesktopLyricTarget.player)
        : const PersonalStyle();
    final customFont = personal.serif
        ? 'StageSerif'
        : isWindowsDesktop
        ? ref.watch(desktopStageFontProvider).value
        : null;
    final sceneFx = ref.watch(lyricFxSettingsProvider).forScene(visual);
    final fx = LyricFxValues({
      ...sceneFx.shared,
      if (personal.lineHeight > 0) LyricFx.lineHeight: personal.lineHeight,
      if (personal.lyricWeight != 0)
        LyricFx.weight: personal.lyricWeight == 1 ? 400 : 700,
      if (personal.lyricPresentation != LyricPresentation.current)
        LyricFx.contextCrisp:
            personal.lyricPresentation == LyricPresentation.clear ? 1 : 0,
    }, sceneFx.local);
    final cloud =
        visual == LyricVisual.blueWhale ||
        visual == LyricVisual.iridescentPhoenix;
    final legacy = visual == LyricVisual.none;
    final startupBackdrop = widget.useStageBackdrop
        ? const LyricStageBackdrop()
        : null;
    final entry = widget.desktopEntry;
    final desktopStage = entry != null;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);

    Widget lyrics([ValueNotifier<Offset>? orbit]) {
      final song = lyricTimingKey(track);
      final layer = ValueListenableBuilder(
        valueListenable: _palette,
        builder: (context, palette, _) {
          final timed = _TimedStageLyrics(
            key: ValueKey(song),
            desktopSong: desktopStage ? song : null,
            trackDuration: track.duration,
            orbit: orbit,
            fallbackTitle: '${track.title} · ${track.artist}',
            font: font,
            customFont: customFont,
            fx: fx,
            personal: personal,
            legacy: legacy,
            whaleBackdrop: cloud,
            preview: widget.preview,
            animateGlyphs: widget.animateVisuals,
            palette: !cloud && palette?.track == track.id
                ? palette?.color
                : null,
          );
          if (!desktopStage) return timed;
          return Consumer(
            builder: (context, ref, _) {
              final ready = !ref.watch(
                currentTimedLyricsProvider.select((state) => state.isLoading),
              );
              // The departing lyric freezes at its original cue, while the
              // timeline keeps following the actual player for the incoming song.
              return AnimatedSwitcher(
                duration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 245),
                reverseDuration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 135),
                switchInCurve: const Interval(
                  .22,
                  1,
                  curve: Curves.easeOutCubic,
                ),
                switchOutCurve: Curves.easeOutCubic,
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final child in previous)
                      IgnorePointer(child: ExcludeSemantics(child: child)),
                    ?current,
                  ],
                ),
                child: ready ? timed : null,
              );
            },
          );
        },
      );
      if (entry == null) return layer;
      // Move the text element only. The video/WebGL texture stays in place.
      return SlideTransition(
        key: const ValueKey('desktop-stage-lyrics-motion'),
        position: entry.drive(
          Tween(begin: const Offset(0, .035), end: Offset.zero),
        ),
        child: FadeTransition(
          opacity: entry.drive(CurveTween(curve: const Interval(.05, .76))),
          child: layer,
        ),
      );
    }

    Widget visualLayer([ValueNotifier<Offset>? orbit]) {
      final child = LyricVisualLayer(
        track: track,
        preview: widget.preview,
        orbit: orbit,
        startupBackdrop: startupBackdrop,
        retainArtworkOnChange: desktopStage && !reducedMotion,
        prepareWhileHidden: desktopStage,
        onDisplayable: widget.onDisplayable,
        visible: widget.animateVisuals,
        onPalette: legacy
            ? null
            : (color) {
                if (mounted) _palette.value = (track: track.id, color: color);
              },
      );
      // The desktop cover decoder may prepare the palette while only the
      // renderer's ticker and audio subscriptions are suspended.
      return desktopStage
          ? child
          : TickerMode(enabled: widget.animateVisuals, child: child);
    }

    if (legacy && !desktopStage) {
      return DecoratedBox(
        key: const ValueKey('legacy-fullscreen-lyrics'),
        decoration: BoxDecoration(
          gradient: widget.useStageBackdrop ? null : _stageGradient,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.showVisuals) visualLayer(),
            if (widget.showTimedLyrics) lyrics(),
          ],
        ),
      );
    }

    return LyricStageOrbit(
      fullHorizontalTurn: cloud,
      // A desktop song change must not destroy the camera, WebView, or shader.
      key: ValueKey(desktopStage ? 'desktop-stage-orbit' : track.id),
      builder: (context, orbit) => LayoutBuilder(
        builder: (context, bounds) => ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.showVisuals) visualLayer(orbit),
              if (widget.showTimedLyrics && legacy)
                KeyedSubtree(
                  key: const ValueKey('legacy-fullscreen-lyrics'),
                  child: lyrics(),
                )
              else if (widget.showTimedLyrics)
                ValueListenableBuilder<Offset>(
                  valueListenable: orbit,
                  child: RepaintBoundary(child: lyrics(cloud ? null : orbit)),
                  builder: (context, angles, child) {
                    final extent = bounds.biggest.shortestSide;

                    final base = cloud || fx.on(LyricFx.cameraLock)
                        ? Offset.zero
                        : angles;
                    final pose =
                        base +
                        Offset(
                          fx[LyricFx.tiltY] * math.pi / 180,
                          fx[LyricFx.tiltX] * math.pi / 180,
                        );
                    final position = Offset(
                      extent * fx[LyricFx.offsetX] * .083,
                      -extent * fx[LyricFx.offsetY] * .115,
                    );
                    return Transform.translate(
                      offset: position,
                      child: Transform(
                        transformHitTests: false,
                        alignment: Alignment.center,
                        transform:
                            LyricStageCamera(
                              pose,
                              stageFocalLength * extent / 320,
                            ).matrix(
                              depth:
                                  extent * fx[LyricFx.offsetZ] * .08 +
                                  (cloud ? 0.0 : angles.distance * 17),
                            ),
                        child: child!,
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef StageLyricCue = ({int index, bool singing});

/// Word-timed lyrics can leave genuine silence between lines. For ordinary
/// LRC, the next line's start bounds the current one with no invented gap.
StageLyricCue stageLyricCue(
  LyricsDocument? doc,
  Duration position, {
  Duration? trackDuration,
}) {
  if (doc == null || doc.lines.isEmpty) return (index: -1, singing: false);
  if (!doc.isSynced) return (index: 0, singing: true);
  final index = doc.activeIndexAt(position);
  if (index < 0) return (index: -1, singing: false);
  final line = doc.lines[index];
  final explicit = line.endTime;
  final validEnd = explicit != null && explicit > line.time;
  final limit = index + 1 < doc.lines.length
      ? doc.lines[index + 1].time
      : trackDuration;
  final end = validEnd && (limit == null || explicit < limit)
      ? explicit
      : limit;
  return (
    index: index,
    singing: end == null || end <= line.time || position < end,
  );
}

class _TimedStageLyrics extends ConsumerStatefulWidget {
  const _TimedStageLyrics({
    required this.fallbackTitle,
    required this.font,
    this.customFont,
    required this.fx,
    required this.personal,
    required this.legacy,
    required this.whaleBackdrop,
    required this.preview,
    required this.animateGlyphs,
    required this.trackDuration,
    this.orbit,
    this.palette,
    this.desktopSong,
    super.key,
  });

  final String fallbackTitle;
  final LyricStageFont font;
  final String? customFont;
  final LyricFxValues fx;
  final PersonalStyle personal;
  final bool legacy, whaleBackdrop, preview, animateGlyphs;
  final Duration trackDuration;
  final ValueNotifier<Offset>? orbit;
  final Color? palette;
  final String? desktopSong;

  @override
  ConsumerState<_TimedStageLyrics> createState() => _TimedStageLyricsState();
}

class _TimedStageLyricsState extends ConsumerState<_TimedStageLyrics> {
  bool _seeked = false;
  ({AsyncValue<LyricsDocument> timing, StageLyricCue cue, bool playing})?
  _desktopFrame;
  static final _singerSuffix = RegExp(r'\s*\[([^\[\]]{1,16})\]\s*$');

  @override
  Widget build(BuildContext context) {
    final song = widget.desktopSong;
    final live =
        song == null ||
        ref.watch(currentTrackProvider.select(lyricTimingKey)) == song;
    final snapshot = live ? null : _desktopFrame;
    if (!live && snapshot == null) return const SizedBox.expand();
    final timing = snapshot == null
        ? ref.watch(currentTimedLyricsProvider)
        : snapshot.timing;
    // The fullscreen stage can enter while the document loads. Let its
    // backdrop and controls show without flashing a transient status label.
    if (timing.isLoading && !widget.preview) return const SizedBox.expand();
    final document = timing.isLoading ? null : timing.value;
    final playing = snapshot == null
        ? ref.watch(
            playbackStateProvider.select(
              (state) => state.value?.playing ?? false,
            ),
          )
        : snapshot.playing;
    if (live) {
      ref.listen(positionProvider, (before, after) {
        final old = before?.value, now = after.value;
        if (old != null && now != null) {
          final delta = (now - old).inMilliseconds;
          _seeked = delta < -75 || delta > 1400;
        }
      });
    }
    final cue = snapshot == null
        ? ref.watch(
            positionProvider.select(
              (result) => stageLyricCue(
                document,
                result.value ?? Duration.zero,
                trackDuration: widget.trackDuration,
              ),
            ),
          )
        : snapshot.cue;
    if (song != null && live) {
      _desktopFrame = (timing: timing, cue: cue, playing: playing);
    }
    final policy = widget.fx;
    final enabled =
        live &&
        widget.animateGlyphs &&
        !MediaQuery.disableAnimationsOf(context) &&
        policy.on(LyricFx.particleLyrics);

    Widget compose(MusicRhythmFrame rhythm) => LayoutBuilder(
      builder: (context, bounds) {
        final maxWidth = bounds.maxWidth.isFinite ? bounds.maxWidth : 300.0;
        final height = bounds.maxHeight.isFinite ? bounds.maxHeight : 180.0;
        final roomy = widget.preview ? 12.0 : 19.0;
        final personal = widget.personal;
        final size = personal.lyricSize > 0
            ? personal.lyricSize
            : widget.legacy
            ? (maxWidth * .055).clamp(roomy, 72.0)
            : ((height * .079).clamp(roomy, 58.0) * policy[LyricFx.scale]);
        final width =
            maxWidth *
            (widget.legacy
                ? .86
                : policy.on(LyricFx.viewportFit)
                ? .86
                : .98);
        final lines = document?.lines ?? const <LyricsLine>[];
        final active = cue.index;
        final display =
            cue.singing &&
            (playing || policy.on(LyricFx.pauseHold) || widget.preview);
        final raw = display && active >= 0 ? lines[active].text : null;
        final label = widget.legacy && raw != null
            ? _singerSuffix.firstMatch(raw)
            : null;
        final text = raw == null || label == null
            ? raw
            : raw.substring(0, label.start);
        final indexNext = active + 1;
        final next = document?.isSynced == true && indexNext < lines.length
            ? (widget.legacy
                  ? lines[indexNext].text.replaceFirst(_singerSuffix, '')
                  : lines[indexNext].text)
            : null;
        const contextInk = Color(0xffa0bed1);
        const defaultInk = Color(0xffeaf5fa);
        final inactiveInk =
            policy.color(LyricFx.textColor) ??
            Color.lerp(contextInk, widget.palette ?? contextInk, .35)!;
        final brightInk = personal.lyricColor != null
            ? Color(personal.lyricColor!)
            : widget.legacy
            ? const Color(0xffdfb2c5)
            : policy.color(LyricFx.highlight) ??
                  policy.color(LyricFx.textColor) ??
                  Color.lerp(defaultInk, widget.palette ?? defaultInk, .15)!;
        final glowColor = policy.on(LyricFx.glowLinked)
            ? brightInk
            : policy.color(LyricFx.glowColor) ?? const Color(0xff9dcaff);
        final glow = policy.on(LyricFx.glow)
            ? policy[LyricFx.glowStrength]
            : 0.0;
        final energy = policy.on(LyricFx.glowBeat) ? rhythm.pulse * glow : 0.0;
        final drift = widget.legacy || !policy.on(LyricFx.verticalFloat)
            ? 0.0
            : -rhythm.level * 5;
        final lift = policy.on(LyricFx.backdropAdapt)
            ? (policy[LyricFx.textAdapt] * .50).clamp(0.0, .5)
            : 0.0;
        final baseStyle = widget.legacy
            ? TextStyle(
                color: brightInk,
                fontSize: size,
                height: personal.lineHeight > 0 ? personal.lineHeight : 1.14,
                fontWeight: switch (personal.lyricWeight) {
                  1 => FontWeight.w400,
                  2 => FontWeight.w700,
                  _ => FontWeight.w800,
                },
              )
            : widget.font.style(
                size,
                color: Color.lerp(brightInk, Colors.white, energy * .42),
                weight: policy[LyricFx.weight],
                letterSpacing: policy[LyricFx.letterSpacing],
                lineHeight: policy[LyricFx.lineHeight],
              );
        final style = baseStyle.copyWith(fontFamily: widget.customFont);
        final lit = style.copyWith(
          shadows: [
            if (widget.whaleBackdrop)
              const Shadow(color: Color(0xee01070e), blurRadius: 7),
            if (widget.whaleBackdrop)
              const Shadow(color: Color(0xd9000308), blurRadius: 2.5),
            if (!widget.legacy && lift > 0)
              Shadow(
                color: Colors.black.withValues(alpha: lift),
                blurRadius: .9 + lift * 3,
              ),
            if (glow > 0)
              Shadow(
                color: glowColor.withValues(
                  alpha: (glow * .51 + energy * .27).clamp(0.0, 1.0),
                ),
                blurRadius: 2 + glow * 18 + energy * 12,
              ),
          ],
        );
        final idle = timing.isLoading
            ? '正在寻找歌词…'
            : timing.hasError
            ? '歌词暂时无法读取'
            : lines.isEmpty
            ? '这首歌暂时没有歌词'
            : widget.legacy
            ? '♪'
            : widget.fallbackTitle;
        final examples = widget.preview && lines.isEmpty;
        final translationMode = isWindowsDesktop && !widget.legacy
            ? policy[LyricFx.translationMode].toInt()
            : 0;
        final translation = translationMode == 0
            ? null
            : text != null
            ? lines[active].translation
            : examples
            ? 'Night falls across the streetlights'
            : null;
        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (active >= 0 &&
                  widget.legacy &&
                  personal.lyricPresentation == LyricPresentation.current)
                _LegacyFragments(lines: lines, index: active, size: size)
              else if (active >= 0)
                _ContextLines(
                  lines: lines,
                  active: active,
                  width: width,
                  size: size,
                  height: height,
                  font: widget.font,
                  customFont: widget.customFont,
                  fx: policy,
                  color: inactiveInk,
                ),
              if (active < 0 || examples)
                Center(
                  child: SizedBox(
                    width: width,
                    child: Text(
                      examples ? '夜色漫过街灯' : idle,
                      style: lit,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(0, drift),
                child: LyricGlyphTransition(
                  key: const ValueKey('fullscreen-active-glyph'),
                  lineKey: text == null ? null : active,
                  text: text,
                  next: next,
                  width: width,
                  maxLines: widget.legacy ? 4 : 2,
                  style: lit,
                  fx: policy,
                  animate: enabled && document?.isSynced == true,
                  seeked: _seeked,
                  economical:
                      widget.preview ||
                      BetaGlassRendering.performanceOf(context),
                  cameraPose: widget.orbit,
                  cameraAngle: policy[LyricFx.tiltY] * math.pi / 180,
                ),
              ),
              if (translation != null && translation.isNotEmpty)
                Center(
                  child: Transform.translate(
                    offset: Offset(
                      0,
                      drift + size * policy[LyricFx.translationGap],
                    ),
                    child: SizedBox(
                      width: width,
                      child: Text(
                        translation,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: style.copyWith(
                          fontSize: size * policy[LyricFx.translationScale],
                          color: brightInk.withValues(
                            alpha: policy[LyricFx.translationOpacity],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (label != null)
                Align(
                  alignment: Alignment(
                    0,
                    (size * 1.9 / height).clamp(.12, .55),
                  ),
                  child: Text(
                    '[${label.group(1)}]',
                    style: TextStyle(
                      fontSize: size * .48,
                      color: const Color(0xffb2a8ae),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (!widget.legacy &&
        live &&
        !widget.preview &&
        (policy.on(LyricFx.glowBeat) || policy.on(LyricFx.verticalFloat))) {
      return MusicRhythmSurface(
        respectChrome: false,
        builder: (_, rhythm) => compose(rhythm),
      );
    }
    return compose(const MusicRhythmFrame());
  }
}

class _LegacyFragments extends StatelessWidget {
  const _LegacyFragments({
    required this.lines,
    required this.index,
    required this.size,
  });
  final List<LyricsLine> lines;
  final int index;
  final double size;

  @override
  Widget build(BuildContext context) {
    const positions = [
      Alignment(-.62, -.46),
      Alignment(.74, -.66),
      Alignment(.45, -.27),
      Alignment(-.31, .19),
      Alignment(.37, .26),
      Alignment(-.76, .70),
      Alignment(.69, .70),
      Alignment(.15, .48),
    ];
    final neighbours = <String>[
      for (final shift in [-1, 1, -2, 2, -3, 3, -4, 4])
        if (index + shift >= 0 && index + shift < lines.length)
          lines[index + shift].text,
    ];
    return ExcludeSemantics(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 3.6, sigmaY: 3.6),
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < neighbours.length; i++)
              Align(
                alignment: positions[i],
                child: Text(
                  String.fromCharCodes(
                    neighbours[i].runes.skip(i % 3).take(2 + i % 3),
                  ),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: size * (.46 + (i % 3) * .16),
                    fontWeight: FontWeight.w700,
                    color: const Color(
                      0xffe6bcd0,
                    ).withValues(alpha: .14 + (i % 3) * .025),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ContextLines extends StatelessWidget {
  const _ContextLines({
    required this.lines,
    required this.active,
    required this.width,
    required this.size,
    required this.height,
    required this.font,
    this.customFont,
    required this.fx,
    required this.color,
  });

  final List<LyricsLine> lines;
  final int active;
  final double width, size, height;
  final LyricStageFont font;
  final String? customFont;
  final LyricFxValues fx;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final total = switch (fx[LyricFx.displayMode].toInt()) {
      0 => 1,
      1 => 2,
      2 => 3,
      3 => 5,
      _ => fx[LyricFx.customLines].toInt(),
    };
    if (total == 1) return const SizedBox.shrink();
    final before = (total - 1) ~/ 2;
    final after = total - 1 - before;
    final translationMode = isWindowsDesktop
        ? fx[LyricFx.translationMode].toInt()
        : 0;
    final hasTranslations =
        translationMode >= 2 &&
        lines.any((line) => line.translation?.isNotEmpty == true);
    final stride =
        size * fx[LyricFx.lineHeight] * fx[LyricFx.contextSpread] * 1.38;
    final rowHeight =
        stride + (hasTranslations ? size * fx[LyricFx.translationScale] : 0);
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: active.toDouble()),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : Duration(
                milliseconds: (173 + fx[LyricFx.motionSoftness] * 140).round(),
              ),
        curve: Curves.easeOutCubic,
        builder: (context, center, _) {
          final first = math.max(0, center.floor() - before);
          final last = math.min(lines.length - 1, center.ceil() + after);
          return Stack(
            fit: StackFit.expand,
            children: [
              for (var i = first; i <= last; i++)
                if (i != active && (i - center).abs() > .22)
                  Positioned.fill(
                    key: ValueKey('fullscreen-context-row-$i'),
                    child: Center(
                      child: Transform.translate(
                        offset: Offset(0, (i - center) * rowHeight),
                        child: _context(
                          lines[i],
                          (i - center).abs(),
                          rowHeight,
                          translationMode == 3 ||
                              (translationMode == 2 && i == active + 1),
                        ),
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }

  Widget _context(
    LyricsLine line,
    double distance,
    double stride,
    bool bilingual,
  ) {
    final limit = height * .49;
    final distancePixels = distance * stride;
    final edge =
        (1 -
        (distancePixels / limit - .50).clamp(0.0, 1.0) * fx[LyricFx.edgeFade]);
    final opacity =
        fx[LyricFx.contextOpacity] *
        edge *
        (.68 / (1 + (distance - 1).clamp(0.0, 9.0) * .4)) *
        (distance / .75).clamp(0.0, 1.0);
    final style = font
        .style(
          size * .91,
          color: color.withValues(alpha: opacity.clamp(0.0, 1.0)),
          weight: fx[LyricFx.weight],
          letterSpacing: fx[LyricFx.letterSpacing],
          lineHeight: fx[LyricFx.lineHeight],
        )
        .copyWith(fontFamily: customFont);
    Widget lineText(String text, TextStyle appearance) => Text(
      text,
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: appearance,
    );
    final translation = line.translation;
    final row = SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          lineText(line.text, style),
          if (bilingual && translation != null && translation.isNotEmpty)
            lineText(
              translation,
              style.copyWith(
                fontSize: size * fx[LyricFx.translationScale],
                color: color.withValues(
                  alpha: (opacity * fx[LyricFx.translationOpacity]).clamp(
                    0.0,
                    1.0,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return fx.on(LyricFx.contextCrisp)
        ? row
        : ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 2, sigmaY: 2),
            child: row,
          );
  }
}
