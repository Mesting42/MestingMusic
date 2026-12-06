import 'package:flutter/widgets.dart';
import '../engine/liquid_shape.dart';

/// The inexpensive performance material uses local geometry and paint.
/// Unlike the optical Lite rim, this never samples a contour or builds vertex
/// meshes while a list, page or animated child repaints. The full renderer and
/// the controls' layout, gestures, focus and spring owners remain independent.
class PerformanceGlassSurface extends StatelessWidget {
  const PerformanceGlassSurface({
    required this.shape,
    required this.color,
    required this.child,
    this.lightIntensity = .7,
    this.shadow,
    super.key,
  });
  final LiquidShape shape;
  final Color color;
  final double lightIntensity;
  final BoxShadow? shadow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final surface = CustomPaint(
      painter: _PerformanceSurfacePainter(
        shape,
        color,
        lightIntensity,
        Directionality.of(context),
      ),
      child: child,
    );
    final elevation = shadow;
    // Paint one local shadow using the same outline as the button or card.
    return elevation == null
        ? surface
        : DecoratedBox(
            decoration: ShapeDecoration(shape: shape, shadows: [elevation]),
            child: surface,
          );
  }
}

class _PerformanceSurfacePainter extends CustomPainter {
  _PerformanceSurfacePainter(
      this.shape, this.color, this.light, this.direction);
  final LiquidShape shape;
  final Color color;
  final double light;
  final TextDirection direction;
  Size? _size;
  Path? _outline;
  Paint? _rim;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Cache local geometry, never screenshots or scrolling page coordinates.
    if (_size != size) {
      _size = size;
      final rect = (Offset.zero & size).deflate(.5);
      _outline = shape.getOuterPath(rect, textDirection: direction);
      _rim = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.fromRGBO(255, 255, 255, .30 * light.clamp(0, 1)),
            const Color(0x0CFFFFFF),
            const Color(0x24FFFFFF),
          ],
          stops: const [0, .55, 1],
        ).createShader(rect);
    }
    canvas.drawPath(_outline!, Paint()..color = color);
    canvas.drawPath(_outline!, _rim!);
  }

  @override
  bool shouldRepaint(_PerformanceSurfacePainter old) =>
      shape != old.shape ||
      color != old.color ||
      light != old.light ||
      direction != old.direction;
}
