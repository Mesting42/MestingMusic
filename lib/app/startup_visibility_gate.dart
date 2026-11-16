import 'dart:async';

/// Measures visibility from the first decoded image's painted frame, not from
/// process startup. Dependency initialization remains independent and parallel.
/// The bootstrap can leave only after both this gate and dependencies are ready.
class StartupVisibilityGate {
  StartupVisibilityGate({
    required this.onElapsed,
    this.minimum = const Duration(milliseconds: 500),
    this.decodeBudget = const Duration(milliseconds: 1200),
  });

  final void Function() onElapsed;
  final Duration minimum;
  final Duration decodeBudget;
  Timer? _timer, _decodeDeadline;
  bool _started = false;
  bool _disposed = false;

  /// An image decoder that never emits a frame must not own navigation.
  void awaitImage() {
    if (_disposed || _started) return;
    _decodeDeadline ??= Timer(decodeBudget, () {
      _started = true;
      onElapsed();
    });
  }

  void presented() {
    if (_disposed || _started) return;
    _started = true;
    _decodeDeadline?.cancel();
    _timer = Timer(minimum, () {
      if (!_disposed) onElapsed();
    });
  }

  void dispose() {
    _disposed = true;
    _decodeDeadline?.cancel();
    _timer?.cancel();
  }
}
