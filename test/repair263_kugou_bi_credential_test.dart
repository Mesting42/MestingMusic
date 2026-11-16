import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/network/music_network_diagnostics.dart';
import 'package:mesting_music/features/music_platform/data/kugou_short_token.dart';
import 'package:mesting_music/features/music_platform/data/kugou_standard_login.dart';
import 'package:mesting_music/features/music_platform/data/kugou_token_exchange.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';

const _longToken = '000102030405060708090A0b0C0d0e0f';
const _totpKey = 'JBSWY3DPEHPK3PXP';
const _secret = '0123456789abcdef';
const _device = {
  'mid': 'fixture-mid',
  'uuid': 'fixture-uuid',
  'dfid': 'fixture-dfid',
};
const _credential = KugouBiCredential(
  longToken: _longToken,
  totpKey: _totpKey,
  serverTimestamp: 1794720030,
);

// Independent PyCryptodome AES/CBC/PKCS7 response using the request secret.
// This fixture never contains a real account's token or timing key.
Map<String, Object> _exchangeReceipt({Object userId = 42}) => {
  'status': 1,
  'data': {
    'userid': userId,
    'secu_params':
        '202ed5f28c74d5658ba57812c99dbbd9ab258e66dc2f62cd1779e83673ef30063'
        '5cc693dc9ce2066d4190a28804b0255',
    'totp_key': _totpKey,
    'totp_server_timestamp': 1794720030,
  },
};

KugouTokenExchange _exchange() => KugouTokenExchange(
  userId: '42',
  qrToken: 'only-synthetic',
  device: _device,
  nowMs: 1794720030000,
  secret: _secret,
);

http.Response _json(Object value) => http.Response(jsonEncode(value), 200);

void main() {
  // These expected values were produced by executing the pinned original
  // ARM64 short-token function, including native Base32, OTP and both HMACs.
  // They cover 30-second rollover, textual-key normalization and partial words.
  for (final vector in [
    (1794720000, _totpKey, _longToken, '2000HBL04Yxj5097eGp0DgKoZ2xiQxt1BntHb'),
    (1794720029, _totpKey, _longToken, '2000HBL04Yxj5097eGp0DgKoZ2xiQxt1Bvter'),
    (1794720030, _totpKey, _longToken, '2000HBL04Yxj5097eGp0DgKoZ0wo6aP1Bw5ds'),
    (
      1794720018,
      'jbsw-y3dp ehpk3pxp',
      _longToken,
      '2000HBL04Yxj5097eGp0DgKoZ2xiQxt1BshE1',
    ),
    (
      1794720030,
      'JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP',
      'A5',
      '231Rff04Z0Nm61kzxwm',
    ),
  ]) {
    test(
      'short token matches original ARM64 synthetic vector ${vector.$1}/${vector.$2}',
      () {
        expect(
          KugouShortToken.calculate(
            longToken: vector.$3,
            totpKey: vector.$2,
            serverTimeSeconds: vector.$1,
          ),
          vector.$4,
        );
      },
    );
  }

  test(
    'unsupported token/key or clock cannot silently use short-token path',
    () {
      expect(
        KugouShortToken.supports('QR-is-not-a-long-token', _totpKey),
        isFalse,
      );
      expect(KugouShortToken.supports(_longToken, 'not!base32'), isFalse);
      expect(KugouShortToken.supports('AA' * 161, _totpKey), isFalse);
      expect(
        KugouShortToken.calculate(
          longToken: 'AA' * 160,
          totpKey: _totpKey,
          serverTimeSeconds: 1794720030,
        ).length,
        253,
      );
      expect(
        () => KugouShortToken.calculate(
          longToken: _longToken,
          totpKey: _totpKey,
          serverTimeSeconds: 0x100000000,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'v5 request p3 matches independently encrypted native key/IV vector',
    () {
      final exchange = _exchange();
      final body = jsonDecode(exchange.body) as Map;
      expect(
        body['p3'],
        'cf1ffdcaf302f47f92991dacab7178185a040ea08f9bf18bf53a44002f0d2ffc7'
        '417e425910dbb91809cccbb2f6e12d3695dc852b6553732f56d743a4ec11ebb',
      );
      expect(body['pk'], hasLength(256));
      expect(body['clienttime_ms'], '1794720030000');
      expect(body['userid'], '42');
      expect(exchange.body, isNot(contains('only-synthetic')));
      expect(exchange.endpoint.scheme, 'https');
      expect(exchange.endpoint.path, '/login.user/v5/login_by_token');
      expect(exchange.endpoint.queryParameters['clientver'], '20889');
    },
  );

  test('v5 decoder accepts only a matching complete credential tuple', () {
    final exchange = _exchange();
    expect(exchange.decode(_exchangeReceipt()), _credential);
    expect(
      exchange.decode({
        'status': 1,
        'data': jsonEncode(_exchangeReceipt()['data']),
      }),
      _credential,
    );
    for (final value in [
      _exchangeReceipt(userId: 43),
      {
        'status': 1,
        'data': {'userid': 42, 'token': _longToken},
      },
      {'status': 0, 'error_code': 20018, 'data': _exchangeReceipt()['data']},
    ]) {
      expect(
        () => exchange.decode(Map<String, dynamic>.from(value)),
        throwsA(
          isA<FormatException>().having(
            (e) => e.source,
            'no credential source',
            isNull,
          ),
        ),
      );
    }
  });

  test('credential secure-session roundtrip has structural epoch equality', () {
    const session = PlatformSession(
      userId: '42',
      token: 'concept',
      kugouStandardToken: 'standard',
      kugouBiCredential: _credential,
    );
    final recovered = PlatformSession.fromJson(
      jsonDecode(jsonEncode(session.toJson())),
    );
    expect(recovered.kugouBiCredential, _credential);
    expect(recovered.kugouBiCredential.hashCode, _credential.hashCode);
    expect(KugouBiCredential.fromJson({'long_token': 'bad'}), isNull);
    expect(
      const PlatformSession(
        userId: '42',
        token: 'concept',
        kugouBiCredential: _credential,
      ).toJson().containsKey(KugouBiCredential.storageKey),
      isFalse,
    );
  });

  Future<Map<String, dynamic>?> authorize({
    bool exchangeFails = false,
    String expectedUserId = '42',
    List<String>? stages,
  }) async {
    final service = KugouStandardLoginService(
      client: MockClient((request) async {
        stages?.add(request.url.path);
        switch (request.url.path) {
          case '/v2/qrcode':
            return _json({
              'error_code': 0,
              'data': {'qrcode': 'fixture-qr'},
            });
          case '/v2/get_userinfo_qrcode':
            return _json({
              'error_code': 0,
              'data': {'status': 4, 'userid': 42, 'token': 'only-synthetic'},
            });
          case '/v4/get_grade_info':
            final body = jsonDecode(request.body) as Map;
            expect(body['d_sec'], 0);
            return _json({
              'status': 1,
              'data': {
                'userid': 42,
                'd_sec': 0,
                'p_grade': 0,
                'p_next_grade': 1,
                'p_grade_point': 0,
                'p_next_grade_point': 1000,
                'p_current_point': 0,
              },
            });
          case '/login.user/v5/login_by_token':
            expect(request.headers['SUPPORT-CALM'], '1');
            expect(request.body, isNot(contains('only-synthetic')));
            return _json(
              exchangeFails
                  ? {'status': 0, 'error_code': 20018}
                  : _exchangeReceipt(),
            );
        }
        fail('Unexpected authorization stage');
      }),
      device: () async => _device,
      current: () => true,
      expectedUserId: expectedUserId,
      exchangeSecret: () => _secret,
      clock: () => DateTime.fromMillisecondsSinceEpoch(1794720030000),
    );
    return service.poll(await service.createQr());
  }

  test(
    'same-account QR follows grade proof with exactly one playback exchange',
    () async {
      final stages = <String>[];
      final result = await authorize(stages: stages);
      expect(stages, [
        '/v2/qrcode',
        '/v2/get_userinfo_qrcode',
        '/v4/get_grade_info',
        '/login.user/v5/login_by_token',
      ]);
      expect(PlatformSession.fromJson(result!).kugouBiCredential, _credential);
      expect(result['token'], 'only-synthetic');
    },
  );

  test(
    'unavailable playback exchange preserves grade authorization and sanitizes diagnostics',
    () async {
      final start = MusicNetworkDiagnostics.shared.rows.length;
      final result = await authorize(exchangeFails: true);
      expect(result?['token'], 'only-synthetic');
      expect(result?.containsKey(KugouBiCredential.storageKey), isFalse);
      final emitted = jsonEncode(
        MusicNetworkDiagnostics.shared.rows.skip(start).toList(),
      );
      expect(emitted, isNot(contains('only-synthetic')));
      expect(emitted, isNot(contains(_totpKey)));
    },
  );

  test(
    'different-account QR stops before grade proof and playback exchange',
    () async {
      final stages = <String>[];
      await expectLater(
        authorize(expectedUserId: '43', stages: stages),
        throwsA(isA<KugouStandardLoginException>()),
      );
      expect(stages, ['/v2/qrcode', '/v2/get_userinfo_qrcode']);
    },
  );
}
