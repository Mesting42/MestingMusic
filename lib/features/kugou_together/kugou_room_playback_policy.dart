import '../notifications/notification_models.dart';
import '../notifications/notification_target.dart';
import 'together_models.dart';

/// Rights returned for this recording in the current room. The service can
/// return a preview range for a recording that it also authorizes in full.
class KugouRoomTrackAccess {
  const KugouRoomTrackAccess._(this.canPlay, this.start, this.end);

  final int canPlay;
  final Duration start;
  final Duration? end;

  bool get previewOnly => canPlay == 2;

  static KugouRoomTrackAccess? _read(Object? songs, String hash, String mixId) {
    for (final row in noticeRows(songs)) {
      final rowMix = NoticeTarget.identifier(row['album_audio_id']);
      final rowHash = NoticeTarget.audioHash(row['hash']);
      if (!_sameRecording(hash, mixId, rowHash, rowMix)) continue;
      final permission = int.tryParse('${row['canplay']}');
      if (permission == null) continue;
      final offset = noticeMap(row['hash_offset']);
      final startMs = int.tryParse('${offset['start_ms']}') ?? 0;
      final endMs = int.tryParse('${offset['end_ms']}');
      return KugouRoomTrackAccess._(
        permission,
        Duration(milliseconds: startMs < 0 ? 0 : startMs),
        endMs != null && endMs > 0 && endMs > startMs
            ? Duration(milliseconds: endMs)
            : null,
      );
    }
    return null;
  }
}

bool _sameRecording(
  String hash,
  String mix,
  String otherHash,
  String otherMix,
) {
  if (mix.isNotEmpty && mix != '0' && otherMix.isNotEmpty && otherMix != '0') {
    return mix == otherMix;
  }
  return hash.isNotEmpty && hash.toLowerCase() == otherHash.toLowerCase();
}

/// A room clock sample is scoped to the recording that the response confirms.
class KugouRoomPlaybackPoint {
  const KugouRoomPlaybackPoint._({
    required this.hash,
    required this.mixId,
    required this.playing,
    required this.position,
    required this.serverTime,
    required this.access,
  });

  final String hash, mixId;
  final bool playing;
  final Duration position;
  final int? serverTime;
  final KugouRoomTrackAccess? access;

  bool sameRecording(KugouRoomPlaybackPoint other) =>
      _sameRecording(hash, mixId, other.hash, other.mixId);

  bool matchesSong(TogetherSong song) =>
      _sameRecording(hash, mixId, song.hash, song.mixId) ||
      _sameRecording(hash, mixId, song.originalHash, song.mixId);

  static KugouRoomPlaybackPoint? read(Map<String, dynamic> data) {
    final progress = noticeMap(data['progress_info']);
    final hash = NoticeTarget.audioHash(progress['cur_song']);
    final mixId = NoticeTarget.identifier(progress['album_audio_id']);
    final elapsed = int.tryParse('${progress['progress']}');
    final pause = int.tryParse('${data['pause']}');
    if (hash.isEmpty ||
        elapsed == null ||
        elapsed < 0 ||
        (pause != 1 && pause != 2)) {
      return null;
    }
    return KugouRoomPlaybackPoint._(
      hash: hash,
      mixId: mixId,
      playing: pause == 1,
      position: Duration(seconds: elapsed.clamp(0, 864000)),
      serverTime: int.tryParse('${data['timestamp']}'),
      access: KugouRoomTrackAccess._read(data['songs_info'], hash, mixId),
    );
  }
}

/// Matches the observed clock rollover: the server subtracts the previous
/// track's limit and carries the excess into the next track. A fresh join
/// has no preceding sample. A separate seek breaks the rollover trajectory.
class KugouRoomCarriedProgress {
  const KugouRoomCarriedProgress._(this.first);

  final KugouRoomPlaybackPoint first;
  static const _tolerance = Duration(seconds: 4);
  static const _maximumGap = Duration(seconds: 12);

  static KugouRoomCarriedProgress? detect({
    required KugouRoomPlaybackPoint previous,
    required KugouRoomPlaybackPoint incoming,
    required Duration previousEnd,
  }) {
    final gap = _gap(previous, incoming);
    if (gap == null ||
        gap > _maximumGap ||
        !previous.playing ||
        !incoming.playing ||
        previous.sameRecording(incoming) ||
        previousEnd <= Duration.zero) {
      return null;
    }
    final remainder = previous.position + gap - previousEnd;
    if (remainder < const Duration(seconds: 12) ||
        (remainder - incoming.position).abs() > _tolerance) {
      return null;
    }
    return KugouRoomCarriedProgress._(incoming);
  }

  /// Keep the new clock at the song head while the host confirms a reset.
  /// A changed transport state or a later seek takes precedence immediately.
  Duration? correctedPosition(KugouRoomPlaybackPoint point) {
    final gap = _gap(first, point);
    if (gap == null ||
        gap > _maximumGap ||
        !point.playing ||
        !first.sameRecording(point) ||
        (first.position + gap - point.position).abs() > _tolerance) {
      return null;
    }
    return gap;
  }

  static Duration? _gap(
    KugouRoomPlaybackPoint previous,
    KugouRoomPlaybackPoint incoming,
  ) {
    final a = previous.serverTime;
    final b = incoming.serverTime;
    return a != null && b != null && a > 0 && b >= a
        ? Duration(seconds: b - a)
        : null;
  }
}
