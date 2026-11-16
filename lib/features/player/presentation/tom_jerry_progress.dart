import '../../themes/glass_rendering_mode.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../domain/tom_jerry_chase.dart';

/// The renderer owns one shared decoded atlas, not a decoder per animation
/// frame. The original slider remains responsible for gestures and semantics.
class TomJerryProgress extends StatefulWidget {
  const TomJerryProgress({
    required this.playing,
    this.trackId = 'preview',
    this.position = Duration.zero,
    super.key,
  });
  final bool playing;
  final String trackId;
  final Duration position;
  static const atlasAsset =
      'assets/images/theme_gallery/tom-jerry/chase-atlas.png';
  @override
  State<TomJerryProgress> createState() => _TomJerryProgressState();
}

class _TomJerryProgressState extends State<TomJerryProgress>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static Future<ui.Image>? _sharedAtlas;
  static ui.Image? _cachedImage;
  late final TomJerryChase _chase;
  late final Ticker _ticker;
  Duration? _previous;
  Duration _pending = Duration.zero;
  ui.Image? _atlas;
  ScrollPosition? _scroll;
  bool _visible = true, _resumed = true, _reduced = false, _enabled = true;
  bool _visibilityQueued = false;
  @override
  void initState() {
    super.initState();
    _chase = TomJerryChase(
      playing: widget.playing,
      trackId: widget.trackId,
      opening: widget.position < const Duration(seconds: 3),
    );
    _resumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker(_tick);
    _load();
  }

  Future<void> _load() async {
    final cached = _cachedImage;
    if (cached != null) {
      _atlas = cached;
      return;
    }
    try {
      final future = _sharedAtlas ??= () async {
        final data = await rootBundle.load(TomJerryProgress.atlasAsset);
        final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      }();
      final image = await future;
      _cachedImage = image;
      if (mounted) setState(() => _atlas = image);
    } catch (_) {
      _sharedAtlas =
          null; // A transient asset read does not poison future pages.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = GlassMotionPreferences.decorationsDisabledOf(context);
    _enabled =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    final scroll = Scrollable.maybeOf(context)?.position;
    if (!identical(scroll, _scroll)) {
      _scroll?.removeListener(_queueVisibility);
      _scroll = scroll;
      _scroll?.addListener(_queueVisibility);
    }
    _queueVisibility();
    _syncTicker();
  }

  void _queueVisibility() {
    if (_visibilityQueued) return;
    _visibilityQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityQueued = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      final screen = Offset.zero & MediaQuery.sizeOf(context);
      final viewport = RenderAbstractViewport.maybeOf(box);
      final bounds = box is RenderBox && box.attached
          ? box.localToGlobal(Offset.zero) & box.size
          : Rect.zero;
      var visible = bounds.overlaps(screen);
      if (viewport is RenderBox) {
        final viewportBox = viewport as RenderBox;
        visible &= bounds.overlaps(
          viewportBox.localToGlobal(Offset.zero) & viewportBox.size,
        );
      }
      if (_visible != visible) {
        setState(() => _visible = visible);
      }
      _syncTicker();
    });
  }

  @override
  void didUpdateWidget(covariant TomJerryProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    _chase.update(
      playing: widget.playing,
      trackId: widget.trackId,
      opening: widget.position < const Duration(seconds: 3),
    );
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _syncTicker();
  }

  void _syncTicker() {
    final active = _resumed && _visible && _enabled && !_reduced;
    if (active && !_ticker.isActive) {
      _previous = null;
      _ticker.start();
    }
    if (!active) {
      if (_ticker.isActive) _ticker.stop();
      _previous = null;
      _pending = Duration.zero;
      _chase.settle();
    }
  }

  void _tick(Duration time) {
    final delta = _previous == null ? Duration.zero : time - _previous!;
    _previous = time;
    _pending += delta;
    const frameMicros = 41667;
    if (_pending.inMicroseconds < frameMicros) return;
    final advance = Duration(
      microseconds: (_pending.inMicroseconds ~/ frameMicros) * frameMicros,
    );
    final before = _chase.frame;
    _chase.advance(advance);
    _pending -= advance;
    // Rest is a static atlas pose with small procedural breathing, not another
    // wipe loop. At rest we repaint at 24 fps too, independently of display Hz.
    final repaint =
        before != _chase.frame ||
        (_chase.phase == ChasePhase.resting && delta > Duration.zero);
    if (repaint) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll?.removeListener(_queueVisibility);
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = _reduced ? (widget.playing ? 24 : 144) : _chase.frame;
    final breath = !_reduced && _chase.phase == ChasePhase.resting
        ? math.sin(_chase.elapsed.inMilliseconds / 650) * .006
        : 0.0;
    return RepaintBoundary(
      child: Transform.scale(
        scaleY: 1 + breath,
        alignment: Alignment.bottomCenter,
        child: CustomPaint(
          painter: _ChasePainter(_atlas, frame),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _ChasePainter extends CustomPainter {
  const _ChasePainter(this.image, this.frame);
  final ui.Image? image;
  final int frame;
  @override
  void paint(Canvas canvas, Size size) {
    final atlas = image;
    if (atlas == null) return;
    final source = Rect.fromLTWH((frame % 8) * 128, (frame ~/ 8) * 80, 128, 80);
    canvas.drawImageRect(
      atlas,
      source,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_ChasePainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.frame != frame;
}

/// A wavy cheese ribbon is painted in slider coordinates. Clipping at the
/// actual thumb keeps dragging, RTL and the displayed duration in agreement.
void paintCheeseRail(
  Canvas canvas,
  Rect rail,
  double split,
  TextDirection direction,
) {
  final top = rail.top, bottom = rail.bottom + 1;
  final path = Path()
    ..moveTo(rail.left + 3, top)
    ..lineTo(rail.right - 3, top)
    ..quadraticBezierTo(rail.right + 1, top, rail.right, bottom - 1);
  for (var x = rail.right; x > rail.left + 8; x -= 16) {
    path
      ..quadraticBezierTo(x - 4, bottom + 2, x - 8, bottom)
      ..quadraticBezierTo(x - 12, bottom - 2, x - 16, bottom);
  }
  path.lineTo(rail.left + 3, bottom);
  path.quadraticBezierTo(rail.left - 1, bottom, rail.left, top + 3);
  path.close();
  canvas.drawPath(path, Paint()..color = const Color(0xFF746035));
  canvas.save();
  final active = direction == TextDirection.ltr
      ? Rect.fromLTRB(rail.left, top - 1, split, bottom + 3)
      : Rect.fromLTRB(split, top - 1, rail.right, bottom + 3);
  canvas.clipRect(active);
  canvas.drawPath(
    path,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFFE681), Color(0xFFF9BD32)],
      ).createShader(rail),
  );
  canvas.restore();
  for (var x = rail.left + 16; x < rail.right - 12; x += 39) {
    final bright = direction == TextDirection.ltr ? x <= split : x >= split;
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x, rail.center.dy), width: 3.5, height: 2),
      Paint()
        ..color = bright ? const Color(0xFFC58A25) : const Color(0xFF4E4027),
    );
  }
  // Keep the destination wholly inside the rail so narrow layouts never clip.
  final x = direction == TextDirection.ltr ? rail.right - 10 : rail.left;
  final y = top - 8;
  final wedge = Path()
    ..moveTo(x, y + 3)
    ..lineTo(x + 6, y)
    ..lineTo(x + 10, y + 3)
    ..lineTo(x + 10, y + 10)
    ..lineTo(x, y + 10)
    ..close();
  canvas.drawPath(wedge, Paint()..color = const Color(0xFFFFD05B));
  canvas.drawLine(
    Offset(x, y + 3),
    Offset(x + 10, y + 3),
    Paint()..color = const Color(0xFFFFEA9A),
  );
  for (final p in [Offset(x + 3, y + 6), Offset(x + 7, y + 8)]) {
    canvas.drawCircle(p, 1, Paint()..color = const Color(0xFFBF8325));
  }
}
