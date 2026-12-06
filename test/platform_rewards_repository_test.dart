import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/platform_rewards_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_rewards.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';

class _Server implements MusicServer {
  @override
  Future<Uri> start() async => Uri.parse('http://127.0.0.1:12345');
}

const _owner = PlatformSession(userId: 'reward-test', token: 'fixture-token');
http.Response _json(Map<String, dynamic> data) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime(2026, 10, 26);
  late List<http.Request> requests;
  late MusicPlatformApi api;
  PlatformRewardsRepository repository(
    Future<Map<String, dynamic>> Function(http.Request) respond, {
    Future<Map<String, dynamic>> Function(http.Request)? officialResponse,
  }) {
    requests = [];
    final client = MockClient((request) async {
      requests.add(request);
      expect(request.url.host, '127.0.0.1');
      return _json(await respond(request));
    });
    addTearDown(client.close);
    api = MusicPlatformApi(server: _Server(), client: client)..session = _owner;
    final officialClient = MockClient((request) async {
      requests.add(request);
      expect(request.url.host, 'gateway.kugou.com');
      expect(request.url.queryParameters['appid'], '3116');
      expect(request.url.queryParameters['token'], _owner.token);
      expect(
        request.url.queryParameters['clienttime'],
        '${day.millisecondsSinceEpoch}',
      );
      expect(request.url.queryParameters['mixsongid'], isNull);
      expect(request.body, isEmpty);
      expect(
        request.url.queryParameters['signature'],
        KugouOfficialApi.signature(request.url.queryParameters, ''),
      );
      return _json(await officialResponse!(request));
    });
    addTearDown(officialClient.close);
    return PlatformRewardsRepository(
      api,
      clock: () => day,
      official: officialResponse == null
          ? null
          : KugouOfficialApi(
              client: officialClient,
              currentIdentity: () => _owner,
              device: () async => {
                'mid': 'device',
                'uuid': 'uuid',
                'dfid': 'dfid',
              },
              clock: () => day,
            ),
    );
  }

  test(
    'daily claim uses POST/date then upgrade; both confirmations are required',
    () async {
      final repo = repository((_) async => {'status': 1});
      final result = await repo.signIn(_owner, day);
      expect(result.signed, true);
      expect(requests.map((r) => r.url.path), [
        '/youth/day/vip',
        '/youth/day/vip/upgrade',
      ]);
      expect(requests.every((r) => r.method == 'POST'), true);
      expect(requests.first.url.queryParameters['receive_day'], '2026-10-26');
      expect(
        requests.every(
          (r) => r.headers['authorization']!.contains('userid=reward-test'),
        ),
        true,
      );
    },
  );

  test(
    'a successful base claim cannot disguise a failed concept upgrade',
    () async {
      final repo = repository(
        (request) async => request.url.path.endsWith('upgrade')
            ? {'status': 0, 'error_code': 20006}
            : {'status': 1},
      );
      final result = await repo.signIn(_owner, day);
      expect(result.success, false);
      expect(result.signed, false);
      expect(result.message, contains('畅听会员已领取'));
    },
  );

  test(
    'documented already-received/upgraded codes preserve a completed sign-in',
    () async {
      final repo = repository(
        (request) async => {
          'status': 0,
          'error_code': request.url.path.endsWith('upgrade') ? 20030 : 131001,
        },
      );
      expect((await repo.signIn(_owner, day)).signed, true);
    },
  );

  test(
    '20028 requires real challenge proof and permits just one verified retry',
    () async {
      var claims = 0, verifications = 0;
      final repo = repository(
        (request) async => switch (request.url.path) {
          '/youth/day/vip' =>
            ++claims == 1
                ? {'status': 0, 'error_code': 20028, 'ssaCode': 'fixture-event'}
                : {'status': 1},
          '/get/verify/info' => {
            'status': 1,
            'data': {'v_type': 23, 'txappid': '123456'},
          },
          _ => {'status': 1},
        },
      );
      final outcome = await repo.signIn(
        _owner,
        day,
        verify: (challenge) async {
          verifications++;
          expect(challenge.eventId, 'fixture-event');
          expect(challenge.appId, '123456');
          return 'KGCodeTX|fixture-proof';
        },
      );
      expect(outcome.signed, true);
      expect(verifications, 1);
      expect(claims, 2);
      final submit = requests.singleWhere(
        (r) => r.url.path == '/verify/user/info',
      );
      expect(
        submit.url.queryParameters['verifycode'],
        'KGCodeTX|fixture-proof',
      );
      expect(submit.url.queryParameters['eventid'], 'fixture-event');
    },
  );

  test('cancelled verification cannot submit proof or retry a claim', () async {
    final repo = repository(
      (request) async => request.url.path == '/get/verify/info'
          ? {
              'status': 1,
              'data': {'v_type': 23, 'txappid': '123456'},
            }
          : {'status': 0, 'error_code': 20028, 'ssaCode': 'fixture-event'},
    );
    expect(
      (await repo.signIn(_owner, day, verify: (_) async => null)).signed,
      false,
    );
    expect(requests.map((r) => r.url.path), [
      '/youth/day/vip',
      '/get/verify/info',
    ]);
  });

  test(
    'automatic sign-in stops at a challenge without opening or faking it',
    () async {
      final repo = repository(
        (_) async => {
          'status': 0,
          'error_code': 20028,
          'ssaCode': 'fixture-event',
        },
      );
      final result = await repo.signIn(_owner, day);
      expect(result.needsVerification, true);
      expect(result.signed, false);
      expect(requests.length, 1);
    },
  );

  test(
    'switching account during a challenge prevents its proof submission',
    () async {
      final repo = repository(
        (request) async => request.url.path == '/get/verify/info'
            ? {
                'status': 1,
                'data': {'v_type': 23, 'txappid': '123456'},
              }
            : {'status': 0, 'error_code': 20028, 'ssaCode': 'fixture-event'},
      );
      await expectLater(
        repo.signIn(
          _owner,
          day,
          verify: (_) async {
            api.session = const PlatformSession(
              userId: 'other',
              token: 'other-fixture',
            );
            return 'KGCodeTX|fixture-proof';
          },
        ),
        throwsA(isA<MusicPlatformException>()),
      );
      expect(requests.any((r) => r.url.path == '/verify/user/info'), false);
    },
  );

  test('an already claimed listening task never sends another claim', () async {
    final repo = repository(
      (_) async => {'status': 0, 'error_code': 30002},
      officialResponse: (request) async {
        expect(request.method, 'GET');
        return {
          'status': 1,
          'data': {'task_status': 3},
        };
      },
    );
    expect((await repo.listen(_owner)).message, '今日听歌奖励已领取');
    expect(requests.single.url.path, '/youth/v1/activity/get_listen_song_task');
    final ad = await repo.ad(_owner);
    expect(ad.success, true);
    expect(ad.quotaDone, true);
  });

  for (final (claimCode, extension, message) in [
    (0, true, '已到账'),
    (0, false, '暂未确认会员有效期增加'),
    (130011, false, '尚未确认符合任务条件'),
    (131001, false, '已领取'),
  ]) {
    test(
      'listening reward uses real claim and verifies expiry: $message',
      () async {
        var reads = 0;
        final repo = repository(
          (request) async {
            expect(request.url.path, '/user/vip/detail');
            final end = ++reads == 2 && extension ? '2026-11-28' : '2026-11-27';
            return {
              'status': 1,
              'data': {
                'busi_vip': [
                  {'product_type': 'tvip', 'is_vip': 1, 'vip_end_time': end},
                ],
              },
            };
          },
          officialResponse: (request) async {
            if (request.method == 'GET') {
              return {
                'status': 1,
                'data': {'task_status': 2},
              };
            }
            expect(
              request.url.path,
              '/youth/v1/recharge/receive_vip_listen_song',
            );
            return {'status': claimCode == 0 ? 1 : 0, 'error_code': claimCode};
          },
        );
        final result = await repo.listen(_owner);
        expect(result.message, contains(message));
        expect(result.success, extension || claimCode == 131001);
        expect(requests.where((r) => r.method == 'POST'), hasLength(1));
        expect(reads, claimCode == 0 ? 2 : 1);
      },
    );
  }

  test('unavailable listening task cannot submit a claim', () async {
    final repo = repository(
      (_) async => throw StateError('unexpected membership request'),
      officialResponse: (_) async => {
        'status': 1,
        'data': {'task_status': 99},
      },
    );
    expect((await repo.listen(_owner)).success, false);
    expect(requests.map((r) => r.method), ['GET']);
  });

  test('record parser excludes tvip, failed days and impossible dates', () {
    expect(
      parseRewardDates({
        'data': {
          'list': [
            {'day': '2026-10-25', 'vip_type': 'svip', 'receive_vip': 1},
            {'day': '2026-10-25', 'vip_type': 'svip', 'receive_vip': 1},
            {'day': '2026-10-26', 'vip_type': 'tvip', 'receive_vip': 1},
            {'day': '2026-10-24', 'vip_type': 'svip', 'receive_vip': 0},
            {'day': '2026-02-31', 'vip_type': 'svip', 'receive_vip': 1},
          ],
        },
      }),
      {'2026-10-25'},
    );
  });

  test(
    'membership parser uses the latest active expiry, not the first reward',
    () {
      final result = VipEntitlement.parse({
        'data': {
          'busi_vip': [
            {
              'product_type': 'tvip',
              'is_vip': 1,
              'vip_end_time': '2026-10-27 14:21:00',
            },
            {
              'product_type': 'tvip',
              'is_vip': 1,
              'vip_end_time': '2027-09-22 00:00:00',
            },
            {
              'product_type': 'svip',
              'is_vip': 0,
              'vip_end_time': '2028-01-01 00:00:00',
            },
          ],
        },
      });
      expect(result.first.expires, DateTime(2027, 9, 22));
      expect(result.last.active, false);
    },
  );

  test(
    'partial read failures preserve availability truth and server date',
    () async {
      final repo = repository(
        (request) async => switch (request.url.path) {
          '/server/now' => {'timestamp': day.millisecondsSinceEpoch ~/ 1000},
          '/youth/month/vip/record' => {'status': 0, 'error_code': 500},
          _ => {
            'status': 1,
            'data': {'busi_vip': []},
          },
        },
      );
      final snapshot = await repo.load(_owner);
      expect(snapshot.now, day);
      expect(snapshot.recordsAvailable, false);
      expect(snapshot.membershipsAvailable, true);
    },
  );
}
