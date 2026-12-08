import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/kugou_together/kugou_concept_pair_api.dart';
import 'package:mesting_music/features/kugou_together/kugou_concept_pair_repository.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/kugou_room_playback_policy.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/notification_sources.dart';
import 'package:mesting_music/features/notifications/kugou_notice_history.dart';
import 'package:mesting_music/features/notifications/kugou_foreground_push.dart';

const owner = PlatformSession(
  userId: '12345',
  token: 'fixture-concept',
  kugouStandardToken: 'fixture-main',
  nickname: '测试',
);
const hash = '0123456789abcdef0123456789abcdef';
const song = TogetherSong(
  hash: hash,
  mixId: '98765',
  title: '测试曲目',
  duration: Duration(seconds: 185),
);
const room = KugouFriendRoom(
  id: 42,
  eventId: 'concept1012:42',
  ownerId: '12345',
  listVersion: 'v1',
);

http.Response ok(Map<String, Object?> data) => http.Response(
  jsonEncode({'status': 1, 'error_code': 0, 'data': data}),
  200,
  headers: {'content-type': 'application/json;charset=utf-8'},
);

KugouConceptPairRepository repository(
  Future<http.Response> Function(http.Request) handle,
) => KugouConceptPairRepository(
  KugouSocialApi(
    KugouOfficialApi(
      client: MockClient(handle),
      currentIdentity: () => owner,
      device: () async => {
        'mid': 'fixture-mid',
        'uuid': 'fixture-uuid',
        'dfid': 'fixture-dfid',
      },
      clock: () => DateTime.fromMillisecondsSinceEpoch(1794823200000),
    ),
  ),
  owner,
);

void main() {
  test(
    'message artwork survives generic history reload without borrowing another invitation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final base = repository((_) async {
        fail('No room lookup is valid for a historical generic invitation');
      });
      final repo = KugouConceptPairRepository(
        base.api,
        owner,
        invitationArtworkPreferences: prefs,
      );
      const attached = KugouFriendInvitation(
        KugouContact(id: '67890', name: '听友'),
        42,
        'concept1012:42',
        '当爱在靠近',
        cover: 'https://example.test/original.jpg',
        time: 1700000000000,
      );
      await repo.invitationPreview(attached);
      final restored = KugouConceptPairRepository(
        base.api,
        owner,
        invitationArtworkPreferences: prefs,
      );
      const generic = KugouFriendInvitation(
        KugouContact(id: '67890', name: '听友'),
        42,
        'concept1012:42',
        '我的耳机分你一半',
        time: 1700000000000,
      );
      final preview = await restored.invitationPreview(generic);
      expect(preview.cover, attached.cover);
      expect(preview.song, attached.song);
      const different = KugouFriendInvitation(
        KugouContact(id: '67890', name: '听友'),
        42,
        'concept1012:42',
        '我的耳机分你一半',
        time: 1700000001000,
      );
      expect((await restored.invitationPreview(different)).cover, isEmpty);
    },
  );

  test('the official Concept report uses only this room record', () async {
    final repo = repository((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/youth/v1/genting/get_private_record');
      expect(request.url.queryParameters['appid'], '3116');
      expect(request.url.queryParameters['roomid'], '42');
      return ok({
        'room_id': '42',
        'start_time': 1794823200000,
        'end_time': 1794823385,
        'song_num': 3,
      });
    });
    final result = await repo.officialSessionReport(
      '42',
      peer: const KugouContact(id: '67890', name: '听友'),
    );
    expect(result['duration'], 185);
    expect(result['songCount'], 3);
    expect(result['toNickName'], '听友');
    expect(result['conceptOfficial'], isTrue);
  });

  test(
    'an invitation uses the artwork attached to its official recording',
    () async {
      final repo = repository((request) async {
        expect(request.url.path, '/youth/v1/genting/get_invite_info');
        return ok({
          'inviter_info': {'userid': '67890'},
          'song_info': {
            'hash': hash,
            'album_audio_id': '98765',
            'songname': '被邀请的歌曲',
            'sizable_cover': 'https://example.test/cover.jpg',
          },
        });
      });
      const invite = KugouFriendInvitation(
        KugouContact(
          id: '67890',
          name: '听友',
          avatar: 'https://example.test/avatar.jpg',
        ),
        42,
        'concept1012:42',
        '旧邀请文案',
      );
      final preview = await repo.invitationPreview(invite);
      expect(preview.song, '被邀请的歌曲');
      expect(preview.cover, 'https://example.test/cover.jpg');
      expect(preview.inviter.avatar, invite.inviter.avatar);
    },
  );

  test(
    'Concept realtime identity survives the presence of a main-client login',
    () {
      final concept = kugouConceptMessageIdentity(owner);
      final now = DateTime.fromMillisecondsSinceEpoch(1794823200000);
      const device = {
        'mid': 'fixture-mid',
        'uuid': 'fixture-uuid',
        'dfid': 'fixture-dfid',
      };
      final main = KugouForegroundPush.connectionUri(
        owner,
        device,
        'Android',
        now,
      );
      final pair = KugouForegroundPush.connectionUri(
        concept,
        device,
        'Android',
        now,
      );
      expect(main.queryParameters['appid'], '1005');
      expect(main.queryParameters['token'], 'fixture-main');
      expect(pair.queryParameters['appid'], '3116');
      expect(pair.queryParameters['clientver'], '11590');
      expect(pair.queryParameters['token'], 'fixture-concept');
      expect(pair.queryParameters['uid'], main.queryParameters['uid']);
      expect(
        pair.queryParameters['signature'],
        KugouConceptPairApi.signature(pair.queryParameters, ''),
      );
      expect(owner.kugouStandardToken, 'fixture-main');
    },
  );
  test(
    'supplemental main login cannot replace Concept playback identity',
    () async {
      final repo = repository((request) async {
        expect(request.url.host, 'gateway.kugou.com');
        expect(request.url.path, '/youth/v1/genting/music_reqcmd');
        final query = request.url.queryParameters;
        expect(query['appid'], '3116');
        expect(query['clientver'], '11590');
        expect(query['token'], 'fixture-concept');
        expect(
          query['signature'],
          KugouConceptPairApi.signature(query, request.body),
        );
        final body = jsonDecode(request.body) as Map;
        expect(body['token'], 'fixture-concept');
        expect(body['audio'], {'hash': hash, 'mixsongid': 98765});
        return ok({
          'url': ['https://audio.kugou.com/fixture.mp3'],
          'timeLength': 185,
          'fileSize': 2961858,
        });
      });
      final resolved = await repo.resolveRoomTrack(room, song.track);
      expect(resolved?.audioAsset, 'https://audio.kugou.com/fixture.mp3');
      expect(resolved?.duration, const Duration(seconds: 185));
    },
  );

  test(
    'Concept create joins 1012 before initializing exact music progress',
    () async {
      final paths = <String>[];
      final repo = repository((request) async {
        final path = request.url.path;
        paths.add(path);
        final body = jsonDecode(request.body) as Map;
        if (path.contains('/rmservice/')) {
          expect(body['biz'], '1012');
          expect(body['token'], 'fixture-concept');
          expect(request.url.queryParameters.containsKey('token'), isFalse);
        }
        if (path.endsWith('/get_status')) return ok({'groupid': '0'});
        if (path.endsWith('/create')) {
          expect(body['pass_through_data'], {
            'room_privacy': 3,
            'cp_notice': 1,
          });
          return ok({'groupid': '42'});
        }
        if (path.endsWith('/join')) return ok({'heartbeat_interval': 60});
        expect(path, '/youth/v1/genting/init_musicroom');
        expect(body['progress_info'], {
          'hash': hash,
          'album_audio_id': 98765,
          'progress': 32,
          'pause': 2,
          'play_mode': '1',
        });
        expect(body['audios'], [
          {'hash': hash, 'mixsongid': 98765, 'fid': 0},
        ]);
        return ok({'list_version': 'v1', 'songscount': 1});
      });
      final created = await repo.create(
        song,
        const Duration(seconds: 32),
        false,
      );
      expect(created.eventId, 'concept1012:42');
      expect(created.listVersion, 'v1');
      expect(paths, [
        '/rmservice/v1/user/get_status',
        '/rmservice/v1/group/create',
        '/rmservice/v1/group/join',
        '/youth/v1/genting/init_musicroom',
      ]);
    },
  );

  test(
    'recommendation append keeps the Concept room clock independent',
    () async {
      final repo = repository((request) async {
        expect(request.url.path, '/youth/v2/genting/music_add');
        expect(request.url.queryParameters['appid'], '3116');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['action'], 2);
        expect(body['list_version'], 'v1');
        expect(body['audios'], [
          {'hash': hash, 'mixsongid': 98765},
        ]);
        expect(body, isNot(contains('progress_info')));
        return ok({'list_version': 'v2'});
      });
      expect(
        await repo.appendRecommendedSongs(
          room,
          [song],
          'v1',
          snapshot: {
            'pause': 1,
            'progress_info': {'progress': 180},
          },
        ),
        'v2',
      );
    },
  );

  for (final permission in [1, 2]) {
    test(
      'singular Concept permission $permission survives room snapshot adaptation',
      () async {
        final repo = repository(
          (request) async => ok({
            'pause': '1',
            'timestamp': 1794823200,
            'progress_info': {
              'cur_song': hash,
              'album_audio_id': '98765',
              'progress': 62,
            },
            'song_info': {
              'hash': hash,
              'album_audio_id': '98765',
              'canplay': permission,
              'hash_offset': {'start_ms': 0, 'end_ms': 60000},
            },
          }),
        );
        final point = KugouRoomPlaybackPoint.read(await repo.snapshot(room));
        expect(point?.access?.canPlay, permission);
        expect(point?.access?.previewOnly, permission == 2);
        expect(point?.position, const Duration(seconds: 62));
      },
    );
  }

  test('legacy room stays on original v4 identity after upgrade', () async {
    final repo = repository((request) async {
      expect(request.url.host, 'm2fxgroup.kugou.com');
      expect(request.url.path, '/genting/v4/music/sync_player');
      expect(request.url.queryParameters['appid'], '1005');
      expect(jsonDecode(request.body)['token'], 'fixture-main');
      return ok({'pause': 2});
    });
    const legacy = KugouFriendRoom(
      id: 42,
      eventId: 'legacy-eid',
      ownerId: '12345',
      listVersion: 'v1',
    );
    await repo.snapshot(legacy);
  });

  test(
    'private 273 invitation decodes nested Concept jump without relabeling tags',
    () {
      final row = <String, dynamic>{
        'msgid': '81',
        'tag': 'chat:12345_67890',
        'uid': '67890',
        'msgtype': 273,
        'message': {
          'msgtype': 273,
          'data': {
            'jump': {
              'room_id': '42',
              'uid': 67890,
              'nick_name': '好友',
              'user_pic': '',
            },
            'title': '邀请一起听',
          },
        },
      };
      final target = kugouInvitationTarget(row);
      expect(target?.eventId, 'concept1012:42');
      final decoded = KugouFriendInvitation.decode(row);
      expect(decoded?.inviter.id, '67890');
      expect(decoded?.roomId, 42);
      // Exercise the actual private-chat DTO path, which used to discard the
      // chat tag and misclassify Concept's invitation as a main-app system row.
      final parsed = parseKugouNoticeHistory({
        'status': 1,
        'list': [row],
      }).single;
      expect(
        KugouFriendInvitation.fromMessage(parsed)?.eventId,
        'concept1012:42',
      );
      expect(kugouInvitationTarget({...row, 'tag': 'other'}), isNull);
      expect(
        KugouFriendInvitation.decode({
          ...row,
          'message': {'msgtype': 273},
        }),
        isNull,
      );
    },
  );

  test(
    'filled Concept room never sends a join mutation for another guest',
    () async {
      final paths = <String>[];
      final repo = repository((request) async {
        paths.add(request.url.path);
        return ok({
          'inviter_info': {'userid': '67890'},
          'listener_info': {'userid': '99999'},
        });
      });
      final invitation = KugouFriendInvitation(
        // The identity is independently checked against the server response.
        const KugouContact(id: '67890', name: '好友'),
        42,
        'concept1012:42',
        '',
      );
      await expectLater(
        repo.join(invitation),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(paths, ['/youth/v1/genting/get_invite_info']);
    },
  );

  test(
    'business rejection is preserved rather than falling through to a full URL',
    () async {
      final repo = repository(
        (request) async =>
            http.Response(jsonEncode({'status': 0, 'error_code': 90116}), 200),
      );
      await expectLater(
        repo.resolveRoomTrack(room, song.track),
        throwsA(
          isA<KugouOfficialException>().having(
            (e) => e.serviceCode,
            'code',
            90116,
          ),
        ),
      );
    },
  );
}
