import 'dart:collection';
import 'dart:ui' show Offset;

/// The acceleration→deformation physics of a moving
/// glass body, extracted from the stretch slider's thumb into a
/// component-agnostic class.
///
/// Feed it the mover's position once per frame — a slider thumb's
/// centre, a nav-bar pill's centre, anything that travels — and read
/// back a signed **scale deviation**:
///
///     scaleX = 1 + deviation      scaleY = 1 − deviation
///
/// Accelerating into a drag stretches the body wide and flat; braking
/// (or arriving from a glide) squashes it narrow and tall; constant
/// speed leaves it undeformed — force, not speed, is what deforms it.
///
/// This class is physics only: the caller owns the `Ticker`, calls
/// [start] when the effect goes live (the thumb lifts, the pill starts
/// moving), [track] every frame with the current position, and [stop]
/// the moment the effect ends (an instant reset, masked by whatever
/// animation runs over it). How the deviation maps to pixels is each
/// component's business.
///
/// Positions are 2-D on purpose: the two axes combine as `avgX − avgY`,
/// since a vertical acceleration deforms the opposite way (Y-stretch is
/// a *negative* deviation). A horizontal mover passes `Offset(x, 0)`
/// and gets the collapsed one-axis behaviour.
class LiquidGlassLensMotionSpec {
  /// How many seconds of recent motion are averaged to read the force —
  /// bigger = calmer, smaller = twitchier.
  final double sampleWindow;

  /// The gain from acceleration (px/s²) to scale deviation — how
  /// strongly a given force deforms the body.
  final double sensitivity;

  /// The hard cap on |deviation| — how far the two scales may stray
  /// from `1` (clamped for visual stability).
  final double maxDeformation;

  /// Seconds for the deviation to ease toward the acceleration's
  /// answer, instead of snapping to it every frame.
  /// `0` restores the frame-locked response; higher = slower, dreamier.
  final double responseTime;

  /// The stretch slider's tuned values (a sensitivity of 0.00005
  /// with no response ease is the undamped equivalent).
  const LiquidGlassLensMotionSpec({
    this.sampleWindow = 0.3,
    this.sensitivity = 0.00007,
    this.maxDeformation = 0.3,
    this.responseTime = 0.18,
  });

  LiquidGlassLensMotionSpec copyWith({
    double? sampleWindow,
    double? sensitivity,
    double? maxDeformation,
    double? responseTime,
  }) {
    return LiquidGlassLensMotionSpec(
      sampleWindow: sampleWindow ?? this.sampleWindow,
      sensitivity: sensitivity ?? this.sensitivity,
      maxDeformation: maxDeformation ?? this.maxDeformation,
      responseTime: responseTime ?? this.responseTime,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LiquidGlassLensMotionSpec &&
          other.sampleWindow == sampleWindow &&
          other.sensitivity == sensitivity &&
          other.maxDeformation == maxDeformation &&
          other.responseTime == responseTime;

  @override
  int get hashCode =>
      Object.hash(sampleWindow, sensitivity, maxDeformation, responseTime);
}

/// The running simulation behind [LiquidGlassLensMotionSpec]. One
/// instance per moving body; see the library doc for the calling
/// contract.
class LiquidGlassLensMotion {
  LiquidGlassLensMotion({this.spec = const LiquidGlassLensMotionSpec()});

  /// Live tuning; takes effect from the next [track].
  LiquidGlassLensMotionSpec spec;

  ({Offset position, double time})? _lastSample;
  ({double start, double midpoint, double x, double y})? _lastVelocity;
  final _accelerations = ListQueue<({double start, double x, double y})>();
  double _totalX = 0;
  double _totalY = 0;

  bool _tracking = false;
  double _deviation = 0;

  /// Whether the effect is live ([start] without a [stop] yet).
  bool get isTracking => _tracking;

  /// The current eased scale deviation, signed. `0` at rest.
  double get deviation => _deviation;

  /// Clears the history and samples from here on. Call when the effect
  /// goes live.
  void start() {
    _clearWindow();
    _deviation = 0;
    _tracking = true;
  }

  /// Stops sampling and drops the deformation in the same breath — an
  /// instant reset, masked by whatever animation runs over it.
  void stop() {
    _tracking = false;
    _clearWindow();
    _deviation = 0;
  }

  /// Samples [position], prunes the window, and eases the deviation
  /// toward the averaged acceleration's answer. Call once per frame
  /// while tracking, with the caller's monotonic clock [now] (seconds)
  /// and the [dt] since the previous frame. Returns the new deviation.
  double track(Offset position, {required double now, required double dt}) {
    if (!_tracking) return _deviation;
    _sample(position, now);
    final average = _accelerations.isEmpty
        ? 0.0
        : (_totalX - _totalY) / _accelerations.length;
    final raw = (average * spec.sensitivity)
        .clamp(-spec.maxDeformation, spec.maxDeformation);
    final ease =
        spec.responseTime <= 0 ? 1.0 : (dt / spec.responseTime).clamp(0.0, 1.0);
    _deviation += (raw - _deviation) * ease;
    return _deviation;
  }

  void _clearWindow() {
    _lastSample = null;
    _lastVelocity = null;
    _accelerations.clear();
    _totalX = _totalY = 0;
  }

  /// An acceleration stays in the window for as long as both of its velocity
  /// intervals can still be built from the retained position samples.
  void _sample(Offset position, double now) {
    final cutoff = now - spec.sampleWindow;
    final previous = _lastSample;
    if (previous != null && now < previous.time) {
      // A restarted ticker has a new epoch. Its first point has no velocity.
      _clearWindow();
      _lastSample = now < cutoff ? null : (position: position, time: now);
      return;
    }
    while (_accelerations.isNotEmpty && _accelerations.first.start < cutoff) {
      final expired = _accelerations.removeFirst();
      _totalX -= expired.x;
      _totalY -= expired.y;
    }
    if (_accelerations.isEmpty) _totalX = _totalY = 0;
    if (_lastVelocity case final velocity? when velocity.start < cutoff) {
      _lastVelocity = null;
    }

    _lastSample = now < cutoff ? null : (position: position, time: now);
    if (previous == null || previous.time < cutoff || now == previous.time) {
      return;
    }
    final elapsed = now - previous.time;
    final next = (
      start: previous.time,
      midpoint: (now + previous.time) / 2,
      x: (position.dx - previous.position.dx) / elapsed,
      y: (position.dy - previous.position.dy) / elapsed,
    );
    if (_lastVelocity case final last?) {
      final interval = next.midpoint - last.midpoint;
      if (interval > 0) {
        final x = (next.x - last.x) / interval;
        final y = (next.y - last.y) / interval;
        _accelerations.addLast((start: last.start, x: x, y: y));
        _totalX += x;
        _totalY += y;
      }
    }
    _lastVelocity = next;
  }
}
