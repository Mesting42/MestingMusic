import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_singer_follow.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/notification_sources.dart';

const owner = PlatformSession(userId: '12345', token: 'synthetic-test-only');

KugouSingerFollowRepository repository(
  Future<http.Response> Function(http.Request) serve,
) => KugouSingerFollowRepository(
  KugouSocialApi(
    KugouOfficialApi(
      client: MockClient(serve),
      currentIdentity: () => owner,
      device: () async => {
        'mid': 'fixture',
        'uuid': 'fixture',
        'dfid': 'fixture',
      },
    ),
  ),
);

http.Response ok(Map<String, Object> data) =>
    http.Response(jsonEncode({'status': 1, 'data': data}), 200);

void main() {
  test(
    'singer follow uses a singer route and confirmed state readback',
    () async {
      final paths = <String>[];
      final subject = repository((request) async {
        paths.add(request.url.path);
        final body = jsonDecode(request.body) as Map;
        expect(body['singerid'], 3060);
        expect(body['userid'], 12345);
        expect(body['plat'], '0');
        expect(body['p'], isNotEmpty);
        expect(body['params'], isNotEmpty);
        expect(body, isNot(contains('token')));
        final query = Map<String, String>.from(request.url.queryParameters);
        final signature = query.remove('signature');
        expect(signature, kugouNoticeSignature(owner, query, request.body));
        return ok(
          request.url.path.endsWith('get_follow_info') ? {'is_follow': 1} : {},
        );
      });
      expect(await subject.follow(owner, '3060'), isTrue);
      expect(paths, [
        '/followservice/v3/follow_singer',
        '/followservice/v1/get_follow_info',
      ]);
    },
  );

  test(
    'an accepted write without positive readback remains unconfirmed',
    () async {
      final subject = repository((_) async => ok({'is_follow': 0}));
      await expectLater(
        subject.follow(owner, '3060'),
        throwsA(isA<KugouOfficialException>()),
      );
    },
  );

  test(
    'missing relationship state cannot be interpreted as unfollowed',
    () async {
      final subject = repository((_) async => ok({}));
      await expectLater(
        subject.read(owner, '3060'),
        throwsA(isA<KugouOfficialException>()),
      );
    },
  );

  test('invalid singer identity never sends a request', () async {
    var calls = 0;
    final subject = repository((_) async {
      calls++;
      return ok({'is_follow': 1});
    });
    await expectLater(
      subject.follow(owner, 'bad'),
      throwsA(isA<KugouOfficialException>()),
    );
    expect(calls, 0);
  });
}
