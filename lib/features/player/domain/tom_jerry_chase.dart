/// Playback-driven visual state only. This never controls audio or seeking.
enum ChasePhase { opening, running, stopping, resting, restarting }

class TomJerryChase {
  TomJerryChase({
    required this.playing,
    required this.trackId,
    bool opening = true,
  }) : _started = playing,
       phase = playing
           ? (opening ? ChasePhase.opening : ChasePhase.running)
           : ChasePhase.resting;
  bool playing;
  String trackId;
  ChasePhase phase;
  Duration elapsed = Duration.zero;
  bool _started;

  /// Repeated playback-state emissions must not restart a transition. A source
  /// change resets acting; seeking in the same recording leaves acting intact.
  void update({
    required bool playing,
    required String trackId,
    bool opening = true,
  }) {
    if (this.trackId != trackId) {
      this.trackId = trackId;
      this.playing = playing;
      _started = playing;
      _enter(
        playing
            ? (opening ? ChasePhase.opening : ChasePhase.running)
            : ChasePhase.resting,
      );
      return;
    }
    if (this.playing == playing) return;
    this.playing = playing;
    if (playing) {
      _enter(!_started && opening ? ChasePhase.opening : ChasePhase.restarting);
      _started = true;
    } else {
      _enter(ChasePhase.stopping);
    }
  }

  /// Hidden/background presentation skips unfinished acting on re-entry;
  /// background audio is not delayed and old openings are never resumed.
  void settle() => _enter(playing ? ChasePhase.running : ChasePhase.resting);

  void _enter(ChasePhase next) {
    phase = next;
    elapsed = Duration.zero;
  }

  void advance(Duration delta) {
    _started |= playing;
    elapsed += delta;
    if (phase == ChasePhase.opening ||
        phase == ChasePhase.stopping ||
        phase == ChasePhase.restarting) {
      if (elapsed >= const Duration(seconds: 1)) {
        final remainder = elapsed - const Duration(seconds: 1);
        _enter(playing ? ChasePhase.running : ChasePhase.resting);
        elapsed = remainder;
      }
    }
  }

  /// Six consecutive 24-frame strips, then a seated hold. Expression strips
  /// occur once per four seconds, rather than repeating the opening performance.
  int get frame {
    final step = (elapsed.inMicroseconds * 24 ~/ 1000000);
    return switch (phase) {
      ChasePhase.opening => step.clamp(0, 23),
      ChasePhase.running => switch ((step ~/ 96) % 3) {
        1 => 48 + step % 24,
        2 => 72 + step % 24,
        _ => 24 + step % 24,
      },
      ChasePhase.stopping => 96 + step.clamp(0, 23),
      ChasePhase.restarting => 120 + step.clamp(0, 23),
      ChasePhase.resting => 144,
    };
  }
}
