import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A one-shot decoration around the existing favorite target. Positioned paint
/// keeps the target's size, semantics and the shared status notice position.
class MilkTeaFavoriteBurst extends StatefulWidget {
  const MilkTeaFavoriteBurst({
    required this.favorite,
    required this.child,
    this.centerOffset = Offset.zero,
    super.key,
  });

  final bool favorite;
  final Widget child;
  final Offset centerOffset;

  @override
  State<MilkTeaFavoriteBurst> createState() => _MilkTeaFavoriteBurstState();
}

class _MilkTeaFavoriteBurstState extends State<MilkTeaFavoriteBurst>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );

  @override
  void didUpdateWidget(covariant MilkTeaFavoriteBurst oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.favorite && widget.favorite) {
      if (!MediaQuery.disableAnimationsOf(context)) {
        _motion.forward(from: 0);
      }
    } else if (!widget.favorite) {
      _motion.reset();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(
          child: OverflowBox(
            minWidth: 180,
            maxWidth: 180,
            minHeight: 180,
            maxHeight: 180,
            child: Transform.translate(
              offset: widget.centerOffset,
              child: RepaintBoundary(
                child: CustomPaint(
                  size: const Size.square(180),
                  painter: _FavoriteBurstPainter(_motion),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class _FavoriteBurstPainter extends CustomPainter {
  _FavoriteBurstPainter(this.motion) : super(repaint: motion);

  final Animation<double> motion;

  // A normalized heart is shared by the bloom, glass outline and red center.
  static final _heart = Path()
    ..moveTo(0, .85)
    ..cubicTo(-.25, .65, -1, .12, -.93, -.36)
    ..cubicTo(-.85, -.95, -.28, -1.03, 0, -.57)
    ..cubicTo(.28, -1.03, .85, -.95, .93, -.36)
    ..cubicTo(1, .12, .25, .65, 0, .85)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final progress = motion.value;
    if (progress <= 0 || progress >= 1) return;
    final entry = Curves.easeOutCubic.transform((progress / .32).clamp(0, 1));
    final alpha = ((1 - progress) / .4).clamp(0.0, 1.0);
    final center = size.center(Offset.zero);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    final bloom = Rect.fromCircle(center: Offset.zero, radius: 75);
    canvas.drawCircle(
      Offset.zero,
      75,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Color(0xFFFFA4CF).withValues(alpha: .7 * alpha),
            Color(0xFFFFCCE3).withValues(alpha: .3 * alpha),
            const Color(0x00FFD2E8),
          ],
        ).createShader(bloom),
    );
    for (final radius in [47.0, 62.0]) {
      canvas.save();
      canvas.scale(radius * (.7 + entry * .3));
      canvas.drawPath(
        _heart,
        Paint()..color = const Color(0xFFFFB6D4).withValues(alpha: .22 * alpha),
      );
      canvas.drawPath(
        _heart,
        Paint()
          ..color = Colors.white.withValues(alpha: .65 * alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / radius,
      );
      canvas.restore();
    }
    canvas.save();
    canvas.scale(23 * (.55 + entry * .45));
    canvas.drawPath(
      _heart,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFFFF9AAB).withValues(alpha: alpha),
            const Color(0xFFFF4B72).withValues(alpha: alpha),
          ],
        ).createShader(const Rect.fromLTRB(-1, -1, 1, 1)),
    );
    canvas.restore();
    for (var index = 0; index < 6; index++) {
      final angle = index * math.pi / 3 - .5;
      final radius = 40 + entry * 21;
      canvas.save();
      canvas.translate(math.cos(angle) * radius, math.sin(angle) * radius);
      canvas.rotate(angle + progress * .4);
      final star = Path()
        ..moveTo(0, -7)
        ..quadraticBezierTo(1.7, -1.7, 7, 0)
        ..quadraticBezierTo(1.7, 1.7, 0, 7)
        ..quadraticBezierTo(-1.7, 1.7, -7, 0)
        ..quadraticBezierTo(-1.7, -1.7, 0, -7);
      canvas.drawPath(
        star,
        Paint()..color = const Color(0xFFFFD754).withValues(alpha: alpha),
      );
      canvas.drawPath(
        star,
        Paint()
          ..color = Colors.white.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      canvas.restore();
    }
    // Short curved ribbons use ordinary paths, avoiding a filtered full-screen
    // layer during the favorite mutation and notice animation.
    for (var index = 0; index < 3; index++) {
      final angle = index * math.pi * 2 / 3 + .5;
      canvas.save();
      canvas.rotate(angle);
      canvas.translate(55 + entry * 12, 0);
      canvas.drawPath(
        Path()
          ..moveTo(-4, -11)
          ..cubicTo(10, -6, -10, 6, 4, 11),
        Paint()
          ..color = [
            const Color(0xFFFF9FC3),
            const Color(0xFFBEED72),
            const Color(0xFFFFD55B),
          ][index].withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FavoriteBurstPainter oldDelegate) =>
      oldDelegate.motion != motion;
}
