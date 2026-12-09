/// Task-local observations shared by the HTTPS writer and mixed scheduler.
class AppUpgradeHttpsBootstrapProgress {
  AppUpgradeHttpsBootstrapProgress({
    int Function()? clockMicros,
    this.onMixedWrite,
  }) : _clockMicros = clockMicros ?? _clock();

  /// UI progress can include verified writes beyond a hole after handoff.
  /// Never use these bytes as HTTP coverage or a resume offset.
  final void Function(int written, int total)? onMixedWrite;

  static int Function() _clock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsedMicroseconds;
  }

  final int Function() _clockMicros;
  int _received = 0;
  // The bootstrap writer reports completed writes, including a partial piece.
  int get writtenBytes => _received;
  int? _lastBodyMicros;
  bool _sameRoute = false, _yieldedAtBoundary = false;

  void received(int bytes, {required bool sameRoute}) {
    if (bytes <= 0) return;
    _received += bytes;
    _lastBodyMicros = _clockMicros();
    _sameRoute = sameRoute;
  }

  bool _duplicateAtHandoff = false;
  bool get duplicateAtHandoff => _duplicateAtHandoff;

  /// Only the paused writer can prove that the partial HTTPS piece already
  /// has a complete, verified replacement. Check both cursors because a body
  /// chunk counted on arrival may still be crossing a piece boundary on disk.
  /// This observation never supplies Range evidence or a resume offset.
  void observeHandoff({
    required int initialBytes,
    required int bodyBytes,
    required int pieceBytes,
    required bool Function(int index) isReady,
  }) {
    final written = initialBytes + _received;
    _duplicateAtHandoff =
        initialBytes >= 0 &&
        pieceBytes > 0 &&
        _received > 0 &&
        bodyBytes >= _received &&
        written % pieceBytes != 0 &&
        (initialBytes + bodyBytes) ~/ pieceBytes == written ~/ pieceBytes &&
        isReady(written ~/ pieceBytes);
  }

  void yieldAtBoundary() => _yieldedAtBoundary = true;

  bool get hasRecentRangeEvidence =>
      _yieldedAtBoundary &&
      _sameRoute &&
      _received >= 1024 * 1024 &&
      _lastBodyMicros != null &&
      _clockMicros() - _lastBodyMicros! < 3000000;
}
