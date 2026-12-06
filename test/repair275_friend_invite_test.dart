import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/together_controller.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/shared/models/track.dart';

const _owner = PlatformSession(userId: '12345', token: 'fixture-not-a-login');
const _song = TogetherSong(
  hash: '0123456789ABCDEF0123456789ABCDEF',
  mixId: '738020191',
);

http.Response _response(Map<String, Object?> payload) => http.Response(
  jsonEncode(payload),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

KugouFriendListenRepository _repository(
  Future<http.Response> Function(http.Request) serve,
) => KugouFriendListenRepository(
  KugouSocialApi(
    KugouOfficialApi(
      client: MockClient(serve),
      currentIdentity: () => _owner,
      device: () async => const {
        'mid': 'fixture-mid',
        'uuid': 'fixture-uuid',
        'dfid': 'fixture-dfid',
      },
      clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
    ),
  ),
  _owner,
);

class _Playback implements TogetherPlayback {
  final _commands = StreamController<String>.broadcast();
  @override
  Track? current = _song.track;
  @override
  List<Track> get queue => [current!];
  @override
  bool playing = true;
  @override
  Duration position = const Duration(milliseconds: 13550);
  @override
  Stream<String> get commands => _commands.stream;
  @override
  Future<void> load(
    TogetherSong song, {
    required bool autoplay,
    required Duration position,
    List<TogetherSong> queue = const [],
  }) async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setPlaying(bool playing) async {}
  Future<void> close() => _commands.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('short room queue reads the dedicated discovery response', () async {
    final repository = _repository((request) async {
      expect(request.method, 'POST');
      expect(request.url.host, 'gateway.kugou.com');
      expect(request.url.path, '/homediscoverrec/v1/client/listen_together');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['pagesize'], 3);
      expect(body['recall_type'], 'song');
      return _response({
        'status': 1,
        'data': {
          'song_info_list': [
            {
              'hash': 'abcdefabcdefabcdefabcdefabcdefab',
              'mixsongid': 92,
              'songname': 'Recommendation',
              'timeLength': 249123,
            },
          ],
        },
      });
    });
    final tracks = await repository.initialRecommendations(2);
    expect(tracks.single.platformSongId, '92');
    expect(tracks.single.duration, const Duration(milliseconds: 249123));
  });

  test(
    'complete init retains the original order and separate current recording',
    () async {
      final requests = <http.Request>[];
      final repository = _repository((request) async {
        requests.add(request);
        return _response({
          'status': 1,
          'data': {'roomid': 42, 'eid': 'confirmed-eid', 'list_version': 'v1'},
        });
      });
      final room = await repository.create(
        _song,
        const Duration(milliseconds: 13550),
        true,
        preceding: const [
          TogetherSong(hash: '99999999999999999999999999999999', mixId: '91'),
        ],
        following: const [
          TogetherSong(hash: 'abcdefabcdefabcdefabcdefabcdefab', mixId: '92'),
        ],
      );
      expect(room.id, 42);
      final request = requests.single;
      expect(request.url.host, 'm2fxgroup.kugou.com');
      expect(request.url.path, '/genting/v4/musicroom/init');
      expect(request.method, 'POST');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      // This expected wire fixture comes from native yk1.m.b and el1.e.H:
      // a complete bounded playlist is sent once, with its player state.
      expect(body, {
        'userid': 12345,
        'token': 'fixture-not-a-login',
        'sendall': 1,
        'subver': 0,
        'supports': 2,
        'name': '',
        'live_mode': 1,
        'room_type': 1,
        'source': 0,
        'source_details': <String, dynamic>{},
        'progress_info': {
          'hash': '0123456789abcdef0123456789abcdef',
          'album_audio_id': '738020191',
          'progress': 14,
          'play_mode': 1,
          'pause': 1,
          'song_list_name': '播放队列',
        },
        'audios': [
          {
            'hash': '99999999999999999999999999999999',
            'audio_id': '91',
            'source': 0,
            'extend': <String, dynamic>{},
          },
          {
            'hash': '0123456789abcdef0123456789abcdef',
            'audio_id': '738020191',
            'source': 0,
            'extend': <String, dynamic>{},
          },
          {
            'hash': 'abcdefabcdefabcdefabcdefabcdefab',
            'audio_id': '92',
            'source': 0,
            'extend': <String, dynamic>{},
          },
        ],
      });
    },
  );

  test(
    'a bounded room snapshot is complete rather than an unfinished batch',
    () async {
      Map<String, dynamic>? body;
      final repository = _repository((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return _response({
          'status': 1,
          'data': {'roomid': 42, 'eid': 'confirmed-eid'},
        });
      });
      await repository.create(
        _song,
        Duration.zero,
        false,
        following: List.generate(
          40,
          (index) => TogetherSong(
            hash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            mixId: '${index + 1}',
          ),
        ),
      );
      expect(body!['sendall'], 1);
      expect((body!['audios'] as List).length, 41);
      expect(body!['progress_info'], containsPair('pause', 2));
      expect(
        body!['progress_info'],
        containsPair('album_audio_id', '738020191'),
      );
    },
  );

  test(
    'confirmed init precedes getcode and direct invitation on the same room',
    () async {
      final routes = <String>[];
      final repository = _repository((request) async {
        routes.add(request.url.path);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (request.url.path.endsWith('/musicroom/init')) {
          return _response({
            'status': 1,
            'data': {'roomid': 42, 'eid': 'confirmed-eid'},
          });
        }
        expect(body['roomid'], 42);
        if (request.url.path.endsWith('/musicroom/getcode')) {
          return _response({
            'status': 1,
            'data': {'snapshot': 'https://activity.kugou.com/invite?roomid=42'},
          });
        }
        expect(request.url.path, '/genting/v4/member/batch_invite');
        expect(body['invite_ids'], '54321');
        return _response({
          'status': 1,
          'data': {'cnt': 1},
        });
      });
      final room = await repository.create(_song, Duration.zero, false);
      expect((await repository.share(room)).host, 'activity.kugou.com');
      expect(await repository.invite(room, '54321'), isTrue);
      expect(routes, [
        '/genting/v4/musicroom/init',
        '/genting/v4/musicroom/getcode',
        '/genting/v4/member/batch_invite',
      ]);
    },
  );

  for (final share in [false, true]) {
    for (final businessFailure in [false, true]) {
      test(
        '${share ? 'share' : 'friend invite'} stops at ${businessFailure ? 'rejected' : 'unconfirmed'} init without a later write',
        () async {
          final routes = <String>[];
          final playback = _Playback();
          final controller = KugouFriendListenController(
            _repository((request) async {
              routes.add(request.url.path);
              return _response(
                businessFailure
                    ? {'status': 0, 'errcode': 30002}
                    : {'status': 1, 'data': <String, dynamic>{}},
              );
            }),
            playback,
            hasPublicRoom: () => false,
          );
          try {
            if (share) {
              expect(await controller.share(playback.current!), isNull);
            } else {
              expect(
                await controller.invite(
                  playback.current!,
                  const KugouContact(id: '54321', name: 'fixture'),
                ),
                isFalse,
              );
            }
            expect(controller.room, isNull);
            expect(
              controller.error,
              contains(businessFailure ? '30002' : '未确认'),
            );
            expect(routes, [
              '/homediscoverrec/v1/client/listen_together',
              '/homediscoverrec/v1/client/listen_together',
              '/genting/v4/musicroom/init',
            ]);
          } finally {
            controller.dispose();
            await playback.close();
          }
        },
      );
    }
  }
}
