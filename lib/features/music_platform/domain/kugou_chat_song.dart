import 'dart:convert';

import '../../../shared/models/track.dart';
import '../data/platform_artwork.dart';

/// The ordinary official chat serializes a song with type 251 and a nested
/// `data` object (t00.y). Keep the catalogue identity separate from media URLs.
class KugouChatSong {
  const KugouChatSong._(this.hash, this.title, this.artist, this.data);

  static const type = 251;
  final String hash, title, artist;
  final Map<String, Object?> data;

  /// Resolution uses the normal Kugou playback entry point, so a received
  /// message cannot supply an arbitrary audio URL or stale account headers.
  Track get track => Track(
    id: 'kugou_$hash',
    title: title,
    artist: artist,
    album: '',
    // KGSong.Ka stores this value directly and divides by 1000 for its
    // bitrate/size estimate. The chat field therefore uses milliseconds.
    duration: Duration(milliseconds: _durationMilliseconds(data['duration'])),
    audioAsset: 'mesting-platform://kugou/kugou_$hash',
    coverAsset: PlatformArtwork.fromPayload(data),
    lyricsAsset: '',
    source: TrackSource.kugou,
    provider: '酷狗',
    platformSongId: _positiveId(data['mixId']),
  );

  static KugouChatSong? fromTrack(Track track) {
    if (track.source != TrackSource.kugou || !track.id.startsWith('kugou_')) {
      return null;
    }
    final hash = track.id.substring('kugou_'.length);
    return fromPayload(type, {
      'data': {
        'songid': hash,
        'songname': track.title,
        'singername': track.artist,
        'filename': '${track.artist} - ${track.title}',
        // Track stores catalogue identity without the official KGSong flags.
        // Zero is the model's unclassified value. Do not infer provider rights.
        'classmapattr0': 0,
        'provider': 0,
        if (track.duration.inMilliseconds > 0)
          'duration': track.duration.inMilliseconds,
        if (_positiveId(track.platformSongId).isNotEmpty)
          'mixId': int.parse(track.platformSongId),
      },
    });
  }

  static KugouChatSong? fromPayload(
    int? messageType,
    Map<String, dynamic> payload,
  ) {
    if (messageType != type) return null;
    Object? value = payload['data'];
    // Persisted/sync envelopes can retain the original nested JSON spelling.
    if (value is String && value.length <= 32768) {
      try {
        value = jsonDecode(value);
      } on FormatException {
        return null;
      }
    }
    if (value is! Map) return null;
    final data = Map<String, Object?>.fromEntries(
      value.entries
          .where((entry) => entry.key is String)
          .map((entry) => MapEntry(entry.key as String, entry.value)),
    );
    final hash = '${data['songid'] ?? ''}'.trim();
    final title = '${data['songname'] ?? ''}'.trim();
    final artist = '${data['singername'] ?? ''}'.trim();
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(hash) ||
        title.isEmpty ||
        title.length > 500 ||
        artist.length > 500) {
      return null;
    }
    return KugouChatSong._(hash, title, artist, Map.unmodifiable(data));
  }

  static String _positiveId(Object? value) {
    final id = '${value ?? ''}'.trim();
    return RegExp(r'^[0-9]+$').hasMatch(id) && (int.tryParse(id) ?? 0) > 0
        ? id
        : '';
  }

  static int _durationMilliseconds(Object? value) {
    final milliseconds = int.tryParse('$value') ?? 0;
    return milliseconds > 0 ? milliseconds : 0;
  }
}
