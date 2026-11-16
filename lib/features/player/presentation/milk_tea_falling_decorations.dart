import '../../themes/glass_rendering_mode.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Ambient dressing starts as soon as the page is visible, including paused
/// playback. A single paint clock moves all particles without rebuilding UI.
class MilkTeaFallingDecorations extends StatefulWidget {
  const MilkTeaFallingDecorations({super.key});

  @override
  State<MilkTeaFallingDecorations> createState() => _FallingDecorationsState();
}

class _FallingDecorationsState extends State<MilkTeaFallingDecorations>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 7600),
  );
  bool _visible = true;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        TickerMode.valuesOf(context).enabled &&
        !GlassMotionPreferences.decorationsDisabledOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _syncMotion();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncMotion();
  }

  void _syncMotion() {
    if (_visible && _foreground) {
      if (!_motion.isAnimating) _motion.repeat();
    } else {
      _motion.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(painter: _FallingPainter(_motion)),
      ),
    ),
  );
}

class _FallingPainter extends CustomPainter {
  _FallingPainter(this.motion) : super(repaint: motion);
  final Animation<double> motion;

  // Stable seed positions avoid particle allocations and random jumps when
  // track metadata, favorite state or keyboard metrics change.
  static const _positions = [
    (.10, .05),
    (.46, .13),
    (.80, .21),
    (.28, .29),
    (.95, .37),
    (.59, .45),
    (.13, .54),
    (.74, .62),
    (.39, .70),
    (.90, .78),
    (.24, .86),
    (.64, .94),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    for (var index = 0; index < _positions.length; index++) {
      final seed = _positions[index];
      final phase = (motion.value + seed.$2) % 1;
      final y = phase * (size.height + 48) - 24;
      final x =
          size.width * seed.$1 + math.sin(phase * math.pi * 2 + index) * 8;
      final fade = math
          .min((y + 24) / 28, (size.height + 24 - y) / 28)
          .clamp(0.0, 1.0);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(phase * math.pi * .6 + index * .8);
      final paint = Paint()..isAntiAlias = true;
      switch (index % 4) {
        case 0:
          paint.shader = LinearGradient(
            colors: [
              Color(0xFFFFB3CD).withValues(alpha: fade),
              Color(0xFFFF6C9E).withValues(alpha: fade),
            ],
          ).createShader(const Rect.fromLTWH(-3, -5, 6, 10));
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(-3, -5, 6, 10),
              const Radius.circular(.6),
            ),
            paint,
          );
        case 1:
          paint.shader = LinearGradient(
            colors: [
              Color(0xFFCFFB84).withValues(alpha: fade),
              Color(0xFF6FDC94).withValues(alpha: fade),
            ],
          ).createShader(const Rect.fromLTWH(-3, -3, 6, 6));
          canvas.drawRect(const Rect.fromLTWH(-3, -3, 6, 6), paint);
        case 2:
          final star = Path()
            ..moveTo(0, -5)
            ..quadraticBezierTo(2, -2, 5, 0)
            ..quadraticBezierTo(2, 2, 0, 5)
            ..quadraticBezierTo(-2, 2, -5, 0)
            ..quadraticBezierTo(-2, -2, 0, -5);
          paint.shader = RadialGradient(
            colors: [
              Color(0xFFFFF3B5).withValues(alpha: fade),
              Color(0xFFF8C643).withValues(alpha: fade),
            ],
          ).createShader(const Rect.fromLTWH(-5, -5, 10, 10));
          canvas.drawPath(star, paint);
        case 3:
          paint
            ..color = const Color(0xFFEFA0EC).withValues(alpha: .85 * fade)
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 2.5;
          for (var curl = 0; curl < 3; curl++) {
            canvas.drawPath(
              Path()
                ..moveTo(-4 + curl * 3, -5)
                ..cubicTo(-9 + curl * 3, -1, 2 + curl * 3, 0, -3 + curl * 3, 5),
              paint,
            );
          }
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _FallingPainter oldDelegate) =>
      oldDelegate.motion != motion;
}
