import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// An encoded official main-client BI request. This value performs no I/O.
/// Query values are unescaped: the transport must URL-encode them exactly once.
class KugouMainBiRequest {
  const KugouMainBiRequest({
    required this.endpoint,
    required this.query,
    required this.body,
  });

  final Uri endpoint;
  final Map<String, String> query;
  final Uint8List body;
}

/// Nonce state belonging to one /v2/gen attempt and its encrypted response.
class KugouMainBiGenState {
  const KugouMainBiGenState({
    required this.uuid,
    required this.nonce,
    required this.s,
  });

  final String uuid;
  final String nonce;
  final String s;
}

/// Values returned by the gen handshake, never a fabricated server baseline.
class KugouMainBiKey {
  const KugouMainBiKey({
    required this.uuid,
    required this.nonce,
    required this.serverString,
    required this.cookie,
    required this.clientTimeSeconds,
    required this.serverTimeSeconds,
  });

  final String uuid, nonce, serverString, cookie;
  final int clientTimeSeconds, serverTimeSeconds;

  /// libj Class1::memfunc7 uses lowercase MD5 hex as 32 ASCII AES key bytes.
  String get postKey => md5
      .convert(utf8.encode('$uuid$clientTimeSeconds$nonce$serverString'))
      .toString();
}

/// The main-client binary header. Account and device ownership are caller facts.
///
/// [pluginVersions] are the nonzero Small plugin-version bytes, not a hardware
/// fingerprint. Mesting has none of these seven plugins. The official client
/// uses four zero [machineParts] when its 24-character A0 value is unavailable.
/// [extra] is the int supplied to sc3.c.l; its Java static default is zero.
/// [clientVersion] is the version associated with the batch, not a protocol ID.
class KugouMainBiHeader {
  const KugouMainBiHeader({
    required this.deviceId,
    required this.userId,
    required this.standardToken,
    required this.clientVersion,
    required this.channel,
    required this.extra,
    this.machineParts = const [0, 0, 0, 0],
    this.pluginVersions = const [],
  });

  final int deviceId, userId, clientVersion, channel, extra;
  final String standardToken;
  final List<int> machineParts, pluginVersions;
}

/// Offline codec recovered from the shipped standard Android 20.8.8 artifact.
///
/// Java evidence: senter.d.a, senter.CsccEntity.b, bh3.a.G, jm3.e, rp3.a.
/// Native evidence: libj.so Class1::memfunc2/3/4/7/9 and h27/h28.
/// This module does not register a device, send a listening event, or infer that
/// an HTTP receipt means day/week/month credit. The repository owns those steps.
class KugouMainBiProtocol {
  static final genEndpoint = Uri.parse('http://d.kugou.com/v2/gen');
  static final qrydidEndpoint = Uri.parse(
    'https://gatecollect.kugou.com/collect/v3/qrydid',
  );
  static final postEndpoint = Uri.parse('http://nbcollect.kugou.com/v3/post');
  static const appId = 'and02';
  static const signatureSalt = 'pbKC7zn{4U*ydo2M1Rir';
  static const nonceAlphabet = '1234567890qwertyuiopasdfghjklzxcvbnm';

  // SubjectPublicKeyInfo in libj.so, at 0x2806d with the first 16 bytes restored
  // by Class1::memfunc2. This is the main-client key, not the Concept/Lite key.
  static const rsaPublicKeyBase64 =
      'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCwUe/3kt/6UoyGJTK72mHdLWDYs6gN'
      'UQwxHAl9MYCNIAx4Bdfq6UcIG5bv/qzornduhcOXadzv8F7PLsmkFj5195b76kSdsjJ'
      'wnGe7nDpZF1ZS/TQ1QYfRNfOstTGOyWsj6H1tIIHbrpEUXvraypnc9smx1DSw+Uyn'
      'G7hw7Mw7oQIDAQAB';
  static final _rsaModulus = BigInt.parse(
    'b051eff792dffa528c862532bbda61dd2d60d8b3a80d510c311c097d31808d200'
    'c7805d7eae947081b96effeace8ae776e85c39769dceff05ecf2ec9a4163e75f7'
    '96fbea449db232709c67bb9c3a59175652fd34354187d135f3acb5318ec96b23e8'
    '7d6d2081dbae91145efadaca99dcf6c9b1d434b0f94ca71bb870eccc3ba1',
    radix: 16,
  );

  /// Sign unescaped values. jm3.e appends the salt and then exact body bytes.
  static String signature(
    Map<String, String> query, [
    List<int> body = const [],
  ]) {
    final keys = query.keys.where((key) => key != 'sign').toList()..sort();
    return md5.convert([
      ...utf8.encode(
        '${keys.map((key) => '$key${query[key]}').join()}$signatureSalt',
      ),
      ...body,
    ]).toString();
  }

  static Map<String, String> _query(
    Map<String, String> values,
    int requestTime,
    List<int> body,
  ) {
    if (requestTime <= 0) throw ArgumentError.value(requestTime, 'requestTime');
    final query = {...values, 'appid': appId, '_t': '$requestTime'};
    query['sign'] = signature(query, body);
    return Map.unmodifiable(query);
  }

  /// h28 replaces the millisecond component with a 31-fold checksum mod 677.
  static int genClientTime(String uuid, String nonce, int clientTimeMs) {
    if (clientTimeMs <= 0) {
      throw ArgumentError.value(clientTimeMs, 'clientTimeMs');
    }
    var hash = 0;
    for (final byte in utf8.encode('$uuid\t$nonce')) {
      hash = (31 * hash + byte) % 677;
    }
    return (clientTimeMs ~/ 1000) * 1000 + hash;
  }

  static String _nonce() {
    final random = Random.secure();
    return List.generate(32, (_) => nonceAlphabet[random.nextInt(36)]).join();
  }

  /// Build gen's RSA payload. Optional nonce/padding are for offline fixtures.
  /// The device ID is the single string in op3.d's `appends` JSON array.
  static KugouMainBiGenState beginGen({
    required String uuid,
    required int deviceId,
    required int clientTimeMs,
    String? nonce,
    List<int>? rsaPaddingBytes,
  }) {
    _ascii(uuid, 'uuid');
    if (deviceId <= 0) throw ArgumentError.value(deviceId, 'deviceId');
    final generatedNonce = nonce ?? _nonce();
    if (generatedNonce.length != 32 ||
        generatedNonce.split('').any((c) => !nonceAlphabet.contains(c))) {
      throw ArgumentError(
        'A gen nonce must contain 32 h27 alphabet characters.',
      );
    }
    final time = genClientTime(uuid, generatedNonce, clientTimeMs);
    final plaintext = utf8.encode('$uuid\t$generatedNonce\t$time\t$deviceId');
    return KugouMainBiGenState(
      uuid: uuid,
      nonce: generatedNonce,
      s: _rsaEncrypt(plaintext, rsaPaddingBytes),
    );
  }

  /// setting.e/d: qrydid eud encrypts the current UUID and emd encrypts mid.
  /// The public key returned for KT_UUID_QRYDID_KEY_RSA is the same SPKI as
  /// gen's key. Only this application's genuine identifiers belong here.
  static String encryptDeviceIdentifier(
    String identifier, {
    List<int>? rsaPaddingBytes,
  }) => _rsaEncrypt(_ascii(identifier, 'identifier'), rsaPaddingBytes);

  static String _rsaEncrypt(List<int> plaintext, List<int>? rsaPaddingBytes) {
    final paddingLength = 128 - plaintext.length - 3;
    if (paddingLength < 8) {
      throw ArgumentError('The BI RSA plaintext is too long.');
    }
    final random = Random.secure();
    final padding =
        rsaPaddingBytes ??
        List.generate(paddingLength, (_) => random.nextInt(255) + 1);
    if (padding.length != paddingLength ||
        padding.any((byte) => byte < 1 || byte > 255)) {
      throw ArgumentError(
        'PKCS1 padding must have the exact nonzero byte count.',
      );
    }
    final padded = Uint8List.fromList([0, 2, ...padding, 0, ...plaintext]);
    final rsa = RSAEngine()
      ..init(
        true,
        PublicKeyParameter<RSAPublicKey>(
          RSAPublicKey(_rsaModulus, BigInt.from(65537)),
        ),
      );
    return base64Encode(rsa.process(padded));
  }

  static KugouMainBiRequest buildGen({
    required KugouMainBiGenState state,
    required int requestTimeSeconds,
  }) => KugouMainBiRequest(
    endpoint: genEndpoint,
    query: _query({'s': state.s}, requestTimeSeconds, const []),
    body: Uint8List(0),
  );

  /// Decode only the encrypted `data` string after a successful gen response.
  static KugouMainBiKey decodeGenResponse({
    required KugouMainBiGenState state,
    required String encryptedBase64,
  }) {
    final decoded = jsonDecode(
      utf8.decode(
        _aes(false, base64Decode(encryptedBase64), state.nonce, state.uuid),
      ),
    );
    if (decoded is! Map) {
      throw const FormatException('gen data is not an object.');
    }
    String value(String name) {
      final v = decoded[name];
      if (v is! String || v.isEmpty) {
        throw FormatException('Missing gen $name.');
      }
      return v;
    }

    int time(String name) {
      final v = decoded[name];
      if (v is! int || v <= 0) throw FormatException('Invalid gen $name.');
      return v;
    }

    return KugouMainBiKey(
      uuid: state.uuid,
      nonce: state.nonce,
      serverString: value('serverstr'),
      cookie: value('cookie'),
      clientTimeSeconds: time('clienttime'),
      serverTimeSeconds: time('servertime'),
    );
  }

  /// Current main-client DeviceData constructor. eud/emd are RSA ciphertexts,
  /// obtained from [encryptDeviceIdentifier], not raw UUID/mid strings. The
  /// shipped client also has an explicit exception branch with both empty.
  static KugouMainBiRequest buildQrydid({
    required String machine,
    required int width,
    required int height,
    required String eud,
    required String emd,
    required int requestTimeMs,
  }) {
    if (machine.isEmpty || width < 0 || height < 0) {
      throw ArgumentError('Invalid qrydid device metadata.');
    }
    final body = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'machine': machine,
          'wh': [width, height],
          'eud': eud,
          'emd': emd,
        }),
      ),
    );
    return KugouMainBiRequest(
      endpoint: qrydidEndpoint,
      query: _query(const {}, requestTimeMs, body),
      body: body,
    );
  }

  /// The leading short describes the remaining header bytes (47 plus data).
  static Uint8List encodeHeader(KugouMainBiHeader header) {
    final token = _ascii(header.standardToken, 'standardToken');
    if (header.deviceId <= 0 ||
        header.userId <= 0 ||
        token.length > 255 ||
        header.pluginVersions.length > 255 ||
        header.machineParts.length != 4 ||
        header.channel < -32768 ||
        header.channel > 32767 ||
        header.pluginVersions.any((v) => v < 0 || v > 255)) {
      throw ArgumentError('Invalid main BI header metadata.');
    }
    final bytes = BytesBuilder(copy: false);
    bytes.add(_integer(47 + token.length + header.pluginVersions.length, 2));
    bytes.addByte(10);
    for (final part in header.machineParts) {
      bytes.add(_integer(part, 4));
    }
    bytes.add(_integer(header.deviceId, 8));
    bytes.add(_integer(header.userId, 8));
    bytes.addByte(token.length);
    bytes.add(token);
    bytes.add(_integer(1005, 2));
    bytes.add(_integer(header.clientVersion, 4));
    bytes.add(_integer(header.channel, 2));
    bytes.addByte(header.pluginVersions.length);
    bytes.add(header.pluginVersions);
    bytes.add(_integer(header.extra, 4));
    return bytes.takeBytes();
  }

  /// Repeated protobuf field 1, containing inner field 1's zlib log bytes.
  /// Every finalized row receives CRLF, including the last row.
  static Uint8List mobileActionPayload(List<String> actionRows) {
    if (actionRows.isEmpty ||
        actionRows.any(
          (s) => s.isEmpty || s.contains('\r') || s.contains('\n'),
        )) {
      throw ArgumentError(
        'Supply completed, nonempty, single-line action rows.',
      );
    }
    final zipped = ZLibEncoder().convert(
      utf8.encode('${actionRows.join('\r\n')}\r\n'),
    );
    final inner = [10, ..._varint(zipped.length), ...zipped];
    return Uint8List.fromList([10, ..._varint(inner.length), ...inner]);
  }

  static Uint8List encodeFrame({
    required KugouMainBiHeader header,
    required List<String> actionRows,
  }) {
    final payload = mobileActionPayload(actionRows);
    return Uint8List.fromList([
      ...encodeHeader(header),
      ..._integer(payload.length, 4),
      ..._integer(10033, 4),
      ...payload,
    ]);
  }

  static KugouMainBiRequest buildPost({
    required KugouMainBiHeader header,
    required List<String> actionRows,
    required KugouMainBiKey key,
    required String uuid,
    required int requestTimeSeconds,
    required String pkid,
    String? t2,
  }) {
    if (uuid != key.uuid || pkid.isEmpty || key.cookie.isEmpty) {
      throw ArgumentError(
        'A post must use its own current gen key and batch ID.',
      );
    }
    final frame = encodeFrame(header: header, actionRows: actionRows);
    final body = _aes(true, ZLibEncoder().convert(frame), key.postKey, uuid);
    final values = {
      'uuid': uuid,
      'ver': '${header.clientVersion}',
      'pkid': pkid,
      'cookie': key.cookie,
      'length': '${frame.length}',
      if (t2 != null && t2.isNotEmpty) 't2': t2,
    };
    return KugouMainBiRequest(
      endpoint: postEndpoint,
      query: _query(values, requestTimeSeconds, body),
      body: body,
    );
  }

  /// op3.b.d: native getters return raw JSON seconds without dividing by 1000.
  /// The gen challenge timestamp is milliseconds; these response fields and
  /// the post query timestamp are seconds. No unit inference is performed.
  static int postTimeSeconds(int nowMs, KugouMainBiKey key) =>
      nowMs ~/ 1000 - key.clientTimeSeconds + key.serverTimeSeconds;

  /// Offline inspection primitive; no receipt or credit decision is made here.
  static Uint8List decryptPost(Uint8List body, KugouMainBiKey key) =>
      Uint8List.fromList(
        ZLibDecoder().convert(_aes(false, body, key.postKey, key.uuid)),
      );

  static Uint8List _aes(
    bool encrypt,
    List<int> input,
    String key,
    String uuid,
  ) {
    final iv = Uint8List(16);
    final uuidBytes = _ascii(uuid, 'uuid');
    iv.setRange(0, min(16, uuidBytes.length), uuidBytes);
    final cipher = PaddedBlockCipher('AES/CBC/PKCS7')
      ..init(
        encrypt,
        PaddedBlockCipherParameters(
          ParametersWithIV(
            KeyParameter(Uint8List.fromList(utf8.encode(key))),
            iv,
          ),
          null,
        ),
      );
    return cipher.process(Uint8List.fromList(input));
  }

  static List<int> _ascii(String value, String name) {
    if (value.isEmpty ||
        value.codeUnits.any((byte) => byte < 0x21 || byte > 0x7e)) {
      throw ArgumentError.value(
        value,
        name,
        'Expected nonempty printable ASCII.',
      );
    }
    return value.codeUnits;
  }

  static Uint8List _integer(int value, int length) {
    final bytes = ByteData(length);
    switch (length) {
      case 2:
        bytes.setUint16(0, value, Endian.big);
      case 4:
        bytes.setUint32(0, value, Endian.big);
      case 8:
        bytes.setUint64(0, value, Endian.big);
      default:
        throw ArgumentError.value(length, 'length');
    }
    return bytes.buffer.asUint8List();
  }

  static List<int> _varint(int value) {
    final out = <int>[];
    while (value >= 128) {
      out.add((value & 127) | 128);
      value >>= 7;
    }
    return [...out, value];
  }
}
