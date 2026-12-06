import '../../shared/models/track.dart';
import 'together_models.dart';

/// A friend room publishes the whole eligible queue in its original order.
/// The current recording is sent separately as the room's playback anchor.
class KugouRoomInitialQueue {
  const KugouRoomInitialQueue(this.preceding, this.following);

  final List<TogetherSong> preceding;
  final List<TogetherSong> following;

  static Future<KugouRoomInitialQueue> prepare({
    required Track currentTrack,
    required TogetherSong currentSong,
    required List<Track> queue,
    required Future<List<Track>> Function(int limit) discover,
    required bool Function() current,
  }) async {
    final index = queue.indexWhere((track) => track.id == currentTrack.id);
    final seen = {int.tryParse(currentSong.mixId)};
    TogetherSong? eligible(Track track) {
      final song = TogetherSong.fromTrack(track);
      final id = int.tryParse(song?.mixId ?? '');
      return id != null && id > 0 && seen.add(id) ? song : null;
    }

    final preceding = [
      if (index >= 0)
        for (final track in queue.take(index)) ?eligible(track),
    ];
    final following = [
      if (index >= 0)
        for (final track in queue.skip(index + 1)) ?eligible(track),
    ];

    // A confirmed player queue enables the official short-list branch.
    // Bound the retries and publish the seed even if discovery is unavailable.
    var remaining = 30 - preceding.length - 1 - following.length;
    var emptyAttempts = 0;
    for (
      var attempt = 0;
      index >= 0 &&
          remaining > 0 &&
          attempt < 4 &&
          emptyAttempts < 2 &&
          current();
      attempt++
    ) {
      final before = following.length;
      try {
        for (final track in await discover(remaining)) {
          if (!current() || remaining <= 0) break;
          if (!track.isPlayable || track.isPreview) continue;
          final song = eligible(track);
          if (song == null) continue;
          following.add(song);
          remaining--;
        }
      } on Exception {
        // Discovery is optional and has its own short request deadline.
      }
      emptyAttempts = following.length == before ? emptyAttempts + 1 : 0;
    }
    return KugouRoomInitialQueue(preceding, following);
  }
}
