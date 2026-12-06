import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:meta/meta.dart';

/// Samples a closed polygon at the same normalized arc lengths as PathMetric.
///
/// Continuous glass corners are already drawn as polylines. Keeping those
/// vertices avoids asking the native path for a newly allocated Tangent and
/// Offset at every rim sample. Curved native paths must keep using PathMetric;
/// this helper is deliberately limited to an existing polygon.
@internal
class LiquidGlassPolylineSampler {
  LiquidGlassPolylineSampler(List<Offset> points)
      : _points = Float32List(points.length * 2),
        _lengths = Float64List(points.length + 1) {
    // ui.Path stores float coordinates. Use that same precision before
    // measuring edges, rather than measuring a subtly different double path.
    for (var i = 0; i < points.length; i++) {
      _points[i * 2] = points[i].dx;
      _points[i * 2 + 1] = points[i].dy;
    }
    for (var i = 0; i < points.length; i++) {
      final next = (i + 1) % points.length;
      final dx = _points[next * 2] - _points[i * 2];
      final dy = _points[next * 2 + 1] - _points[i * 2 + 1];
      _lengths[i + 1] = _lengths[i] + math.sqrt(dx * dx + dy * dy);
    }
  }

  final Float32List _points;
  final Float64List _lengths;

  /// Writes into the rim's existing position arrays; normals and highlight
  /// ramps continue through their original calculation after this step.
  bool sample(Float32List x, Float32List y) {
    final vertices = _points.length ~/ 2;
    if (vertices < 2 || x.isEmpty || x.length != y.length) return false;
    final length = _lengths.last;
    if (!length.isFinite || length <= 0) return false;
    var edge = 0;
    for (var i = 0; i < x.length; i++) {
      final distance = length * i / x.length;
      // Arc lengths increase monotonically, so each polygon edge is visited
      // once. Duplicate corner endpoints are skipped without dividing by zero.
      while (edge + 1 < vertices && _lengths[edge + 1] <= distance) {
        edge++;
      }
      final next = (edge + 1) % vertices;
      final span = _lengths[edge + 1] - _lengths[edge];
      final t = span > 0 ? (distance - _lengths[edge]) / span : 0.0;
      x[i] = _points[edge * 2] + (_points[next * 2] - _points[edge * 2]) * t;
      y[i] = _points[edge * 2 + 1] +
          (_points[next * 2 + 1] - _points[edge * 2 + 1]) * t;
    }
    return true;
  }
}
