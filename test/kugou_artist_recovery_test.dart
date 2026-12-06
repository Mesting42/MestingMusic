import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/song_menu_details.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_song_artist_follow.dart';
import 'package:mesting_music/shared/models/track.dart';

const _track = Track(
  id: 'kugou_0123456789abcdef0123456789abcdef',
  source: TrackSource.kugou,
  title: 'Take me hand',
  artist: 'DAISHI DANCE / Cécile Corbel',
  album: '',
  duration: Duration(minutes: 4),
  audioAsset: '',
  coverAsset: '',
  lyricsAsset: '',
);
const _owner = PlatformSession(userId: '7', token: 'synthetic-only');
const _failure = KugouOfficialException('歌手资料读取未完成，请稍后重试');
const _notice = ValueKey('apple-status-notice');

Future<SongMenuDetails> _load(SongDetailsCall call) =>
    SongMenuDetailsRepository(netease: (_, _) async => {}, kugou: call).load(
      _track,
      previous: SongMenuDetails.local(_track),
      only: SongDetailsSection.catalogue,
    );

void main() {
  test('a singular singer object retains its returned identity', () async {
    final result = await _load((path, _) async {
      expect(path, '/audio');
      return {
        'data': {
          'hash': _track.id.substring(6),
          'singer': {'singer_name': 'DAISHI DANCE', 'singer_id': 123},
        },
      };
    });
    expect(result.artists.single.id, '123');
    expect(result.artists.single.name, 'DAISHI DANCE');
  });
  for (final alias in ['SingerId', 'SingerID', 'AuthorId']) {
    test(
      'catalogue accepts returned singer name and identity $alias',
      () async {
        final result = await _load((path, _) async {
          expect(path, '/audio');
          return {
            'data': [
              {
                'hash': _track.id.substring(6),
                'Singers': [
                  {'SingerName': 'DAISHI DANCE', 'id': 0, alias: 123},
                  {'AuthorName': 'Cécile Corbel', alias: 456},
                ],
              },
            ],
          };
        });
        expect(result.artists.map((artist) => artist.id), ['123', '456']);
        expect(result.artists.map((artist) => artist.name), [
          'DAISHI DANCE',
          'Cécile Corbel',
        ]);
      },
    );
  }

  test(
    'title fallback recovers collaborators only from the exact recording',
    () async {
      final queries = <String>[];
      final result = await _load((path, query) async {
        if (path == '/audio') return {};
        queries.add('${query['keywords']}');
        return {
          'data': {
            'lists': [
              {
                'FileHash': 'ffffffffffffffffffffffffffffffff',
                'SongName': _track.title,
                'Singers': [
                  {'name': 'Wrong recording', 'id': 999},
                ],
              },
              if (query['keywords'] == _track.title)
                {
                  'FileHash': _track.id.substring(6).toUpperCase(),
                  'Singers': [
                    {'SingerName': 'DAISHI DANCE', 'SingerId': 123},
                    {'SingerName': 'Cécile Corbel', 'SingerId': 456},
                  ],
                },
            ],
          },
        };
      });
      expect(queries, ['${_track.artist} ${_track.title}', _track.title]);
      expect(result.artists.map((artist) => artist.id), ['123', '456']);
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'background metadata failure is quiet and explicit retry reports once on $platform',
      (tester) async {
        var reads = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              platformAccountProvider.overrideWithBuild((_, _) => _owner),
              kugouSongArtistsProvider.overrideWith((_, _) async {
                reads++;
                throw _failure;
              }),
            ],
            child: const MaterialApp(
              home: Scaffold(body: KugouSongArtistFollow(track: _track)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 12));
        await tester.pumpAndSettle();
        expect(reads, 1);
        expect(find.byKey(_notice), findsNothing);
        await tester.tap(find.text('关注'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(reads, 2);
        expect(find.byKey(_notice), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant({platform}),
    );
  }

  testWidgets(
    'failed relationship read retries without turning an unknown state into a follow',
    (tester) async {
      var reads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            kugouSongArtistsProvider.overrideWith(
              (_, _) async => const [SongMenuPerson('Singer', id: '123')],
            ),
            kugouSingerFollowingProvider.overrideWith((_, _) async {
              if (++reads == 1) {
                throw const KugouOfficialException('酷狗未确认这次操作（错误码 20006）');
              }
              return true;
            }),
          ],
          child: const MaterialApp(
            home: Scaffold(body: KugouSongArtistFollow(track: _track)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(_notice), findsNothing);
      expect(find.text('重试'), findsOneWidget);
      // No social repository override: a mistaken write would invoke a real
      // dependency and fail this test. Only the relationship reader may run.
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('已关注'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late catalogue retry cannot open a previous song after track changes',
    (tester) async {
      final retry = Completer<List<SongMenuPerson>>();
      var reads = 0;
      var track = _track;
      late StateSetter update;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAccountProvider.overrideWithBuild((_, _) => _owner),
            kugouSongArtistsProvider.overrideWith((_, value) async {
              if (value != _track || ++reads == 1) throw _failure;
              return retry.future;
            }),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  return KugouSongArtistFollow(track: track);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('关注'));
      await tester.pump();
      update(
        () => track = Track.fromJson({
          ..._track.toJson(),
          'id': 'kugou_ffffffffffffffffffffffffffffffff',
        }),
      );
      await tester.pumpAndSettle();
      retry.complete(const [SongMenuPerson('Previous singer', id: '123')]);
      await tester.pumpAndSettle();
      expect(find.text('Previous singer'), findsNothing);
      expect(find.byKey(_notice), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
