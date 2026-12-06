import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_history_codec.dart';
import 'package:mesting_music/features/queue/kugou_queue_history.dart';
import 'package:mesting_music/shared/models/track.dart';

void main() {
  test(
    'official history keeps the exact recording and nested catalog data',
    () {
      final rows = parseKugouHistory({
        'status': 1,
        'data': {
          'songs': [
            {
              'mxid': 815472053,
              'pc': 2,
              'ot': 1754321000,
              'info': {
                'hash': 'D97DC27376D8FEDCAAF0C48A9A6C45C0',
                'name': '大眠 (鼓点节奏版)',
                'singername': 'DJ九局',
                'timelen': 170000,
                'cover': 'https://imge.kugou.com/stdmusic/{size}/cover.jpg',
              },
            },
          ],
        },
      });
      final song = rows.single;
      expect(song.recordingId, '815472053');
      expect(song.hash, 'D97DC27376D8FEDCAAF0C48A9A6C45C0');
      expect(song.artist, 'DJ九局');
      expect(song.durationMs, 170000);
      expect(song.cover, contains('/{size}/cover.jpg'));
      expect(song.timeSeconds, 1754321000);
      expect(song.playCount, 2);
    },
  );

  test(
    'resume retains catalog identity, order and selected track without streams',
    () {
      Track track(String hash, String mixId) => Track(
        id: 'kugou_$hash',
        title: 'Fixture $mixId',
        artist: 'Fixture artist',
        album: '',
        duration: Duration.zero,
        audioAsset: 'https://fixture.invalid/stream?token=fixture-stream-token',
        audioHeaders: const {'Authorization': 'fixture-header'},
        coverAsset: '',
        lyricsAsset: '',
        source: TrackSource.kugou,
        platformSongId: mixId,
      );
      final tracks = [track('a' * 32, '1'), track('b' * 32, '2')];
      final entry = KugouQueueHistoryEntry(
        collection: (id: 'kg:fixture', title: 'Fixture playlist', cover: ''),
        tracks: tracks,
        currentId: tracks.last.id,
      );
      final stored = jsonEncode(entry.toJson());
      expect(stored, isNot(contains('fixture-stream-token')));
      expect(stored, isNot(contains('fixture-header')));
      final resumed = KugouQueueHistoryEntry.fromJson(stored)!;
      expect(resumed.tracks.map((row) => row.platformSongId), ['1', '2']);
      expect(resumed.current.platformSongId, '2');
      expect(resumed.title, 'Fixture playlist');
      expect(KugouQueueHistoryEntry.fromJson('{'), isNull);
    },
  );
}
