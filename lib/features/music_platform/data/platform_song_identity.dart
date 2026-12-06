/// The concept API identifies an album recording with mixsongid, while audio
/// playback uses a hash. Keep these identities distinct and ignore zero IDs.
class PlatformSongIdentity {
  static String fromPayload(Object? value, [int depth = 0]) {
    // A generic audio_id can identify the work rather than its album recording.
    // Search every structured node for a real mixsongid before legacy aliases.
    final specific = albumRecording(value, depth);
    return specific.isNotEmpty ? specific : _find(value, depth, true);
  }

  static String albumRecording(Object? value, [int depth = 0]) =>
      _find(value, depth, false);

  static String _find(Object? value, int depth, bool legacy) {
    if (depth > 7) return '';
    if (value is List) {
      for (final row in value) {
        final id = _find(row, depth + 1, legacy);
        if (id.isNotEmpty) return id;
      }
    } else if (value is Map) {
      for (final key in [
        'album_audio_id',
        'albumAudioId',
        'AlbumAudioID',
        'MixSongID',
        'mixsongid',
        'mix_song_id',
        'add_mixsongid',
        'album_audio_id2',
        if (legacy) 'Audioid',
        if (legacy) 'audio_id',
      ]) {
        final id = '${value[key] ?? ''}'.trim();
        if ((int.tryParse(id) ?? 0) > 0) return id;
      }
      for (final key in [
        'data',
        'audio_info',
        'base',
        'info',
        'list',
        'songs',
        'song_info',
        'audio',
        'album_info',
      ]) {
        final id = _find(value[key], depth + 1, legacy);
        if (id.isNotEmpty) return id;
      }
    }
    return '';
  }

  /// Match only the exact recording, including known encodings of its audio.
  static bool matchesKugouRecording(
    Map<String, dynamic> row,
    String hash,
    String recording,
  ) {
    final id = albumRecording(row);
    if (recording.isNotEmpty && recording == id) return true;
    return hash.isNotEmpty && _hashes(row).contains(hash.toLowerCase());
  }

  static Iterable<String> _hashes(Map row, [int depth = 0]) sync* {
    for (final key in const [
      'FileHash',
      'HQFileHash',
      'SQFileHash',
      'ResFileHash',
      'SuperFileHash',
      'hash',
      'filehash',
      'audio_hash',
      'hash_128',
      'Hash128',
      'sd_hash',
      'ogg_128_hash',
      'ogg_320_hash',
      'hash_multitrack',
    ]) {
      final value = row[key];
      if (value is String && value.isNotEmpty) yield value.trim().toLowerCase();
    }
    if (depth < 3) {
      for (final key in const [
        'base',
        'audio_info',
        'song_info',
        'trans_param',
      ]) {
        final child = row[key];
        if (child is Map) yield* _hashes(child, depth + 1);
      }
    }
  }

  static bool hasKugouHash(Map<String, dynamic> row) => _hashes(row).isNotEmpty;

  /// Grouped search alternates carry their own recording identity and metadata.
  static Iterable<Map<String, dynamic>> kugouSearchRecordings(
    List<dynamic> rows, [
    int depth = 0,
  ]) sync* {
    for (final raw in rows) {
      if (raw is! Map<String, dynamic>) continue;
      yield raw;
      if (depth < 3 && raw['Grp'] is List) {
        yield* kugouSearchRecordings(raw['Grp'] as List, depth + 1);
      }
    }
  }
}
