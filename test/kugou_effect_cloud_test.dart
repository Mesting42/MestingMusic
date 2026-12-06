import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_effect_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_effect_cloud_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_v4_grade_protocol.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';

const _owner = PlatformSession(
  userId: '123',
  token: 'fixture-concept',
  kugouStandardToken: 'fixture-standard',
);

KugouEffectCloudRepository _repository(
  Future<http.Response> Function(http.Request) handle, {
  PlatformSession owner = _owner,
}) => KugouEffectCloudRepository(
  KugouEffectApi(
    KugouOfficialApi(
      client: MockClient(handle),
      currentIdentity: () => owner,
      device: () async => {
        'mid': 'fixture-mid',
        'dfid': 'fixture-dfid',
        'uuid': 'fixture-uuid',
      },
      clock: () => DateTime.utc(2026, 11, 17, 10),
    ),
  ),
);

http.Response _ok(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 1, 'errcode': 0, 'data': data})),
  200,
);

void main() {
  test(
    'cloud selected settings use the standard account and keep tabs distinct',
    () async {
      final repository = _repository((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/miniyueku/v1/sound/pull_general_switch');
        final query = Map.of(request.url.queryParameters);
        final signature = query.remove('signature');
        expect(query['userid'], _owner.userId);
        expect(query['token'], _owner.kugouStandardToken);
        expect(query['group'], isNull);
        expect(signature, KugouV4GradeProtocol.signature(query));
        return _ok({
          'tab': [
            {'tab_id': 1, 'eq_type': 1, 'eq_id': 'A14', 'is_open': 1},
            {'tab_id': 2, 'eq_type': 8, 'eq_id': 'C4', 'is_open': 0},
          ],
        });
      });
      final settings = await repository.selectedSettings(_owner);
      expect(settings.map((setting) => setting.effectId), ['A14', 'C4']);
      expect(settings.map((setting) => setting.enabled), [true, false]);
    },
  );

  test('cloud tabs with invalid identities or flags are rejected', () async {
    for (final second in [
      {'tab_id': -1, 'eq_type': 1, 'eq_id': 'A18', 'is_open': 1},
      {'tab_id': 2, 'eq_type': 1, 'eq_id': 'A18', 'is_open': 2},
    ]) {
      final repository = _repository(
        (_) async => _ok({
          'tab': [
            {'tab_id': 1, 'eq_type': 1, 'eq_id': 'A14', 'is_open': 1},
            second,
          ],
        }),
      );
      await expectLater(
        repository.selectedSettings(_owner),
        throwsFormatException,
      );
    }
  });

  test(
    'concept login requires a main authorization before cloud read',
    () async {
      const owner = PlatformSession(userId: '123', token: 'fixture-concept');
      final repository = _repository((_) async {
        fail('Cloud settings must not relabel the concept token');
      }, owner: owner);
      await expectLater(
        repository.selectedSettings(owner),
        throwsA(
          isA<KugouOfficialException>().having(
            (error) => error.loginRequired,
            'loginRequired',
            true,
          ),
        ),
      );
    },
  );
}
