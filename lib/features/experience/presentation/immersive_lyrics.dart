import '../../../shared/widgets/artwork_scroll_frontier.dart';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/audio/playback_providers.dart';
import '../../lyrics/lyrics_providers.dart';
import '../../lyrics/domain/lyrics_document.dart';
import '../../lyrics/presentation/lyric_scroll_preview.dart';
import '../../lyrics/lyric_timing.dart';
import '../../themes/music_typography.dart';
import '../../themes/personal_style.dart';
import '../../lyrics/presentation/lyric_focus_treatment.dart';

/// Position ticks resolve to an index here, so a long lyric list rebuilds only
/// when the sung LINE changes, rather than at the audio position frequency.
final activeLyricIndexProvider = Provider.family<int, LyricsDocument>(
  (ref, document) => document.activeIndexAt(
    ref.watch(positionProvider).value ?? Duration.zero,
  ),
);

/// Variable-height lines keep long lyrics and accessibility text sizes intact.
/// The measured offsets use the same text style as the rendered paragraphs.
class ImmersiveLyrics extends ConsumerStatefulWidget {
  const ImmersiveLyrics({
    this.referenceDesign = false,
    this.landscape = false,
    this.onReturnToCover,
    super.key,
  });
  final bool referenceDesign;
  final bool landscape;
  final VoidCallback? onReturnToCover;
  @override
  ConsumerState<ImmersiveLyrics> createState() => _ImmersiveLyricsState();
}

class _ImmersiveLyricsState extends ConsumerState<ImmersiveLyrics> {
  final _scroll = ScrollController();
  late final LyricScrollPreview _preview = LyricScrollPreview(() {
    setState(() {
      if (_preview.index == null) _active = -2;
    });
  });
  int _active = -2;
  String _track = '';
  LyricsDocument? _measured;
  double _measuredWidth = 0;
  TextScaler? _measuredScaler;
  TextStyle? _measuredStyle;
  TextDirection? _measuredDirection;
  final _offsets = <double>[];
  LyricPresentation? _presentation;
  @override
  void dispose() {
    _preview.clear(notify: false);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(currentTrackProvider);
    final personal = ref.watch(personalStyleProvider);
    final focused = personal.lyricPresentation == LyricPresentation.focus;
    final clear = personal.lyricPresentation == LyricPresentation.clear;
    if (_presentation != personal.lyricPresentation) {
      _presentation = personal.lyricPresentation;
      _active = -2;
      _preview.clear(notify: false);
    }
    if (_track != track.id) {
      _track = track.id;
      _active = -2;
      _preview.clear(notify: false);
    }
    return ref
        .watch(currentTimedLyricsProvider)
        .when(
          skipLoadingOnReload: true,
          loading: () => const Center(
            child: Text('正在寻找歌词…', style: TextStyle(color: Colors.white70)),
          ),
          error: (_, _) => Center(
            child: TextButton(
              onPressed: () =>
                  ref.invalidate(lyricsProvider(track.resolvedLyricsAsset)),
              child: const Text(
                '歌词暂时无法读取，点此重试',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
          data: (document) {
            if (document.lines.isEmpty) {
              return const Center(
                child: Text(
                  '这首歌暂时没有歌词',
                  style: TextStyle(color: Colors.white70),
                ),
              );
            }
            final active = ref.watch(activeLyricIndexProvider(document));
            final focusLines = focused && document.isSynced;
            final centeredLines = (focused || clear) && document.isSynced;
            return LayoutBuilder(
              builder: (context, constraints) {
                final style = Theme.of(context).textTheme.headlineLarge!
                    .copyWith(
                      fontFamily: personal.serif ? 'serif' : null,
                      fontSize: personal.lyricSize > 0
                          ? personal.lyricSize
                          : clear
                          ? MusicTypography.headingSize
                          : 24,
                      fontWeight: personal.lyricWeight == 1
                          ? FontWeight.w400
                          : MusicTypography.titleWeight,
                      height: personal.lineHeight > 0
                          ? personal.lineHeight
                          : clear
                          ? 1.4
                          : widget.referenceDesign
                          ? 1.3
                          : 1.4,
                      letterSpacing: -.5,
                    );
                final inset = widget.landscape ? 4.0 : 24.0;
                if (document.isInstrumentalNotice) {
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onReturnToCover,
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: inset),
                        child: Text(
                          document.lines.single.text,
                          textAlign: TextAlign.center,
                          style: style.copyWith(color: Colors.white),
                        ),
                      ),
                    ),
                  );
                }
                final textWidth = (constraints.maxWidth - inset * 2).clamp(
                  1.0,
                  double.infinity,
                );
                final scaler = MediaQuery.textScalerOf(context);
                final direction = Directionality.of(context);
                // Position ticks only update the active line; measuring every
                // paragraph at audio frequency wastes frames on long songs.
                if (!identical(_measured, document) ||
                    _measuredWidth != textWidth ||
                    _measuredScaler != scaler ||
                    _measuredStyle != style ||
                    _measuredDirection != direction) {
                  _measured = document;
                  _measuredWidth = textWidth;
                  _measuredScaler = scaler;
                  _measuredStyle = style;
                  _measuredDirection = direction;
                  _offsets
                    ..clear()
                    ..add(0);
                  _preview.clear(notify: false);
                  _active = -2;
                  for (final line in document.lines) {
                    final painter = TextPainter(
                      text: TextSpan(
                        text: line.text.isEmpty ? ' ' : line.text,
                        style: style,
                      ),
                      textDirection: direction,
                      textScaler: scaler,
                    )..layout(maxWidth: textWidth);
                    _offsets.add(_offsets.last + painter.height + 28);
                    painter.dispose();
                  }
                }
                if (_preview.index == null && _active != active) {
                  _active = active;
                  final index = active.clamp(0, document.lines.length - 1);
                  // The focus layout pads the viewport to its center. Add
                  // half the measured row so even wrapped lyrics center exactly.
                  final target = centeredLines
                      ? (_offsets[index] + _offsets[index + 1]) / 2
                      : _offsets[index];
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted ||
                        !_scroll.hasClients ||
                        _preview.index != null ||
                        _track != track.id ||
                        !identical(_measured, document) ||
                        _active != active) {
                      return;
                    }
                    final offset = target.clamp(
                      0.0,
                      _scroll.position.maxScrollExtent,
                    );
                    if (MediaQuery.disableAnimationsOf(context)) {
                      _scroll.jumpTo(offset);
                    } else {
                      _scroll.animateTo(
                        offset,
                        duration: const Duration(milliseconds: 460),
                        curve: Curves.easeOutCubic,
                      );
                    }
                  });
                }
                final topPadding =
                    constraints.maxHeight * (centeredLines ? .5 : .2);
                final lyrics = ShaderMask(
                  shaderCallback: (rect) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.white,
                      Colors.white,
                      Colors.transparent,
                    ],
                    stops: [0, .10, .83, 1],
                  ).createShader(rect),
                  blendMode: BlendMode.dstIn,
                  child: ListView.builder(
                    key: ValueKey(track.id),
                    controller: _scroll,
                    padding: EdgeInsets.fromLTRB(
                      inset,
                      topPadding,
                      inset,
                      constraints.maxHeight * (centeredLines ? .5 : .7),
                    ),
                    physics: const ArtworkFrontierPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    itemCount: document.lines.length,
                    itemExtentBuilder: (index, _) =>
                        index < document.lines.length
                        ? _offsets[index + 1] - _offsets[index]
                        : null,
                    itemBuilder: (context, index) {
                      final line = document.lines[index];
                      final text = Text(
                        line.text,
                        textAlign: centeredLines
                            ? TextAlign.center
                            : TextAlign.start,
                        style: style.copyWith(
                          color:
                              (!document.isSynced ||
                                      index == (_preview.index ?? active)) &&
                                  personal.lyricColor != null
                              ? Color(personal.lyricColor!)
                              : Colors.white,
                        ),
                      );
                      if (_preview.index == index) {
                        void play() =>
                            _preview.playFrom(this.context, ref, line.time);
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: play,
                          child: LyricSeekRow(
                            time: line.time,
                            foreground: Colors.white,
                            alignment: centeredLines
                                ? Alignment.center
                                : Alignment.centerLeft,
                            onPlay: _preview.seeking ? null : play,
                            child: text,
                          ),
                        );
                      }
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onReturnToCover,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: focusLines
                              ? LyricFocusTreatment(
                                  distance: (index - (_preview.index ?? active))
                                      .abs()
                                      .toDouble(),
                                  child: Align(
                                    alignment: Alignment.center,
                                    child: text,
                                  ),
                                )
                              : TweenAnimationBuilder<double>(
                                  tween: Tween(
                                    end:
                                        !document.isSynced ||
                                            index == (_preview.index ?? active)
                                        ? 0
                                        : 1,
                                  ),
                                  duration:
                                      MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : const Duration(milliseconds: 460),
                                  curve: Curves.easeOutCubic,
                                  child: text,
                                  builder: (_, distance, child) =>
                                      ImageFiltered(
                                        imageFilter: ImageFilter.blur(
                                          sigmaX:
                                              distance *
                                              (widget.landscape ? 1.6 : 3.4),
                                          sigmaY:
                                              distance *
                                              (widget.landscape ? 1.6 : 3.4),
                                        ),
                                        enabled:
                                            widget.referenceDesign &&
                                            !MediaQuery.disableAnimationsOf(
                                              context,
                                            ) &&
                                            !clear &&
                                            distance > .01,
                                        child: Opacity(
                                          opacity:
                                              1 -
                                              distance *
                                                  (clear
                                                      ? .62
                                                      : widget.referenceDesign
                                                      ? .55
                                                      : .35),
                                          child: Transform.scale(
                                            scale:
                                                widget.referenceDesign && !clear
                                                ? 1 - distance * .035
                                                : 1,
                                            alignment: centeredLines
                                                ? Alignment.center
                                                : Alignment.centerLeft,
                                            child: child,
                                          ),
                                        ),
                                      ),
                                ),
                        ),
                      );
                    },
                  ),
                );
                return NotificationListener<ScrollNotification>(
                  onNotification: (event) =>
                      document.isSynced &&
                      _preview.handleScroll(
                        event,
                        lineCount: document.lines.length,
                        topPadding: topPadding,
                        lineAtOffset: (offset) =>
                            lyricLineAtOffset(_offsets, offset),
                      ),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onReturnToCover,
                    child: lyrics,
                  ),
                );
              },
            );
          },
        );
  }
}
