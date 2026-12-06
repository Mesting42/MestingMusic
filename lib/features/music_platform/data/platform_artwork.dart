import 'dart:collection';
import '../../../core/cache/browse_response_cache.dart';
import 'dart:async';

import '../../../shared/models/track.dart';
import '../../../shared/utils/media_uri.dart';
import '../netease/netease_music_repository.dart';
import 'music_platform_api.dart';
import 'platform_song_identity.dart';

/// The upstream endpoints use different cover keys and sometimes return a bare
/// filename in `img` before a usable URL in `sizable_cover`. Pick a valid URL,
/// never the first nonempty value. Preserve HTTP: some Kugou CDNs lack TLS.
class PlatformArtwork {
  static String normalize(Object? value) {
    if (value is! String) return '';
    var text = value.trim().replaceAll(
      RegExp(r'\{size\}|%7Bsize%7D', caseSensitive: false),
      '400',
    );
    if (text.startsWith('//')) text = 'https:$text';
    final uri = Uri.tryParse(text);
    return uri != null &&
            const {'http', 'https'}.contains(uri.scheme) &&
            uri.host.isNotEmpty
        ? uri.toString()
        : '';
  }

  /// Artist rows carry their own avatar. Inspect only that record so a song
  /// or album included in the response cannot become the artist's portrait.
  static String artistPortrait(Map<String, dynamic> artist) {
    for (final key in const [
      'Avatar',
      'sizable_avatar',
      'imgurl',
      'ImgUrl',
      'img',
      'pic',
      'cover',
      'image',
      'Image',
    ]) {
      final url = normalize(artist[key]);
      if (url.isNotEmpty) return normalizeArtworkUri(url);
    }
    return '';
  }

  static String fromPayload(Object? value, [int depth = 0]) {
    if (depth > 7) return '';
    if (value is List) {
      for (final row in value) {
        final result = fromPayload(row, depth + 1);
        if (result.isNotEmpty) return result;
      }
    } else if (value is Map) {
      for (final key in const [
        'sizable_cover',
        'album_sizable_cover',
        'AlbumCover',
        'Cover',
        'Image',
        'ImgUrl',
        'imgurl',
        'img',
        'pic',
        'cover',
        'image',
        'image_320',
        'cover_pic',
        'union_cover',
        'album_img',
        'album_cover',
        'theme_cover',
        'theme_image',
        'scene_cover',
      ]) {
        final result = normalize(value[key]);
        if (result.isNotEmpty) return result;
      }
      for (final key in const [
        'album_info',
        'albuminfo',
        'audio_info',
        'song_info',
        'base',
        'audio',
        'rec_song_info',
        'trans_param',
        'data',
        'info',
        'list',
        'songs',
      ]) {
        final result = fromPayload(value[key], depth + 1);
        if (result.isNotEmpty) return result;
      }
    }
    return '';
  }
}

/// Read-only, bounded metadata repair for visible songs, including old saved
/// rows. Coalesce requests and cache successful covers, not temporary failures.
/// This repository is independent of widgets, playback and cloud mutations.
class PlatformArtworkRepository {
  PlatformArtworkRepository(this.api, {this.netease});
  final MusicPlatformApi api;
  final NeteaseMusicRepository? netease;
  final _cache = <String, String>{};
  final _pending = <String, Future<String>>{};
  final _waiting = Queue<Completer<void>>();
  int _active = 0;

  Future<void> _acquire() async {
    if (_active < 3) {
      _active++;
      return;
    }
    final waiter = Completer<void>();
    _waiting.add(waiter);
    await waiter.future;
  }

  void _release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
    } else {
      _active--;
    }
  }

  Future<String> resolve(Track track, {bool refresh = false}) {
    final id = lookupId(track);
    if (id == null) {
      return Future.value(track.coverAsset);
    }
    final key = '${track.source.name}:$id';
    final cached = _cache.remove(key);
    if (!refresh && cached != null && !BrowseResponseCache.observing) {
      _cache[key] = cached;
      return Future.value(cached);
    }
    return _pending.putIfAbsent(
      key,
      () => _load(track, id, key, refresh).whenComplete(() {
        _pending.remove(key);
      }),
    );
  }

  /// A new outgoing message can already have the exact recording's public
  /// cover on the source page. Reuse it locally without changing the wire DTO.
  void rememberKugouCover(Track track) {
    if (track.source != TrackSource.kugou) return;
    final id = lookupId(track);
    final cover = PlatformArtwork.normalize(track.coverAsset);
    if (id != null && cover.isNotEmpty) _remember('kugou:$id', cover);
  }

  void _remember(String key, String cover) {
    _cache.remove(key);
    _cache[key] = cover;
    if (_cache.length > 256) _cache.remove(_cache.keys.first);
  }

  static String? lookupId(Track track) {
    if (track.source == TrackSource.kugou && track.id.startsWith('kugou_')) {
      final hash = track.id.substring(6).toLowerCase();
      return hash.isEmpty ? null : hash;
    }
    if (track.source == TrackSource.netease) {
      final value = track.platformSongId.trim().isNotEmpty
          ? track.platformSongId
          : track.id;
      try {
        return NeteaseMusicRepository.songId(value.trim());
      } on MusicPlatformException {
        return null;
      }
    }
    return null;
  }

  Future<String> _load(Track track, String id, String key, bool refresh) async {
    await _acquire();
    try {
      Future<String> read() async {
        if (track.source == TrackSource.kugou) {
          // A failed CDN URL may be repeated by the hash endpoint. Try a
          // separately indexed catalogue cover before retrying that same URL.
          if (refresh) {
            final cover = await _kugouSearchCover(track, id);
            if (cover.isNotEmpty) return cover;
          }
          final cover = await _kugouAudioCover(track, id);
          if (cover.isNotEmpty || refresh) return cover;
          return _kugouSearchCover(track, id);
        }
        final music = netease;
        if (music == null) return '';
        final payload = await music.call('/song/detail', {
          'ids': [id],
        });
        return NeteaseMusicRepository.tracks(payload['songs'])
                .where((song) => song.platformSongId == id)
                .firstOrNull
                ?.coverAsset ??
            '';
      }

      final cover = await (refresh ? BrowseResponseCache.live(read) : read());
      if (cover.isNotEmpty) _remember(key, cover);
      return cover;
    } on Object {
      // Artwork failure must never turn a playable song into an audio error.
      return '';
    } finally {
      _release();
    }
  }

  Future<String> _kugouAudioCover(Track track, String hash) async {
    try {
      final payload = await api.get('/audio', query: {'hash': hash});
      final data = payload['data'];
      final object = MusicPlatformApi.objectMap(data);
      final rows = object['list'] ?? object['songs'] ?? data;
      final records = rows is List ? rows : [data ?? payload];
      for (final raw in records) {
        final row = MusicPlatformApi.objectMap(raw);
        final matches = PlatformSongIdentity.matchesKugouRecording(
          row,
          hash,
          track.platformSongId,
        );
        // A single unlabelled response is scoped by the exact hash request.
        if (!matches &&
            (records.length != 1 || PlatformSongIdentity.hasKugouHash(row))) {
          continue;
        }
        final album = MusicPlatformApi.objectMap(row['album_info']);
        final cover = PlatformArtwork.fromPayload(album);
        if (cover.isNotEmpty) return cover;
        final direct = PlatformArtwork.fromPayload(row);
        if (direct.isNotEmpty) return direct;
        final base = MusicPlatformApi.objectMap(row['base']);
        final albumId =
            '${album['album_id'] ?? album['id'] ?? row['album_id'] ?? base['album_id'] ?? ''}';
        if ((int.tryParse(albumId) ?? 0) <= 0) continue;
        final detail = await api.get(
          '/album/detail',
          query: {'album_id': albumId},
        );
        final detailRecords = detail['data'];
        final albums = detailRecords is List ? detailRecords : [detailRecords];
        for (final entry in albums) {
          final item = MusicPlatformApi.objectMap(entry);
          final actual = '${item['album_id'] ?? item['id'] ?? ''}';
          if (actual == albumId || (actual.isEmpty && albums.length == 1)) {
            final artwork = PlatformArtwork.fromPayload(item);
            if (artwork.isNotEmpty) return artwork;
          }
        }
      }
    } on Object {
      // A failed read is uncached. Exact search can still repair this card.
    }
    return '';
  }

  Future<String> _kugouSearchCover(Track track, String hash) async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(hash)) return '';
    final keywords = String.fromCharCodes(
      '${track.artist} ${track.title}'.trim().runes.take(240),
    );
    if (keywords.isEmpty) return '';
    try {
      final payload = await api.get(
        '/search',
        query: {
          'keywords': keywords,
          'type': 'song',
          'page': '1',
          'pagesize': '30',
        },
      );
      final data = MusicPlatformApi.objectMap(payload['data']);
      final rows = data['lists'];
      if (rows is! List) return '';
      for (final row in PlatformSongIdentity.kugouSearchRecordings(rows)) {
        if (!PlatformSongIdentity.matchesKugouRecording(
          row,
          hash,
          track.platformSongId,
        )) {
          continue;
        }
        final cover = PlatformArtwork.fromPayload(row);
        if (cover.isNotEmpty) return cover;
      }
    } on Object {
      // Keep the song usable when the cover service cannot resolve it.
    }
    return '';
  }
}
