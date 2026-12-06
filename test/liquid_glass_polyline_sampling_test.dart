// Native PathMetric is the independent reference for the optimized polygon
// sampler. These checks cover the source chip, expanded menu, spring scaling,
// near-square corners, and a large contour that reaches the sample cap.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_polyline_sampling.dart';
import 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_shape.dart';

void main() {
  test(
    'closed polygon sampling preserves distance, seams and duplicate points',
    () {
      final sampler = LiquidGlassPolylineSampler(const [
        Offset.zero,
        Offset(10, 0),
        Offset(10, 0),
        Offset(10, 10),
        Offset(0, 10),
      ]);
      final x = Float32List(8), y = Float32List(8);
      expect(sampler.sample(x, y), isTrue);
      expect(x, [0, 5, 10, 10, 10, 5, 0, 0]);
      expect(y, [0, 0, 0, 5, 10, 10, 10, 5]);
      expect(LiquidGlassPolylineSampler(const []).sample(x, y), isFalse);
      expect(
        LiquidGlassPolylineSampler(const [
          Offset.zero,
          Offset.zero,
        ]).sample(x, y),
        isFalse,
      );
    },
  );

  test('continuous rim points and normals match the original native walk', () {
    final cases = <({Size size, double radius, Offset scale})>[
      (size: const Size(430, 110), radius: 55, scale: const Offset(1, 1)),
      (size: const Size(330, 600), radius: 28, scale: const Offset(1, 1)),
      (size: const Size(200, 200), radius: 99, scale: const Offset(1, 1)),
      (size: const Size(1080, 2200), radius: 40, scale: const Offset(1, 1)),
      (size: const Size(700, 38), radius: 19, scale: const Offset(1.07, .93)),
      (size: const Size(140, 480), radius: 38, scale: const Offset(.81, 1.18)),
      (size: const Size(300, 100), radius: .2, scale: const Offset(1, 1)),
      // Every intermediate outline can be visited in either spring direction.
      for (var i = 0; i <= 30; i++)
        (
          size: Size(430 - i * 3.1, 110 + i * 14.2),
          radius: 55 - i * .9,
          scale: Offset(1 + .04 * math.sin(i), 1 - .04 * math.sin(i)),
        ),
    ];
    var maximumPositionError = 0.0;
    var maximumNormalError = 0.0;
    for (final sample in cases) {
      final shape = LiquidGlassShape.continuousRoundedRectangle(
        cornerRadius: sample.radius,
      );
      final polygon = liquidGlassContinuousOutlinePolygon(
        shape,
        sample.size,
        sample.scale,
      );
      final original = liquidGlassOutlinePath(
        shape,
        sample.size,
        sample.scale,
      ).computeMetrics().single;
      final shared = polygon.path.computeMetrics().single;
      expect(shared.length, original.length);
      final count = (original.length / 1.5).ceil().clamp(32, 1024);
      final x = Float32List(count), y = Float32List(count);
      final referenceX = Float32List(count), referenceY = Float32List(count);
      expect(LiquidGlassPolylineSampler(polygon.points).sample(x, y), isTrue);
      for (var i = 0; i < count; i++) {
        final distance = i * (original.length / count);
        final expected = original.getTangentForOffset(distance)!.position;
        referenceX[i] = expected.dx;
        referenceY[i] = expected.dy;
        maximumPositionError = math.max(
          maximumPositionError,
          (Offset(x[i], y[i]) - expected).distance,
        );
        expect(shared.getTangentForOffset(distance)!.position, expected);
      }
      for (var i = 0; i < count; i++) {
        final before = (i + count - 1) % count, after = (i + 1) % count;
        Offset tangent(Float32List px, Float32List py) {
          final delta = Offset(px[after] - px[before], py[after] - py[before]);
          return delta / delta.distance;
        }

        maximumNormalError = math.max(
          maximumNormalError,
          (tangent(x, y) - tangent(referenceX, referenceY)).distance,
        );
      }
    }
    // Both are well below one physical pixel on the target 2.625 DPR phone.
    // Keeping normals close also preserves the original specular light sweep.
    expect(maximumPositionError, lessThan(.01));
    expect(maximumNormalError, lessThan(.005));
    debugPrint(
      'Polyline reference maximum: position=$maximumPositionError '
      'logical px, normal=$maximumNormalError',
    );
  });
}
