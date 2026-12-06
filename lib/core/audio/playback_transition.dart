import 'dart:async';
import 'dart:math' as math;
import 'package:just_audio/just_audio.dart';
import '../../shared/models/track.dart';

class PreparedTrack {
  PreparedTrack(
    this.track,
    this.player,
    this.queueKey,
    this.sourceKey, {
    this.resumePosition,
  }) : created = DateTime.now();
  final Track track;
  final AudioPlayer player;
  final String queueKey;
  final Object sourceKey;
  final Duration? resumePosition;
  final DateTime created;
}

/// At most one silent prepared decoder and one draining predecessor. Epochs
/// reject late preparation/fade work after a seek, account change or queue edit.
class PlaybackTransition {
  int epoch = 0;
  String? attemptedKey;
  PreparedTrack? ready;
  AudioPlayer? loading, tail;
  Future<void>? fading;
  StreamSubscription<ProcessingState>? tailCompletion;
  bool crossing = false;
  bool roomPreparation = false;
  Future<void>? _decoderRelease;
  Future<void>? get decoderReleaseBarrier => _decoderRelease;

  /// Detach a retired silent decoder immediately. Its platform disposal can
  /// wait until the screen transition that retired it has finished. A paused
  /// restore also waits on this barrier before preparing a replacement.
  void Function() holdDecoderRelease() {
    final release = Completer<void>();
    final barrier = release.future;
    _decoderRelease = barrier;
    return () {
      if (identical(_decoderRelease, barrier)) _decoderRelease = null;
      if (!release.isCompleted) release.complete();
    };
  }

  Future<void> retireDecoder(AudioPlayer player) async {
    final barrier = _decoderRelease;
    if (barrier != null) await barrier;
    await player.dispose().catchError((Object _) {});
  }

  void invalidate() {
    epoch++;
    attemptedKey = null;
  }

  Future<void> clearPreparation() async {
    final players = <AudioPlayer>{if (ready != null) ready!.player, ?loading};
    ready = null;
    loading = null;
    roomPreparation = false;
    for (final player in players) {
      await retireDecoder(player);
    }
  }
}

/// Equal-power curves prevent a mid-transition loudness dip. Native per-track
/// loudness gain is separate, so this envelope never overwrites normalization.
(double outgoing, double incoming) crossfadeGains(double fraction) {
  final t = fraction.clamp(0.0, 1.0);
  return (math.cos(t * math.pi / 2), math.sin(t * math.pi / 2));
}
