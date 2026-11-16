import 'dart:math' as math;

/// Predict preparation distance from actual motion and recent page latency.
/// This only chooses when to request; it never changes scroll physics, retries
/// failed work or allows more than the owner's one in-flight continuation.
class ScrollPrefetchPolicy {
  double _velocity = 0;
  double _latencySeconds = .4;
  double? _lastPixels;
  Duration? _lastTime;

  void observe(double pixels, Duration now) {
    final previousTime = _lastTime;
    if (previousTime != null && now > previousTime) {
      final seconds = (now - previousTime).inMicroseconds / 1000000;
      if (seconds <= .5) {
        final speed = math.max(0.0, (pixels - _lastPixels!) / seconds);
        _velocity = .65 * speed + .35 * _velocity;
      } else {
        _velocity = 0;
      }
    }
    _lastPixels = pixels;
    _lastTime = now;
  }

  void completed(Duration duration) {
    _latencySeconds =
        (.7 * _latencySeconds + .3 * duration.inMicroseconds / 1000000).clamp(
          .1,
          3.0,
        );
  }

  double distance(double viewport) => math.max(
    480.0,
    math
        .max(viewport * 1.5, _velocity * (_latencySeconds + .2) * 1.5)
        .clamp(viewport, math.max(viewport, viewport * 6)),
  );
}
