import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_voice_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';

const _main = PlatformSession(
  userId: '12345',
  token: 'fixture-lite',
  kugouStandardToken: 'fixture-main',
);
const _lite = PlatformSession(userId: '12345', token: 'fixture-lite');
final _now = DateTime.fromMillisecondsSinceEpoch(1794744000000);
final _recording = Uint8List.fromList([0, 0, 0, 24, 102, 116, 121, 112]);

http.Response _ok(Map<String, Object?> data) => http.Response(
  jsonEncode({'status': 1, 'data': data}),
  200,
  headers: {'content-type': 'application/json;charset=utf-8'},
);

http.Response _receipt() =>
    _ok({'x-bss-bucket': 'voicemsg', 'x-bss-filename': 'receipt-file.m4a'});

KugouSocialApi _api(
  PlatformSession owner,
  Future<http.Response> Function(http.Request) serve, {
  PlatformSession? Function()? identity,
}) => KugouSocialApi(
  KugouOfficialApi(
    client: MockClient(serve),
    currentIdentity: identity ?? () => owner,
    device: () async => {
      'mid': 'test-mid',
      'uuid': 'test-uuid',
      'dfid': 'test-dfid',
    },
    clock: () => _now,
  ),
);

void main() {
  test(
    'voice uses the matching signed type-3 grant and binary v3 upload',
    () async {
      final requests = <http.Request>[];
      final repository = KugouVoiceRepository(
        _api(_main, (request) async {
          requests.add(request);
          if (requests.length == 1) {
            // Compare the HTTP query, since decoding queryParameters makes
            // `filename` and `filename=` indistinguishable. The signed type-3
            // contract sends the explicit empty value before any audio bytes.
            if (!request.url.query.split('&').contains('filename=')) {
              return http.Response(
                jsonEncode({'status': 0, 'error_code': 20006}),
                200,
              );
            }
            return _ok({'authorization': 'upload-grant'});
          }
          return _receipt();
        }),
      );
      final voice = await repository.upload(_main, _recording, seconds: 2);

      final grant = requests.first;
      expect(grant.method, 'GET');
      expect(grant.url.host, 'bsstrackercdngz.kugou.com');
      expect(grant.url.path, '/v1/upload/auth');
      expect(grant.url.query.split('&'), contains('filename='));
      // Fixed independent vectors derived from the official m.d type-3 fields,
      // rather than calling the production query/signature builder in this test.
      expect(grant.url.queryParameters, {
        'appid': '1005',
        'clientver': '20869',
        'dfid': 'test-dfid',
        'mid': 'test-mid',
        'bucket': 'voicemsg',
        'filename': '',
        'method': 'POST',
        'userid': '12345',
        'token': 'fixture-main',
        'clienttime': '1794744000',
        'version': '20869',
        'extranet': '1',
        'loginType': '1',
        'buVerifyCode': 'fc9f983561aec0f12a7c81cbdc37ae0a',
        'signature': 'b34dc28ea0c88e7f1bd5dc5b7a85d021',
      });
      expect(grant.bodyBytes, isEmpty);
      final upload = requests.last;
      expect(upload.method, 'POST');
      expect(upload.url.host, 'bssulbig.service.kugou.com');
      expect(upload.url.path, '/v3/upload');
      expect(upload.headers['content-type'], 'application/octet-stream');
      expect(upload.bodyBytes, _recording);
      expect(upload.url.queryParameters['authorization'], 'upload-grant');
      expect(upload.url.queryParameters['userid'], '12345');
      expect(upload.url.queryParameters['token'], 'fixture-main');
      expect(upload.url.queryParameters['body_empty'], '1');
      expect(upload.url.queryParameters['extendname'], 'm4a');
      expect(
        upload.url.queryParameters['signature'],
        'b8d6c071faa2cfe3c688ed247c68d648',
      );
      expect(
        voice.uri.toString(),
        'https://voicemsgbssdlbig.kugou.com/receipt-file.m4a',
      );
      expect(voice.seconds, 2);
      expect(requests.length, 2);
    },
  );

  test(
    'existing Lite accounts keep their own app and token authorization',
    () async {
      final requests = <http.Request>[];
      final repository = KugouVoiceRepository(
        _api(_lite, (request) async {
          requests.add(request);
          return requests.length == 1
              ? _ok({'authorization': 'upload-grant'})
              : _receipt();
        }),
      );
      await repository.upload(_lite, _recording, seconds: 2);
      final query = requests.first.url.queryParameters;
      expect(query['appid'], '3116');
      expect(query['version'], '11440');
      expect(query['token'], 'fixture-lite');
      expect(query['buVerifyCode'], 'f3595f81b349daf4bc39199f224f582d');
      expect(query['signature'], 'bf9851e94870fe8e9d7590412e56bb48');
      expect(requests.first.url.query.split('&'), contains('filename='));
      expect(requests.last.url.queryParameters['appid'], '3116');
    },
  );

  test(
    'authorization values are encoded once beside the empty filename',
    () async {
      const owner = PlatformSession(
        userId: '12345',
        token: 'fixture-lite',
        kugouStandardToken: 'fixture-main +/%&=?',
      );
      final requests = <http.Request>[];
      final repository = KugouVoiceRepository(
        _api(owner, (request) async {
          requests.add(request);
          return request.method == 'GET'
              ? _ok({'authorization': 'upload-grant'})
              : _receipt();
        }),
      );

      await repository.upload(owner, _recording, seconds: 2);

      final query = requests.first.url;
      expect(query.query.split('&'), contains('filename='));
      expect(
        query.query.split('&'),
        contains('token=fixture-main+%2B%2F%25%26%3D%3F'),
      );
      expect(query.queryParametersAll['token'], [owner.kugouStandardToken]);
      expect(requests.length, 2);
    },
  );

  for (final code in [20006, 80004]) {
    test(
      'authorization rejection $code retains its stage without upload or retry',
      () async {
        final requests = <http.Request>[];
        final repository = KugouVoiceRepository(
          _api(_main, (request) async {
            requests.add(request);
            return http.Response(
              jsonEncode({'status': 0, 'error_code': code}),
              200,
            );
          }),
        );
        await expectLater(
          repository.upload(_main, _recording, seconds: 2),
          throwsA(
            isA<KugouOfficialException>()
                .having((e) => e.serviceCode, 'code', code)
                .having((e) => e.message, 'stage', contains('未发放语音上传授权')),
          ),
        );
        expect(requests.length, 1);
        expect(requests.single.method, 'GET');
      },
    );
  }

  test('missing authorization never submits binary recording', () async {
    var requests = 0;
    final repository = KugouVoiceRepository(
      _api(_main, (_) async {
        requests++;
        return _ok({});
      }),
    );
    await expectLater(
      repository.upload(_main, _recording, seconds: 2),
      throwsA(isA<KugouOfficialException>()),
    );
    expect(requests, 1);
  });

  test(
    'upload 80004 is visible and is never reclassified as a sent message',
    () async {
      final requests = <http.Request>[];
      final repository = KugouVoiceRepository(
        _api(_main, (request) async {
          requests.add(request);
          return requests.length == 1
              ? _ok({'authorization': 'upload-grant'})
              : http.Response(jsonEncode({'status': 0, 'errcode': 80004}), 200);
        }),
      );
      await expectLater(
        repository.upload(_main, _recording, seconds: 2),
        throwsA(
          isA<KugouOfficialException>()
              .having((e) => e.serviceCode, 'code', 80004)
              .having((e) => e.message, 'stage', contains('录音上传')),
        ),
      );
      expect(requests.length, 2);
      expect(requests.where((r) => r.method == 'POST').length, 1);
    },
  );

  test(
    'an upload receipt for another bucket does not yield a voice message',
    () async {
      var requests = 0;
      final repository = KugouVoiceRepository(
        _api(_main, (_) async {
          requests++;
          return requests == 1
              ? _ok({'authorization': 'upload-grant'})
              : _ok({
                  'x-bss-bucket': 'imagemsg',
                  'x-bss-filename': 'image.jpg',
                });
        }),
      );
      await expectLater(
        repository.upload(_main, _recording, seconds: 2),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(requests, 2);
    },
  );

  test(
    'an account switch after grant arrival cannot upload for the old account',
    () async {
      PlatformSession? current = _main;
      var requests = 0;
      final repository = KugouVoiceRepository(
        _api(_main, (_) async {
          requests++;
          current = const PlatformSession(
            userId: '54321',
            token: 'other-fixture',
          );
          return _ok({'authorization': 'upload-grant'});
        }, identity: () => current),
      );
      await expectLater(
        repository.upload(_main, _recording, seconds: 2),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(requests, 1);
    },
  );

  test('empty or invalid duration recordings never leave the client', () async {
    var requests = 0;
    final repository = KugouVoiceRepository(
      _api(_main, (_) async {
        requests++;
        return _receipt();
      }),
    );
    for (final input in [
      (Uint8List(0), 2),
      (_recording, 0),
      (_recording, 61),
    ]) {
      await expectLater(
        repository.upload(_main, input.$1, seconds: input.$2),
        throwsA(isA<KugouOfficialException>()),
      );
    }
    expect(requests, 0);
  });
}
