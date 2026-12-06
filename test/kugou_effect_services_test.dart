import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/network/music_network_diagnostics.dart';
import 'package:mesting_music/features/music_platform/data/kugou_effect_access.dart';
import 'package:mesting_music/features/music_platform/data/kugou_effect_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_effect_catalog_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_effect_trial_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_v4_grade_protocol.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';

const _owner = PlatformSession(
  userId: '123',
  token: 'fixture-concept',
  kugouStandardToken: 'fixture-standard',
);
final _time = DateTime.utc(2026, 11, 17, 10);
const _start = '2026-11-17 09:00:00Z';
const _end = '2026-11-17 11:00:00Z';

KugouEffectApi _api(
  FutureOr<http.Response> Function(http.Request) handle, {
  PlatformSession? Function()? current,
}) => KugouEffectApi(
  KugouOfficialApi(
    client: MockClient((request) async => handle(request)),
    currentIdentity: current ?? () => _owner,
    device: () async => {
      'mid': 'fixture-mid',
      'uuid': 'fixture-uuid',
      'dfid': 'fixture-dfid',
    },
    clock: () => _time,
  ),
);

http.Response _ok(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 1, 'errcode': 0, 'data': data})),
  200,
);

Map<String, Object> _offer({int type = 1}) => {
  'sound_id': 'A14',
  'sound_type': type,
  'trial_activity_id': 2,
  'activity_begin_time': _start,
  'activity_end_time': '2026-11-18 11:00:00Z',
  'max_recv_times': 1,
};

Map<String, Object> _grant({int received = 1, String id = 'A14'}) => {
  'sound_id': id,
  'sound_type': 1,
  'recv_activity_id': 2,
  'activity_recv_times': received,
  'trial_begin_time': _start,
  'trial_end_time': _end,
};

Map<String, Object> _listing({bool claimed = false}) => {
  'server_time': _time.millisecondsSinceEpoch ~/ 1000,
  'rights': [_offer()],
  'user_rights': [if (claimed) _grant()],
};

void main() {
  test(
    'VIP lookup signs standard credentials and separates the two tiers',
    () async {
      final api = _api((request) {
        expect(request.url.path, '/vipos/v1/vip_info/detail/query');
        expect(request.headers['KG-TID'], '524');
        final query = Map.of(request.url.queryParameters);
        expect(
          query.remove('signature'),
          KugouV4GradeProtocol.signature(query),
        );
        expect(query['kugouid'], _owner.userId);
        expect(query['clienttoken'], _owner.kugouStandardToken);
        expect(query['tone_packet'], '1');
        expect(query, isNot(contains('token')));
        return _ok(
          jsonEncode({
            'userid': 123,
            'vip_type': 6,
            'user_type': 1,
            'vip_end_time': _end,
          }),
        );
      });
      final access = KugouEffectAccess(api, KugouEffectTrialRepository(api));
      expect(
        await access.require(_owner, 'A5'),
        _time.add(const Duration(hours: 1)),
      );
      await expectLater(
        access.require(_owner, 'A16'),
        throwsA(isA<KugouOfficialException>()),
      );
    },
  );

  test('VIP lookup rejects another identity and expired tone rights', () async {
    var user = 321;
    final api = _api(
      (_) => _ok({
        'userid': user,
        'user_type': 16,
        'su_vip_end_time': _start,
        'servertime': _time.millisecondsSinceEpoch ~/ 1000,
        'tone_info': {
          'tone_packet': {'result': 1, 'end_time': _start},
        },
      }),
    );
    final access = KugouEffectAccess(api, KugouEffectTrialRepository(api));
    await expectLater(
      access.require(_owner, 'A16'),
      throwsA(isA<KugouOfficialException>()),
    );
    user = 123;
    await expectLater(
      access.require(_owner, 'A16'),
      throwsA(isA<KugouOfficialException>()),
    );
  });

  test(
    'Livehouse can use its own active trial without a membership call',
    () async {
      final api = _api((request) {
        expect(request.url.path, '/ocean/v5/sound_trial/list');
        return _ok({
          ..._listing(),
          'user_rights': [
            {
              ..._grant(id: 'A17'),
              'sound_type': kugouOfficialEffectSoundKey('A17').type,
            },
          ],
        });
      });
      final access = KugouEffectAccess(api, KugouEffectTrialRepository(api));
      expect(
        await access.require(_owner, 'A17'),
        _time.add(const Duration(hours: 1)),
      );
    },
  );

  test(
    'trial keys separate effect families and elapsed time ends an existing grant',
    () {
      final key = kugouOfficialEffectSoundKey('A14');
      final local = _time.subtract(const Duration(days: 1));
      final snapshot = KugouEffectTrialSnapshot.parse(
        _listing(claimed: true),
        local,
      );

      expect(
        snapshot.forSound(key, now: local).phase,
        KugouEffectTrialPhase.active,
      );
      expect(
        snapshot.forSound(key, now: local.add(const Duration(hours: 1))).phase,
        KugouEffectTrialPhase.expired,
      );
      expect(
        snapshot.forSound((id: 'A14', type: 2), now: local).phase,
        KugouEffectTrialPhase.unavailable,
      );
      expect(
        snapshot
            .forSound(key, now: local.subtract(const Duration(seconds: 1)))
            .phase,
        KugouEffectTrialPhase.unknown,
      );
    },
  );

  test('bad listing rows and time fields cannot authorize a new claim', () {
    final snapshot = KugouEffectTrialSnapshot.parse({
      ..._listing(),
      'rights': [
        _offer(),
        {'sound_id': 'A14'},
      ],
    }, _time);
    expect(
      snapshot.forSound(kugouOfficialEffectSoundKey('A14'), now: _time).phase,
      KugouEffectTrialPhase.unknown,
    );
  });

  test(
    'trial read uses a genuine standard credential and never redeems',
    () async {
      final repo = KugouEffectTrialRepository(
        _api((request) {
          expect(request.method, 'GET');
          expect(request.url.path, '/ocean/v5/sound_trial/list');
          final query = Map.of(request.url.queryParameters);
          final signature = query.remove('signature');
          expect(query['appid'], '1005');
          expect(query['group'], '202301');
          expect(query['userid'], '123');
          expect(query['token'], 'fixture-standard');
          expect(signature, KugouV4GradeProtocol.signature(query));
          return _ok(_listing());
        }),
      );
      final snapshot = await repo.list(_owner);
      expect(
        snapshot.forSound(kugouOfficialEffectSoundKey('A14'), now: _time).phase,
        KugouEffectTrialPhase.claimable,
      );
    },
  );

  test('trial refuses concept credentials before transport', () async {
    const concept = PlatformSession(userId: '123', token: 'fixture-concept');
    final repo = KugouEffectTrialRepository(
      _api(
        (_) => fail(
          'A concept token must not be sent to the native trial service',
        ),
        current: () => concept,
      ),
    );
    await expectLater(
      repo.list(concept),
      throwsA(
        isA<KugouOfficialException>().having(
          (error) => error.loginRequired,
          'loginRequired',
          true,
        ),
      ),
    );
  });

  test(
    'claim is explicit and the receive response is confirmed by a same-sound check',
    () async {
      final stages = <String>[];
      var received = false;
      final repo = KugouEffectTrialRepository(
        _api((request) {
          final stage = request.url.pathSegments.last;
          stages.add(stage);
          final query = Map.of(request.url.queryParameters);
          final signature = query.remove('signature');
          expect(
            signature,
            KugouV4GradeProtocol.signature(query, request.body),
          );
          if (stage == 'list') return _ok(_listing());
          if (stage == 'check') {
            expect(query['trial_activity_id'], '2');
            expect(request.method, 'GET');
            return _ok(_grant(received: received ? 1 : 0));
          }
          expect(stage, 'receive');
          expect(request.method, 'POST');
          expect(
            request.body,
            '{"trial_activity_id":2,"activity_recv_times":0,"group":202301}',
          );
          received = true;
          return _ok({'activity_recv_times': 1});
        }),
      );
      final key = kugouOfficialEffectSoundKey('A14');
      final listed = await repo.list(_owner);
      final activity = listed.forSound(key, now: _time).activity!;
      final status = await repo.claim(_owner, activity);
      expect(status.phase, KugouEffectTrialPhase.active);
      expect(stages, ['list', 'check', 'list', 'receive', 'check']);
      await repo.claim(_owner, activity);
      expect(stages.where((stage) => stage == 'receive'), hasLength(1));
    },
  );

  test(
    'a successful receive followed by another sound is unconfirmed',
    () async {
      var received = false;
      final repo = KugouEffectTrialRepository(
        _api((request) {
          switch (request.url.pathSegments.last) {
            case 'list':
              return _ok(_listing());
            case 'check':
              return _ok(received ? _grant(id: 'A18') : _grant(received: 0));
            case 'receive':
              received = true;
              return _ok({'activity_recv_times': 1});
          }
          throw StateError('Unexpected effect route');
        }),
      );
      final listed = await repo.list(_owner);
      final activity = listed
          .forSound(kugouOfficialEffectSoundKey('A14'), now: _time)
          .activity!;
      await expectLater(repo.claim(_owner, activity), throwsFormatException);
      expect(received, isTrue);
    },
  );

  test('an account switch invalidates an in-flight trial response', () async {
    PlatformSession? current = _owner;
    final submitted = Completer<void>();
    final response = Completer<http.Response>();
    final repo = KugouEffectTrialRepository(
      _api((_) {
        submitted.complete();
        return response.future;
      }, current: () => current),
    );
    final reading = repo.list(_owner);
    final rejected = expectLater(
      reading,
      throwsA(isA<KugouOfficialException>()),
    );
    await submitted.future;
    current = const PlatformSession(userId: '999', token: 'fixture-concept-2');
    response.complete(_ok(_listing(claimed: true)));
    await rejected;
  });

  test(
    'index joins official and DTS names only for the same identity and type',
    () async {
      final repo = KugouEffectCatalogRepository(
        _api((request) {
          expect(request.url.host, 'ocean.kugou.com');
          expect(request.url.queryParameters['vip_type'], '0');
          expect(request.url.queryParameters.containsKey('token'), isFalse);
          return _ok({
            'sound': [
              {'comment_id': 'A14', 'name': '黑钻蝰蛇'},
            ],
            'dts_sound': [
              {'sound_id': 'C4', 'name': '浩渺声场'},
            ],
            'king_kong_selected': [
              {'sound_id': 'A14', 'eq_type': 1, 'sort': 1},
            ],
            'king_kong_vip': [
              {'sound_id': 'C4', 'eq_type': 8, 'sort': 2},
              {'sound_id': 'A14', 'eq_type': 1, 'sort': 1},
              {'sound_id': 'C4', 'eq_type': 1, 'sort': 0},
            ],
          });
        }),
      );
      final index = await repo.index();
      expect(index.selected.single.name, '黑钻蝰蛇');
      expect(index.vip.map((item) => item.kind), [
        KugouEffectCatalogKind.official,
        KugouEffectCatalogKind.dts,
      ]);
    },
  );

  test(
    'official search uses signed pagination and keeps returned source families',
    () async {
      final repo = KugouEffectCatalogRepository(
        _api((request) {
          expect(request.url.path, '/api/v5/sound/search');
          expect(request.headers['mid'], 'fixture-mid');
          expect(request.headers['clienttime'], isNotEmpty);
          final query = Map.of(request.url.queryParameters);
          final signature = query.remove('signature');
          expect(query['keyword'], '现场 演出');
          expect(query['page'], '2');
          expect(query['sound_ver'], '2');
          expect(query['mid'], isNull);
          expect(signature, KugouV4GradeProtocol.signature(query));
          return _ok({
            'total': 45,
            'custom_sound': [
              {'id': 7983, 'name': '现场音效'},
            ],
            'earphone': [
              {'model_id': 1857, 'model': 'AirPods Pro'},
            ],
          });
        }),
      );
      final page = await repo.search(' 现场 演出 ', page: 2);
      expect(page.hasMore, isTrue);
      expect(page.items.map((item) => item.kind), [
        KugouEffectCatalogKind.community,
        KugouEffectCatalogKind.earphone,
      ]);
    },
  );

  test('DTS detail requires the requested sound identity', () async {
    final repo = KugouEffectCatalogRepository(
      _api((request) {
        expect(request.url.path, '/ocean/v5/sound/dts_sound_info');
        expect(request.url.queryParameters['sound_id'], 'C4');
        return _ok({'sound_id': 'C5', 'name': 'Another DTS sound'});
      }),
    );
    await expectLater(repo.dtsDetail('C4'), throwsFormatException);
  });

  test(
    'ambient categories and pages keep their official category identity',
    () async {
      final repo = KugouEffectCatalogRepository(
        _api((request) {
          final query = Map.of(request.url.queryParameters);
          final signature = query.remove('signature');
          expect(query['plat'], '0');
          expect(query['uuid'], '-');
          expect(query['version'], query['clientver']);
          expect(signature, KugouV4GradeProtocol.signature(query));
          if (request.url.path.endsWith('/classify')) {
            return _ok({
              'total': 1,
              'list': [
                {
                  'id': 1,
                  'name': '天气',
                  'icon': [
                    {'id': 20, 'url': 'https://example.invalid/rain.png'},
                  ],
                },
              ],
            });
          }
          expect(query['classify'], '1');
          expect(query['page'], '2');
          return _ok({
            'total': 45,
            'list': [
              {
                'id': 33398,
                'classify_id': 1,
                'classify_name': '天气',
                'name': '雨天高速行驶',
                'description': '车辆在下雨的高速上行驶时车内的声音',
                'user_name': '合成作者',
                'icon_url': 'https://example.invalid/rain.png',
              },
              {'id': 33399, 'classify_id': 2, 'name': 'Another category'},
            ],
          });
        }),
      );
      final categories = await repo.ambientCategories();
      expect(categories.single.name, '天气');
      final page = await repo.ambientSounds(categories.single.id, page: 2);
      expect(page.items.single.id, 33398);
      expect(page.items.single.classifyName, '天气');
      expect(page.hasMore, isTrue);
    },
  );

  test(
    'cards join official metadata by identity and skip unknown effect types',
    () async {
      final repo = KugouEffectCatalogRepository(
        _api((request) {
          expect(request.url.queryParameters['ids'], '6');
          return _ok([
            {
              'id': 6,
              'title': '官版卡片',
              'sound_list': [
                {
                  'eq_id': 'A14',
                  'eq_type': 1,
                  'official_data': {'short_description': '清晰'},
                },
                {
                  'eq_id': '999',
                  'eq_type': 999,
                  'market_data': {'name': 'Unknown'},
                },
              ],
            },
          ]);
        }),
      );
      const info = KugouEffectCatalogItem(
        id: 'A14',
        name: '黑钻蝰蛇',
        icon: '',
        description: '',
        kind: KugouEffectCatalogKind.official,
        type: 1,
      );
      final cards = await repo.cards(
        [6],
        index: const KugouEffectIndex(
          selected: [],
          vip: [],
          official: [info],
          dts: [],
          cards: [],
        ),
      );
      expect(cards.single.items.single.name, '黑钻蝰蛇');
    },
  );

  test(
    'a timed-out trial receive is sent once and remains retryable by readback',
    () async {
      var receives = 0;
      final repo = KugouEffectTrialRepository(
        _api((request) {
          switch (request.url.pathSegments.last) {
            case 'list':
              return _ok(_listing());
            case 'check':
              return _ok(_grant(received: receives > 0 ? 1 : 0));
            case 'receive':
              receives++;
              throw TimeoutException('synthetic receive timeout');
          }
          throw StateError('Unexpected effect route');
        }),
      );
      final snapshot = await repo.list(_owner);
      final activity = snapshot
          .forSound(kugouOfficialEffectSoundKey('A14'), now: _time)
          .activity!;
      await expectLater(
        repo.claim(_owner, activity),
        throwsA(
          isA<MusicTransportException>().having(
            (error) => error.outcome,
            'outcome',
            MusicNetworkOutcome.timeout,
          ),
        ),
      );
      final after = await repo.claim(_owner, activity);
      expect(after.phase, KugouEffectTrialPhase.active);
      expect(receives, 1);
    },
  );
}
