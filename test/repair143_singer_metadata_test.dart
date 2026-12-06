import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_singer_follow.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/song_menu_details.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/shared/models/track.dart';

const _owner = PlatformSession(userId: '100', token: 'synthetic-only');
const _track = Track(
  id: 'kugou_d97dc27376d8fedcaaf0c48a9a6c45c0',
  title: '大眠 (鼓点节奏版)',
  artist: 'DJ九局',
  album: '',
  duration: Duration(seconds: 170),
  audioAsset: '',
  coverAsset: '',
  lyricsAsset: '',
  source: TrackSource.kugou,
  platformSongId: '815472053',
);

Future<SongMenuDetails> _details(
  Map<String, dynamic> search, {
  Track track = _track,
}) =>
    SongMenuDetailsRepository(
      netease: (_, _) => throw StateError('Unexpected NetEase query'),
      kugou: (path, query) async {
        if (path == '/audio') {
          throw const FormatException('Legacy catalogue unavailable');
        }
        expect(path, '/search');
        expect(query['keywords'], contains(track.title));
        return search;
      },
    ).load(
      track,
      previous: SongMenuDetails.local(track),
      only: SongDetailsSection.catalogue,
    );

void main() {
  for (final identity in [
    ('85852CFBFF0C3E4F35985C5706FEFA3D', '27663257'),
    ('C359F8BA6E41014DC76DB72CBD527C73', '27663257'),
    ('FE9D670C3583B7D0A36CDCCA97F581F9', ''),
    ('32E9E24ACBDD64CEC73373B2C008F64E', '298691834'),
    ('FD31A7160CE310536FEB56FB68707793', ''),
  ]) {
    test(
      'Daoxiang compilation finds its own grouped singer ${identity.$1}',
      () async {
        // The anonymous response keeps the original release at lists[0] and
        // the photographed compilation at lists[0].Grp[0]. No account was used.
        final fixture =
            jsonDecode(
                  await File(
                    'test/fixtures/kugou144-daoxiang-artists.json',
                  ).readAsString(),
                )
                as Map<String, dynamic>;
        final track = Track.fromJson({
          ..._track.toJson(),
          'id': 'kugou_${identity.$1.toLowerCase()}',
          'platformSongId': identity.$2,
          'title': '稻香',
          'artist': '周杰伦',
          'album': '巨星金曲',
        });
        final requests = <String>[];
        final details =
            await SongMenuDetailsRepository(
              netease: (_, _) => throw StateError('Unexpected NetEase query'),
              kugou: (path, _) async {
                requests.add(path);
                if (path == '/audio') {
                  return Map<String, dynamic>.from(fixture['audio'] as Map);
                }
                expect(path, '/search');
                return Map<String, dynamic>.from(fixture['search'] as Map);
              },
            ).load(
              track,
              previous: SongMenuDetails.local(track),
              only: SongDetailsSection.catalogue,
            );
        expect(details.artists.single.name, '周杰伦');
        expect(details.artists.single.id, '3520');
        expect(details.failed, isEmpty);
        expect(requests, ['/audio', '/search']);
      },
    );
  }

  test(
    'a matching group does not inherit its parent singer identity',
    () async {
      final details = await _details({
        'data': {
          'lists': [
            {
              'FileHash': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
              'MixSongID': '999',
              'Singers': [
                {'name': 'Unrelated', 'id': 99},
              ],
              'Grp': [
                {
                  'FileHash': _track.id.substring(6),
                  'MixSongID': _track.platformSongId,
                  'Singers': [],
                },
              ],
            },
          ],
        },
      });
      expect(details.artists.single.id, isEmpty);
      expect(details.failed, contains(SongDetailsSection.catalogue));
    },
  );

  test(
    'reported recording recovers its singer from the actual public response shape',
    () async {
      // This reduced, credential-free fixture comes from the anonymous public
      // response retained in queue143-research/anonymous-sample-search.json.
      final payload =
          jsonDecode(
                await File(
                  'test/fixtures/kugou143-song-artists.json',
                ).readAsString(),
              )
              as Map<String, dynamic>;
      final details = await _details(payload);
      expect(details.artists.single.name, 'DJ九局');
      expect(details.artists.single.id, '17715830');
      expect(details.failed, isEmpty);
    },
  );

  test(
    'a same-name search result cannot attach another recording singer',
    () async {
      final details = await _details({
        'data': {
          'lists': [
            {
              'FileHash': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
              'MixSongID': '999',
              'SongName': _track.title,
              'Singers': [
                {'name': 'DJ九局', 'id': 99},
              ],
            },
          ],
        },
      });
      expect(details.artists.single.id, isEmpty);
      expect(details.failed, contains(SongDetailsSection.catalogue));
    },
  );

  test(
    'older tracks without mix IDs match their exact high-quality hash',
    () async {
      final payload =
          jsonDecode(
                await File(
                  'test/fixtures/kugou143-song-artists.json',
                ).readAsString(),
              )
              as Map<String, dynamic>;
      final track = Track.fromJson({
        ..._track.toJson(),
        'id': 'kugou_828aae0d1b79e65fe1411d76fd62a85f',
        'platformSongId': '',
      });
      final details = await _details(payload, track: track);
      expect(details.artists.single.id, '17715830');
    },
  );

  test(
    'unfollow uses its official endpoint, string platform and false readback',
    () async {
      final paths = <String>[];
      final repository = KugouSingerFollowRepository(
        KugouSocialApi(
          KugouOfficialApi(
            currentIdentity: () => _owner,
            device: () async => const {
              'mid': 'fixture',
              'uuid': 'fixture',
              'dfid': 'fixture',
            },
            client: MockClient((request) async {
              paths.add(request.url.path);
              final body = jsonDecode(request.body) as Map;
              expect(body['singerid'], 17715830);
              expect(body['plat'], '0');
              expect(body['p'], isNotEmpty);
              expect(body['params'], isNotEmpty);
              return http.Response(
                jsonEncode({
                  'status': 1,
                  'data': {'is_follow': 0},
                }),
                200,
              );
            }),
          ),
        ),
      );
      expect(await repository.unfollow(_owner, '17715830'), isFalse);
      expect(paths, [
        '/followservice/v3/unfollow_singer',
        '/followservice/v1/get_follow_info',
      ]);
    },
  );

  test(
    'unfollow remains unconfirmed when the server still reports followed',
    () async {
      final repository = KugouSingerFollowRepository(
        KugouSocialApi(
          KugouOfficialApi(
            currentIdentity: () => _owner,
            device: () async => const {
              'mid': 'fixture',
              'uuid': 'fixture',
              'dfid': 'fixture',
            },
            client: MockClient(
              (_) async => http.Response(
                jsonEncode({
                  'status': 1,
                  'data': {'is_follow': 1},
                }),
                200,
              ),
            ),
          ),
        ),
      );
      await expectLater(
        repository.unfollow(_owner, '17715830'),
        throwsA(isA<KugouOfficialException>()),
      );
    },
  );
}
