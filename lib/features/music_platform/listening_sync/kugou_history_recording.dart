import '../../../shared/models/track.dart';
import '../data/embedded_kugou_music_source.dart';
import '../data/music_platform_api.dart';
import '../data/platform_artwork.dart';
import '../data/platform_song_identity.dart';
import 'listening_sync_models.dart';

typedef KugouHistoryMetadataCall =
    Future<Map<String, dynamic>> Function(
      String path,
      Map<String, String> query,
    );

/// Converts an official history identity into catalogue metadata, never an
/// audio URL or a listening event. A title is only a search hint: the result
/// must carry the exact album-recording ID before its hash can be used.
class KugouHistoryRecordingRepository {
  const KugouHistoryRecordingRepository(this.call);
  final KugouHistoryMetadataCall call;
  static final _hash = RegExp(r'^[a-fA-F0-9]{32}$');

  Future<Track> resolve(OfficialHistoryFact fact) async {
    if (!RegExp(r'^[1-9]\d*$').hasMatch(fact.recordingId)) {
      throw const MusicPlatformException('这条足迹没有有效的歌曲编号');
    }
    if (_hash.hasMatch(fact.hash)) return _fromFact(fact, fact.hash);

    var title = fact.title.trim();
    var artist = fact.artist.trim();
    var cover = fact.cover;
    // get_songs may return only mxid/ot/pc. The existing /krm/audio adapter
    // translates this identity to /kmr/v2/audio entity_id. `base,album_info`
    // is a field set verified in the retained anonymous 20.8.8 sample.
    try {
      final response = await call('/krm/audio', {
        'album_audio_id': fact.recordingId,
        'fields': 'base,album_info',
      });
      final data = response['data'];
      for (final row in (data is List ? data : [data]).whereType<Map>()) {
        if (PlatformSongIdentity.albumRecording(row) != fact.recordingId) {
          continue;
        }
        final base = row['base'] is Map ? row['base'] as Map : row;
        title = _text(base['songname']).isNotEmpty
            ? _text(base['songname'])
            : title;
        artist = _text(base['author_name']).isNotEmpty
            ? _text(base['author_name'])
            : artist;
        final image = PlatformArtwork.fromPayload(row);
        if (image.isNotEmpty) cover = image;
        break;
      }
    } on Object {
      // A history row with existing display metadata can still be resolved
      // through exact-ID search if the secondary catalogue read is unavailable.
      // The credential-bound call also checks account ownership at each step.
    }
    if (title.isEmpty) {
      throw const MusicPlatformException('这条足迹的歌曲资料暂不可用，请重试');
    }
    final response = await call('/search', {
      'keywords': '$artist $title'.trim(),
      'type': 'song',
      'page': '1',
      'pagesize': '30',
    });
    final data = response['data'];
    final rows = data is Map ? data['lists'] : null;
    if (rows is List) {
      for (final raw in rows.whereType<Map>()) {
        if (PlatformSongIdentity.albumRecording(raw) != fact.recordingId) {
          continue;
        }
        final row = Map<String, dynamic>.from(raw);
        final track = EmbeddedKugouMusicSource.platformTrack({
          ...row,
          if (row['Singers'] is List) 'singerinfo': row['Singers'],
        });
        if (track == null ||
            !track.id.startsWith('kugou_') ||
            !_hash.hasMatch(track.id.substring(6))) {
          continue;
        }
        return Track(
          id: track.id,
          title: track.title.isEmpty ? title : track.title,
          artist: track.artist.isEmpty ? artist : track.artist,
          album: track.album,
          duration: track.duration > Duration.zero
              ? track.duration
              : Duration(milliseconds: fact.durationMs),
          audioAsset: 'mesting-platform://kugou/${track.id}',
          coverAsset: track.coverAsset.isEmpty
              ? PlatformArtwork.normalize(cover)
              : track.coverAsset,
          lyricsAsset: '',
          source: TrackSource.kugou,
          provider: '酷狗音乐',
          platformSongId: fact.recordingId,
        );
      }
    }
    throw const MusicPlatformException('暂未找到这条足迹对应的录音，请稍后重试');
  }

  static String _text(Object? value) =>
      value is String || value is num ? '$value'.trim() : '';

  static Track _fromFact(OfficialHistoryFact fact, String hash) => Track(
    id: 'kugou_$hash',
    title: fact.title.isEmpty ? '酷狗歌曲 ${fact.recordingId}' : fact.title,
    artist: fact.artist,
    album: '',
    duration: Duration(milliseconds: fact.durationMs),
    audioAsset: 'mesting-platform://kugou/kugou_$hash',
    coverAsset: PlatformArtwork.normalize(fact.cover),
    lyricsAsset: '',
    source: TrackSource.kugou,
    provider: '酷狗音乐',
    platformSongId: fact.recordingId,
  );
}
