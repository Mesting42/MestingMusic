/// Task-local evidence that an intentionally closed HTTPS stream was receiving
/// body data on the same route. It never chooses a download strategy.
class AppUpgradeHttpsBootstrapProgress {
  AppUpgradeHttpsBootstrapProgress({int Function()? clockMicros})
    : _clockMicros = clockMicros ?? _clock();

  static int Function() _clock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsedMicroseconds;
  }

  final int Function() _clockMicros;
  int _received = 0;
  int? _lastBodyMicros;
  bool _sameRoute = false, _yieldedAtBoundary = false;

  void received(int bytes, {required bool sameRoute}) {
    if (bytes <= 0) return;
    _received += bytes;
    _lastBodyMicros = _clockMicros();
    _sameRoute = sameRoute;
  }

  void yieldAtBoundary() => _yieldedAtBoundary = true;

  bool get hasRecentRangeEvidence =>
      _yieldedAtBoundary &&
      _sameRoute &&
      _received >= 1024 * 1024 &&
      _lastBodyMicros != null &&
      _clockMicros() - _lastBodyMicros! < 3000000;
}
