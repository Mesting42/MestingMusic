// The public nav bar and slider both use the vendored physics.
// ignore_for_file: implementation_imports

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_lens_motion.dart';

void main() {
  test('incremental glass motion matches position-window recomputation', () {
    final motion = LiquidGlassLensMotion()..start();
    final samples = <({Offset position, double time})>[];
    var expected = 0.0;
    var time = 0.0;
    var moved = false;
    const intervals = [0.008, 0.009, 0.016, 0.0, 0.008, 0.008, 0.022];

    for (var frame = 0; frame < 1200; frame++) {
      // Include overlapping callbacks, dropped frames and live spec changes.
      final dt = frame == 420 ? 0.4 : intervals[frame % intervals.length];
      time += dt;
      if (frame == 280 || frame == 750) {
        motion.spec = motion.spec.copyWith(
          sampleWindow: frame == 280 ? .09 : .3,
          responseTime: frame == 280 ? 0 : .18,
        );
      }
      final position = Offset(
        math.sin(time * 8) * 70,
        math.cos(time * 11) * 16,
      );
      samples.add((position: position, time: time));
      samples.removeWhere(
        (sample) => sample.time < time - motion.spec.sampleWindow,
      );
      final velocities = <({double midpoint, Offset value})>[];
      for (var i = 1; i < samples.length; i++) {
        final before = samples[i - 1];
        final after = samples[i];
        final span = after.time - before.time;
        if (span <= 0) continue;
        velocities.add((
          midpoint: (after.time + before.time) / 2,
          value: (after.position - before.position) / span,
        ));
      }
      var sum = Offset.zero;
      for (var i = 1; i < velocities.length; i++) {
        final before = velocities[i - 1];
        final after = velocities[i];
        sum +=
            (after.value - before.value) / (after.midpoint - before.midpoint);
      }
      final average = velocities.length < 2
          ? 0.0
          : (sum.dx - sum.dy) / (velocities.length - 1);
      final spec = motion.spec;
      final target = (average * spec.sensitivity).clamp(
        -spec.maxDeformation,
        spec.maxDeformation,
      );
      final ease = spec.responseTime == 0
          ? 1
          : (dt / spec.responseTime).clamp(0, 1);
      expected += (target - expected) * ease;
      moved |= expected.abs() > .05;
      expect(
        motion.track(position, now: time, dt: dt),
        closeTo(expected, 1e-10),
      );
    }

    expect(moved, isTrue);
    motion.stop();
    expect(motion.track(Offset.zero, now: 0, dt: 0), 0);
    motion.start();
    expect(motion.track(Offset.zero, now: 0, dt: 0), 0);
  });
}
