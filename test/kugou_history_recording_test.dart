import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_history_recording.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';

const _fact = OfficialHistoryFact('815472053', 3, 1794840000);
const _hash = 'D97DC27376D8FEDCAAF0C48A9A6C45C0';

Future<Map<String, dynamic>> _fixture(String name) async =>
    jsonDecode(await File('test/fixtures/$name.json').readAsString())
        as Map<String, dynamic>;

void main() {
  test(
    'bare official mxid resolves through exact public catalogue identity',
    () async {
      final calls = <String>[];
      final repository = KugouHistoryRecordingRepository((path, query) async {
        calls.add(path);
        if (path == '/krm/audio') {
          expect(query, {
            'album_audio_id': '815472053',
            'fields': 'base,album_info',
          });
          // Reduced from anonymous-sample-krm-base.json. No account or stream.
          return _fixture('kugou143-history-recording');
        }
        expect(query['keywords'], 'DJ九局 大眠 (鼓点节奏版)');
        return _fixture('kugou143-song-artists');
      });
      final track = await repository.resolve(_fact);
      expect(calls, ['/krm/audio', '/search']);
      expect(track.id.toUpperCase(), 'KUGOU_$_hash');
      expect(track.platformSongId, _fact.recordingId);
      expect(track.title, '大眠 (鼓点节奏版)');
      expect(track.artist, 'DJ九局');
      expect(track.audioAsset, startsWith('mesting-platform://kugou/'));
      expect(track.audioOrigin, isNull);
    },
  );

  test(
    'a known history hash needs no lookup and creates no listening origin',
    () async {
      final repository = KugouHistoryRecordingRepository((_, _) async {
        fail('A known history hash must not resolve an audio URL or search');
      });
      final track = await repository.resolve(
        const OfficialHistoryFact(
          '815472053',
          3,
          1794840000,
          hash: _hash,
          title: '大眠',
        ),
      );
      expect(track.id, 'kugou_$_hash');
      expect(track.audioOrigin, isNull);
    },
  );

  test(
    'same-name and generic work IDs never substitute another recording',
    () async {
      for (final row in [
        {'MixSongID': '999', 'FileHash': _hash, 'SongName': '大眠'},
        {'audio_id': '815472053', 'FileHash': _hash, 'SongName': '大眠'},
        {'MixSongID': '815472053', 'FileHash': 'invalid', 'SongName': '大眠'},
      ]) {
        final repository = KugouHistoryRecordingRepository((path, _) async {
          if (path == '/krm/audio')
            return _fixture('kugou143-history-recording');
          return {
            'data': {
              'lists': [row],
            },
          };
        });
        await expectLater(
          repository.resolve(_fact),
          throwsA(isA<MusicPlatformException>()),
        );
      }
    },
  );

  test('mismatched catalogue identity cannot provide a search hint', () async {
    final repository = KugouHistoryRecordingRepository((path, _) async {
      expect(path, '/krm/audio');
      return {
        'data': [
          {
            'base': {
              'album_audio_id': 999,
              'songname': 'another recording',
              'author_name': 'another artist',
            },
          },
        ],
      };
    });
    await expectLater(
      repository.resolve(_fact),
      throwsA(isA<MusicPlatformException>()),
    );
  });

  test(
    'failed secondary metadata can use the existing title with exact-ID search',
    () async {
      final repository = KugouHistoryRecordingRepository((path, _) async {
        if (path == '/krm/audio')
          throw const SocketException('synthetic failure');
        return _fixture('kugou143-song-artists');
      });
      final track = await repository.resolve(
        const OfficialHistoryFact(
          '815472053',
          3,
          1794840000,
          title: '大眠 (鼓点节奏版)',
          artist: 'DJ九局',
        ),
      );
      expect(track.platformSongId, '815472053');
    },
  );

  test('an unavailable recording stays retryable', () async {
    var attempt = 0;
    final repository = KugouHistoryRecordingRepository((path, _) async {
      if (path == '/krm/audio') return _fixture('kugou143-history-recording');
      if (++attempt == 1)
        return {
          'data': {'lists': []},
        };
      return _fixture('kugou143-song-artists');
    });
    await expectLater(
      repository.resolve(_fact),
      throwsA(isA<MusicPlatformException>()),
    );
    expect((await repository.resolve(_fact)).platformSongId, '815472053');
  });
}
