import 'together_playback_command.dart';

/// Observe progress across fresh playlist reads. A media item and its Play
/// flag can stay visible while the local decoder has stopped producing audio.
class TogetherPlaybackStall {
  String? _token;
  Duration _anchor = Duration.zero;
  Duration _changedAt = Duration.zero;
  Duration? _retriedAt;

  bool shouldRecover(
    TogetherPlaybackCommand command, {
    required Duration now,
    required Duration? localPosition,
    required Duration length,
  }) {
    if (!command.playing || command.position == null) {
      _token = null;
      return false;
    }
    final position = localPosition ?? Duration.zero;
    if (_token != command.token ||
        (position - _anchor).abs() >= const Duration(milliseconds: 350)) {
      _token = command.token;
      _anchor = position;
      _changedAt = now;
      _retriedAt = null;
      return false;
    }

    // A replayed PLAY for the previous recording must not rewind genuine
    // completion while waiting for the room to publish the next recording.
    final end = length - const Duration(seconds: 2);
    if (end > Duration.zero && (position >= end || command.position! >= end)) {
      return false;
    }
    if (now - _changedAt < const Duration(seconds: 10) ||
        _retriedAt != null && now - _retriedAt! < const Duration(seconds: 25)) {
      return false;
    }
    _retriedAt = now;
    return true;
  }

  void reset() => _token = null;
}
