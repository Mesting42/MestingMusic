import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../../../core/platform/windows_desktop.dart';

import 'lyric_fx_settings.dart';

typedef _Glyph = ({
  String text,
  double width,
  TextStyle shape,
  TextScaler scale,
  TextDirection direction,
  Locale? locale,
  int maxLines,
  double density,
});

/// The active line's own glyph mask supplies both the incoming and outgoing
/// particles. A bounded cache prewarms the next line away from the frame on
/// which the lyric advances. Nothing here controls playback or seeks audio.
class LyricGlyphTransition extends StatefulWidget {
  const LyricGlyphTransition({
    required this.lineKey,
    required this.text,
    required this.next,
    required this.width,
    required this.style,
    required this.fx,
    required this.animate,
    required this.seeked,
    this.economical = false,
    this.maxLines = 2,
    this.cameraAngle = 0,
    this.cameraPose,
    super.key,
  });

  final Object? lineKey;
  final String? text, next;
  final int maxLines;
  final double width, cameraAngle;
  final ValueNotifier<Offset>? cameraPose;
  final TextStyle style;
  final LyricFxValues fx;
  final bool animate, seeked, economical;

  @override
  State<LyricGlyphTransition> createState() => _LyricGlyphTransitionState();
}

class _LyricGlyphTransitionState extends State<LyricGlyphTransition>
    with TickerProviderStateMixin {
  late final AnimationController _incoming;
  late final AnimationController _outgoing;
  late final Listenable _motion;
  final _masks = <_Glyph, Float32List>{};
  bool _worker = false;
  bool _scheduled = false;
  _Glyph? _departed;
  Color? _departedColor;
  _Glyph? _active;
  _Glyph? _next;

  @override
  void initState() {
    super.initState();
    _incoming = AnimationController(vsync: this, value: 1);
    _outgoing = AnimationController(vsync: this, value: 1);
    _motion = Listenable.merge([_incoming, _outgoing]);
  }

  Duration _duration() {
    final style = widget.fx[LyricFx.motionStyle].toInt();
    const base = [390, 340, 485, 210, 355, 305];
    return Duration(
      milliseconds:
          (base[style] * (.68 + widget.fx[LyricFx.motionSoftness] * .54))
              .round(),
    );
  }

  @override
  void didUpdateWidget(covariant LyricGlyphTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate || widget.seeked) {
      _incoming.value = 1;
      _outgoing.value = 1;
      _departed = null;
    } else if (oldWidget.lineKey != widget.lineKey) {
      if (_active != null && _masks.containsKey(_active)) {
        _departed = _active;
        _departedColor = oldWidget.style.color;
        _outgoing.duration = _duration();
        _outgoing.forward(from: 0);
      }
      if (widget.text != null) {
        _incoming.duration = _duration();
        _incoming.forward(from: 0);
      }
    }
  }

  _Glyph? _keyFor(String? text) => text == null || text.isEmpty
      ? null
      : (
          text: text,
          width: widget.width,
          shape: widget.style.copyWith(color: Colors.white, shadows: const []),
          scale: MediaQuery.textScalerOf(context),
          direction: Directionality.of(context),
          locale: Localizations.maybeLocaleOf(context),
          maxLines: widget.maxLines,
          density:
              widget.fx[LyricFx.lyricClarity] *
              (isWindowsDesktop ? widget.fx[LyricFx.textureQuality] : 1) *
              (widget.economical ? .73 : 1),
        );

  void _queue() {
    if (!widget.animate || _scheduled || _worker) return;
    if ((_active == null || _masks.containsKey(_active)) &&
        (_next == null || _masks.containsKey(_next))) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) unawaited(_prepare());
    });
  }

  Future<void> _prepare() async {
    if (!widget.animate) return;
    final target = [_active, _next]
        .whereType<_Glyph>()
        .where((glyph) => !_masks.containsKey(glyph))
        .firstOrNull;
    if (target == null) return;
    _worker = true;
    try {
      final points = await _sample(target);
      if (!mounted) return;
      if (target == _active || target == _next) {
        setState(() {
          _masks[target] = points;
          _masks.removeWhere(
            (key, _) => key != _active && key != _next && key != _departed,
          );
        });
      }
    } on Exception {
      // A later layout can retry. The foreground still renders ordinary text
      // while a viewport resize or GPU loss prevents sampling a glyph.
      if (mounted) _masks[target] = Float32List(0);
    } finally {
      _worker = false;
      if (mounted) _queue();
    }
  }

  @override
  void dispose() {
    _incoming.dispose();
    _outgoing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _active = _keyFor(widget.text);
    _next = _keyFor(widget.next);
    _queue();
    final glyph = widget.text;
    return AnimatedBuilder(
      animation: _motion,
      builder: (context, _) {
        final entering = _incoming.value;
        final leaving = _outgoing.value;
        final leaveMask = _masks[_departed];
        final enterMask = _masks[_active];
        final showIn =
            entering < 1 && enterMask != null && enterMask.isNotEmpty;
        final showOut =
            leaving < 1 && leaveMask != null && leaveMask.isNotEmpty;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (glyph != null)
              Center(
                child: Opacity(
                  alwaysIncludeSemantics: true,
                  opacity: entering == 1
                      ? 1
                      : showIn
                      ? ((entering - .17) / .63).clamp(0.0, 1.0)
                      : (.35 + .65 * entering).clamp(0.0, 1.0),
                  child: SizedBox(
                    width: widget.width,
                    child: Text(
                      glyph,
                      style: widget.style,
                      textAlign: TextAlign.center,
                      maxLines: widget.maxLines,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            if (showIn || showOut)
              IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: const ValueKey('lyric-glyph-particles'),
                    painter: _GlyphParticles(
                      enter: showIn ? enterMask : null,
                      exit: showOut ? leaveMask : null,
                      enterProgress: entering,
                      exitProgress: leaving,
                      fx: widget.fx,
                      ink: widget.style.color ?? Colors.white,
                      exitInk:
                          _departedColor ?? widget.style.color ?? Colors.white,
                      camera: widget.cameraAngle,
                      cameraPose: widget.cameraPose,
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

Future<Float32List> _sample(_Glyph glyph) async {
  final painter = TextPainter(
    text: TextSpan(text: glyph.text, style: glyph.shape),
    textAlign: TextAlign.center,
    textDirection: glyph.direction,
    textScaler: glyph.scale,
    locale: glyph.locale,
    maxLines: glyph.maxLines,
    ellipsis: '…',
  )..layout(minWidth: glyph.width, maxWidth: glyph.width);
  final scale = math.min(
    1.0,
    math.min(440 / painter.width, 156 / painter.height),
  );
  final width = (painter.width * scale).ceil().clamp(1, 440);
  final height = (painter.height * scale).ceil().clamp(1, 156);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(scale);
  painter.paint(canvas, Offset.zero);
  painter.dispose();
  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(width, height);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (bytes == null) return Float32List(0);
    final step = (math.sqrt(
      width * height / (1700 * glyph.density),
    )).round().clamp(1, 10);
    final coords = <double>[];
    for (var y = 0; y < height; y += step) {
      for (var x = 0; x < width; x += step) {
        if (bytes.getUint8((y * width + x) * 4 + 3) < 105) continue;
        coords.add((x - width / 2) / scale);
        coords.add((y - height / 2) / scale);
      }
    }
    return Float32List.fromList(coords);
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

class _GlyphParticles extends CustomPainter {
  _GlyphParticles({
    required this.enter,
    required this.exit,
    required this.enterProgress,
    required this.exitProgress,
    required this.fx,
    required this.ink,
    required this.exitInk,
    required this.camera,
    required this.cameraPose,
  }) : super(repaint: cameraPose);
  final Float32List? enter, exit;
  final double enterProgress, exitProgress, camera;
  final LyricFxValues fx;
  final Color ink, exitInk;
  final ValueNotifier<Offset>? cameraPose;

  @override
  void paint(Canvas canvas, Size size) {
    final without = exit;
    final withNext = enter;
    if (without != null) {
      _draw(
        canvas,
        size,
        without,
        exitProgress,
        1 - exitProgress,
        exitInk,
        false,
      );
    }
    if (withNext != null) {
      _draw(
        canvas,
        size,
        withNext,
        1 - enterProgress,
        math.sin(enterProgress * math.pi),
        ink,
        true,
      );
    }
  }

  void _draw(
    Canvas canvas,
    Size size,
    Float32List glyph,
    double t,
    double alpha,
    Color color,
    bool coming,
  ) {
    final style = fx[LyricFx.motionStyle].toInt();
    final directions = style == 3
        ? 1.7
        : style == 1
        ? .45
        : .9;
    final glide = Curves.easeOutCubic.transform(t.clamp(0.0, 1.0));
    final strength =
        (.46 + fx[LyricFx.motionSoftness] * .58 + fx[LyricFx.scatter]) *
        size.shortestSide.clamp(140, 420) *
        .27;
    final glitch = style == 5;
    final sense = coming ? -1.0 : 1.0;
    final output = Float32List(glyph.length);
    for (var i = 0; i < glyph.length; i += 2) {
      final x = glyph[i], y = glyph[i + 1];
      final xr = math.sin(i * 12.9898 + 9.71);
      final yr = math.cos(i * 4.1414 + 3.3);
      final slice = (y * fx[LyricFx.glitchSlice] / 7).floor();
      final noise = glitch
          ? math
                    .sin(slice * 31 + (t * 18 * fx[LyricFx.glitchRate]).floor())
                    .sign *
                (8 +
                    (fx.on(LyricFx.glitchCamera)
                        ? (camera + (cameraPose?.value.dx ?? 0)).abs() * 28
                        : 0)) *
                fx[LyricFx.glitchJitter] *
                fx[LyricFx.glitchIntensity]
          : 0.0;
      output[i] =
          size.width / 2 +
          x +
          (xr * strength * directions + noise + x * t * .13) * glide;
      output[i + 1] =
          size.height / 2 +
          y +
          (yr * strength * .46 - sense * strength * .40) * glide;
    }
    final paint = Paint()..strokeCap = StrokeCap.round;
    final opacity = (alpha * (style == 4 ? .95 : .77)).clamp(0.0, 1.0);
    if (glitch && fx[LyricFx.glitchChroma] > 0) {
      canvas.save();
      canvas.translate(fx[LyricFx.glitchChroma] * glide * 6, 0);
      canvas.drawRawPoints(
        ui.PointMode.points,
        output,
        paint
          ..strokeWidth = 2.3
          ..color = const Color(0xff7edbff).withValues(alpha: opacity * .38),
      );
      canvas.restore();
    }
    if (fx.on(LyricFx.glowParticles) || style == 4) {
      canvas.drawRawPoints(
        ui.PointMode.points,
        output,
        paint
          ..strokeWidth = 4.8 * fx[LyricFx.point]
          ..color = color.withValues(alpha: opacity * .27),
      );
    }
    canvas.drawRawPoints(
      ui.PointMode.points,
      output,
      paint
        ..strokeWidth = (.85 + (1 - t) * 1.05) * fx[LyricFx.point]
        ..color = color.withValues(alpha: opacity),
    );
  }

  @override
  bool shouldRepaint(covariant _GlyphParticles oldDelegate) => true;
}
