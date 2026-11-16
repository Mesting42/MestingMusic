/// One monotonic origin for live playback measurements and BI dispatch.
/// Values are meaningful only in this running process. The worker separately
/// rejects recovered playback rows, so persisted values never become a clock.
abstract final class PlaybackMonotonicClock {
  static final _elapsed = Stopwatch()..start();

  static int get nowMs => _elapsed.elapsedMilliseconds;
}
