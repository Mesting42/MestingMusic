import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/notification_sources.dart';

const _owner = PlatformSession(
  userId: '12345',
  token: 'fixture-lite',
  kugouStandardToken: 'fixture-main',
  nickname: '测试用户',
  avatarUrl: 'https://imge.kugou.com/fixture.jpg',
);
const _room = KugouFriendRoom(
  id: 42,
  eventId: 'event-1',
  ownerId: '12345',
  listVersion: '',
);

KugouFriendListenRepository _repository(
  Future<http.Response> Function(http.Request) handler,
) => KugouFriendListenRepository(
  KugouSocialApi(
    KugouOfficialApi(
      client: MockClient(handler),
      currentIdentity: () => _owner,
      device: () async => {
        'mid': 'fixture-mid',
        'uuid': 'fixture-uuid',
        'dfid': 'fixture-dfid',
      },
      clock: () => DateTime.fromMillisecondsSinceEpoch(1794823200000),
    ),
  ),
  _owner,
);

http.Response _ok(Map<String, Object?> data) => http.Response(
  jsonEncode({'status': 1, 'data': data}),
  200,
  headers: {'content-type': 'application/json;charset=utf-8'},
);

void main() {
  test(
    'a recent invitation can recover active membership without entering',
    () async {
      final paths = <String>[];
      final repo = _repository((request) async {
        final path = request.url.path;
        paths.add(path);
        if (path.endsWith('/msgtag/history')) {
          expect(request.method, 'GET');
          expect(request.url.queryParameters['tag'], 'gentingsys');
          return _ok({
            'list': [
              {
                'msgid': '700',
                'message': {
                  'msgtype': 3011,
                  'live_mode': 1,
                  'roomid': '42',
                  'eid': 'invitation-event',
                  'invitor': 54321,
                  'invitor_name': '测试听友',
                },
              },
            ],
          });
        }
        final body = jsonDecode(request.body) as Map;
        expect(body['roomid'], 42);
        if (path.endsWith('/musicroom/get_status')) {
          return _ok({
            'status': 1,
            'room_type': 1,
            'me_online': 1,
            'creator': '54321',
            'eid': 'active-event',
          });
        }
        expect(path, endsWith('/musicroom/userlist'));
        return _ok({
          'members': [
            {'userid': 54321, 'nickname': '测试听友', 'status': 1},
            {'userid': 12345, 'nickname': '测试用户', 'status': 1},
          ],
        });
      });
      final room = await repo.recover(null);
      expect(room?.id, 42);
      expect(room?.ownerId, '54321');
      expect(room?.eventId, 'active-event');
      expect(paths, [
        '/msg.mobile/v3/msgtag/history',
        '/genting/v4/musicroom/get_status',
        '/genting/v4/musicroom/userlist',
      ]);
    },
  );

  test(
    'a past invitation cannot restore an account which is no longer in the room',
    () async {
      final paths = <String>[];
      final repo = _repository((request) async {
        final path = request.url.path;
        paths.add(path);
        if (path.endsWith('/musicroom/get_status')) {
          return _ok({
            'status': 1,
            'room_type': 1,
            'me_online': 0,
            'creator': '54321',
            'eid': 'old-event',
          });
        }
        if (path.endsWith('/sync/pull')) {
          return http.Response(
            jsonEncode({'status': 1, 'is_end': 1, 'list': []}),
            200,
          );
        }
        return _ok({'list': []});
      });
      expect(await repo.recover(_room), isNull);
      expect(paths, [
        '/genting/v4/musicroom/get_status',
        '/msg.mobile/v3/msgtag/history',
        '/msg.mobile/v3/sync/pull',
        '/genting/v4/history/getUserListenHistoryList',
      ]);
    },
  );

  test(
    'intercom permission and configuration use signed native GET queries',
    () async {
      final requests = <http.Request>[];
      final repo = _repository((request) async {
        requests.add(request);
        expect(request.method, 'GET');
        expect(request.body, isEmpty);
        expect(request.url.queryParameters['roomid'], '42');
        expect(request.url.queryParameters['userid'], '12345');
        expect(request.url.queryParameters['token'], 'fixture-main');
        expect(request.url.queryParameters['need_token'], '0');
        expect(
          request.url.queryParameters['signature'],
          kugouNoticeSignature(_owner, request.url.queryParameters, ''),
        );
        return _ok(
          request.url.path.endsWith('/checkCanMic')
              ? {'result': true}
              : {'app_id': 123, 'app_signature': 'fixture-signature'},
        );
      });
      final config = await repo.voiceConfiguration(_room);
      expect(config['app_id'], 123);
      expect(requests.map((r) => r.url.path).toList(), [
        '/genting/v4/mic/checkCanMic',
        '/genting/v4/mic/getMicConfig',
      ]);
    },
  );

  test(
    'intercom permission rejection stops before requesting credentials',
    () async {
      var requests = 0;
      final repo = _repository((request) async {
        requests++;
        return http.Response(jsonEncode({'status': 0, 'errcode': 30002}), 200);
      });
      await expectLater(
        repo.voiceConfiguration(_room),
        throwsA(
          isA<KugouOfficialException>().having(
            (e) => e.serviceCode,
            'serviceCode',
            30002,
          ),
        ),
      );
      expect(requests, 1);
    },
  );

  test(
    'a successful envelope with result false does not enable intercom',
    () async {
      var requests = 0;
      final repo = _repository((_) async {
        requests++;
        return _ok({'result': false});
      });
      await expectLater(
        repo.voiceConfiguration(_room),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(requests, 1);
    },
  );

  test(
    'room text submits the complete native message shape and requires receipt',
    () async {
      final repo = _repository((request) async {
        expect(request.method, 'POST');
        final body = jsonDecode(request.body) as Map;
        expect(body['roomid'], 42);
        expect(body['eid'], 'event-1');
        expect(body['message'], {
          'msgtype': 801,
          'alert': '你好 [/傲慢] 😀',
          'nickname': '测试用户',
          'imgUrl': _owner.avatarUrl,
          'gender': 0,
          // yk1.b$a.e is an int. Preserve its JSON type alongside the other
          // numeric message flags instead of using a Dart boolean.
          'sysMsg': 0,
          'vip_type': 0,
          'package_type': 0,
          'y_type': 0,
          'vip_user_type': 0,
          'vip_user_y_type': 0,
          's_vip_level': 0,
        });
        return _ok({'msgid': '7001'});
      });
      final message = await repo.send(_room, '你好 [/傲慢] 😀');
      expect(message.id, '7001');
      expect(message.text, '你好 [/傲慢] 😀');
    },
  );

  test(
    'room message rejection stays a failed send without a duplicate write',
    () async {
      var sends = 0;
      final repo = _repository((_) async {
        sends++;
        return http.Response(jsonEncode({'status': 0, 'errcode': 30002}), 200);
      });
      await expectLater(
        repo.send(_room, '测试'),
        throwsA(
          isA<KugouOfficialException>().having(
            (e) => e.serviceCode,
            'serviceCode',
            30002,
          ),
        ),
      );
      expect(sends, 1);
    },
  );
}
