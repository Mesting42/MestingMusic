import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:mesting_music/features/music_platform/listening_sync/kugou_main_bi_protocol.dart';

// Independent synthetic vectors were generated using Python hashlib, zlib,
// PyCryptodome AES and integer RSA modular exponentiation. No official client,
// device registration, account or upstream request is exercised by these tests.
const _uuid = '0123456789abcdef0123456789abcdef';
const _nonce = '11111111111111111111111111111111';
const _clientMs = 1700000000123;
const _deviceId = 123456789012345;
const _row = 'platform=kugou&sty=\u97f3\u9891&duration=30000';
const _response =
    'sdEdvjUA2F3oNPAKUGTsFxScmbbEKrC1x9Ik1Y0eZaamYqhEhIO8wT9b06o8r7/9'
    'qdHg6dKL2EIA0vdAj+U6hH79pLFeZfSffBAz2SKshlEWK6D6aoLgUzghJ2mnQGD'
    '1Tl+u/xCGFhGIYpsbf20dkw==';
const _rsaCiphertext =
    'peeBaKZD2mvqIw7KWhs7thNGbKg0QgjUMLIR1TBzPtCFCZWq7SZ8otGQzVoh0gWv'
    'u13anspb8R8EWpM207r6eSxK14VVdab20icoC+aDfx/z3l8mp8d3oX/7GL9vVMK2w'
    'P3VWz07z4i0slWDR/M2/IsRGmqPNxYsumoX3I9dcgs=';
const _headerHex =
    '00420a0000000000000000000000000000000000007048860ddf7900000000000011'
    'd713746573742d7374616e646172642d746f6b656e03ed0000519800000000000000';
const _payloadHex =
    '0a340a32789c2bc8492c49cb2fcab5cd2e4dcf2f552b2ea9b47d397ff3cb4513d55'
    '24a8b124b32f3f36c8d0d0c0c0c78b900892810bb';

KugouMainBiGenState _state() => KugouMainBiProtocol.beginGen(
  uuid: _uuid,
  deviceId: _deviceId,
  clientTimeMs: _clientMs,
  nonce: _nonce,
  rsaPaddingBytes: List.filled(30, 0xa5),
);

KugouMainBiKey _key() => KugouMainBiProtocol.decodeGenResponse(
  state: _state(),
  encryptedBase64: _response,
);

const _header = KugouMainBiHeader(
  deviceId: _deviceId,
  userId: 4567,
  standardToken: 'test-standard-token',
  clientVersion: 20888,
  channel: 0,
  extra: 0,
);

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test('main gen uses recovered nonce time transform and distinct RSA key', () {
    expect(
      KugouMainBiProtocol.genClientTime(_uuid, _nonce, _clientMs),
      1700000000608,
    );
    final state = _state();
    expect(state.s, _rsaCiphertext);
    expect(base64Decode(state.s), hasLength(128));
    final request = KugouMainBiProtocol.buildGen(
      state: state,
      requestTimeSeconds: _clientMs ~/ 1000,
    );
    expect(request.query['_t'], '1700000000');
    expect(request.query['appid'], 'and02');
    expect(request.body, isEmpty);
    expect(request.endpoint.path, '/v2/gen');
  });

  test('signature signs raw sorted key+value then salt and binary bytes', () {
    final query = {'appid': 'and02', '_t': '$_clientMs', 's': 'a+b/c='};
    expect(
      KugouMainBiProtocol.signature(query),
      'b44197ba179343b9fb1bb783e6f60ecd',
    );
    final uri = Uri.https('example.invalid', '/', query);
    expect(uri.queryParameters['s'], 'a+b/c=');
    expect(uri.query, contains('a%2Bb%2Fc%3D'));
    expect(
      KugouMainBiProtocol.signature(query, [0, 255]),
      isNot(KugouMainBiProtocol.signature(query)),
    );
  });

  test('qrydid identifier RSA uses its shipped key and standard Base64', () {
    expect(
      KugouMainBiProtocol.encryptDeviceIdentifier(
        _uuid,
        rsaPaddingBytes: List.filled(93, 0x5a),
      ),
      'BsZGPUMqkrn26eOigbr92tP9s5i297LGq53QoId+8KbfniOjxQEZ0Jjby+efKdVd'
      'gFuiDanxyFUxOm0WgugZZRDuA2PJD+b+CzGWhD4J71FBfA090KfdFiUpxlAXpf65'
      'YGaStRxKov9j2Os/leqoqFwJyBA9yFmTdu+Cq2HhPXY=',
    );
  });

  test(
    'gen AES response derives lowercase MD5 key from actual returned fields',
    () {
      final key = _key();
      expect(key.serverString, 'fixture-server');
      expect(key.cookie, 'fixture-cookie');
      expect(key.clientTimeSeconds, 1700000000);
      expect(key.serverTimeSeconds, 1700000012);
      expect(key.postKey, 'a8a06be897fe8f61d4a69b6ec4d5d347');
      expect(KugouMainBiProtocol.postTimeSeconds(_clientMs, key), 1700000012);
    },
  );

  test(
    'header matches independent BE byte vector, excluding its leading short',
    () {
      final bytes = KugouMainBiProtocol.encodeHeader(_header);
      expect(_hex(bytes), _headerHex);
      expect(
        ByteData.sublistView(bytes).getUint16(0, Endian.big),
        bytes.length - 2,
      );
      expect(ByteData.sublistView(bytes).getUint64(19, Endian.big), _deviceId);
      expect(ByteData.sublistView(bytes).getUint64(27, Endian.big), 4567);
    },
  );

  test('MobileAction protobuf stores zlib UTF8 rows with final CRLF', () {
    final bytes = KugouMainBiProtocol.mobileActionPayload([_row]);
    expect(_hex(bytes), _payloadHex);
    expect(bytes[0], 10);
    expect(bytes[2], 10);
    expect(utf8.decode(ZLibDecoder().convert(bytes.sublist(4))), '$_row\r\n');
  });

  test(
    'post frame uses section 10033, raw ciphertext and uncompressed length',
    () {
      final request = KugouMainBiProtocol.buildPost(
        header: _header,
        actionRows: [_row],
        key: _key(),
        uuid: _uuid,
        requestTimeSeconds: KugouMainBiProtocol.postTimeSeconds(
          _clientMs,
          _key(),
        ),
        pkid: '1',
      );
      final frame = KugouMainBiProtocol.decryptPost(request.body, _key());
      expect(_hex(frame), '${_headerHex}0000003600002731$_payloadHex');
      expect(request.query['length'], '${frame.length}');
      expect(request.query['cookie'], 'fixture-cookie');
      expect(request.query['ver'], '20888');
      expect(request.query['appid'], 'and02');
      expect(request.query['_t'], '1700000012');
      expect(
        request.query['sign'],
        KugouMainBiProtocol.signature(request.query, request.body),
      );
      expect(request.body.length % 16, 0);
    },
  );

  test(
    'qrydid keeps observed empty eud/emd branch and omits unassigned fields',
    () {
      final request = KugouMainBiProtocol.buildQrydid(
        machine: 'Synthetic Model',
        width: 1440,
        height: 3200,
        eud: '',
        emd: '',
        requestTimeMs: _clientMs,
      );
      expect(jsonDecode(utf8.decode(request.body)), {
        'machine': 'Synthetic Model',
        'wh': [1440, 3200],
        'eud': '',
        'emd': '',
      });
      expect(request.query['_t'], '$_clientMs');
      expect(
        request.query['sign'],
        KugouMainBiProtocol.signature(request.query, request.body),
      );
    },
  );

  test(
    'codec rejects incomplete rows, mismatched keys and invalid RSA padding',
    () {
      expect(
        () => KugouMainBiProtocol.mobileActionPayload([]),
        throwsArgumentError,
      );
      expect(
        () => KugouMainBiProtocol.mobileActionPayload(['a\r\nb']),
        throwsArgumentError,
      );
      expect(
        () => KugouMainBiProtocol.beginGen(
          uuid: _uuid,
          deviceId: _deviceId,
          clientTimeMs: _clientMs,
          nonce: _nonce,
          rsaPaddingBytes: List.filled(30, 0),
        ),
        throwsArgumentError,
      );
      expect(
        () => KugouMainBiProtocol.buildPost(
          header: _header,
          actionRows: [_row],
          key: _key(),
          uuid: 'another-uuid',
          requestTimeSeconds: _clientMs ~/ 1000,
          pkid: '1',
        ),
        throwsArgumentError,
      );
    },
  );
}
