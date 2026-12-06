import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/data/song_menu_details.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_song_artist_follow.dart';
import 'package:mesting_music/shared/models/track.dart';

const _owner = PlatformSession(userId: '12345', token: 'synthetic-test-only');
const _track = Track(
  id: 'kugou_0123456789abcdef0123456789abcdef',
  source: TrackSource.kugou,
  title: '本地合成歌曲',
  artist: '本地合成歌手',
  album: '',
  duration: Duration(minutes: 4),
  audioAsset: '',
  coverAsset: '',
  lyricsAsset: '',
);

void main() {
  test(
    'zero placeholder and empty singer list retain valid author identity',
    () async {
      final repository = SongMenuDetailsRepository(
        netease: (_, _) async => {},
        kugou: (path, _) async {
          expect(path, '/audio');
          return {
            'data': [
              {
                'hash': _track.id.substring(6),
                'singerinfo': [],
                'authors': [
                  {
                    'name': '',
                    'author_name': '本地合成歌手',
                    'id': 0,
                    'author_id': 3060,
                  },
                ],
              },
            ],
          };
        },
      );
      final details = await repository.load(
        _track,
        previous: SongMenuDetails.local(_track),
        only: SongDetailsSection.catalogue,
      );
      expect(details.artists.single.id, '3060');
      expect(details.artists.single.name, '本地合成歌手');
    },
  );

  for (final followed in [false, true]) {
    testWidgets('relationship label reflects confirmed state $followed', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            kugouSongArtistsProvider.overrideWith(
              (_, _) async => const [SongMenuPerson('本地合成歌手', id: '3060')],
            ),
            kugouSingerFollowingProvider.overrideWith((_, _) async => followed),
          ],
          child: const MaterialApp(
            home: Scaffold(body: KugouSongArtistFollow(track: _track)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(followed ? '已关注' : '关注'), findsOneWidget);
      expect(find.text('重试关注'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'retry reads an already-applied follow without duplicate writes',
    (tester) async {
      final paths = <String>[];
      final repository = KugouSocialRepository(
        KugouSocialApi(
          KugouOfficialApi(
            client: MockClient((request) async {
              paths.add(request.url.path);
              return http.Response(
                jsonEncode({
                  'status': 1,
                  'data': {'is_follow': 1},
                }),
                200,
              );
            }),
            currentIdentity: () => _owner,
            device: () async => {
              'mid': 'fixture',
              'uuid': 'fixture',
              'dfid': 'fixture',
            },
          ),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAccountProvider.overrideWithBuild((_, _) => _owner),
            kugouSocialRepositoryProvider.overrideWithValue(repository),
            kugouSongArtistsProvider.overrideWith(
              (_, _) async => const [SongMenuPerson('本地合成歌手', id: '3060')],
            ),
            kugouSingerFollowingProvider.overrideWith((_, _) async => false),
          ],
          child: const MaterialApp(
            home: Scaffold(body: KugouSongArtistFollow(track: _track)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('关注'));
      await tester.pumpAndSettle();
      expect(paths, ['/followservice/v1/get_follow_info']);
      expect(tester.takeException(), isNull);
    },
  );
}
