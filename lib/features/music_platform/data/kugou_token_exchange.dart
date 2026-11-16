import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

import '../domain/platform_session.dart';
import 'kugou_short_token.dart';
import 'kugou_v4_grade_protocol.dart';

/// Main Android QR follow-up login, as used by UserLogin with login type 2.
/// It exchanges a freshly authorized QR credential for the listening token
/// and its timing key. The exchange is separate from the existing grade check.
class KugouTokenExchange {
  KugouTokenExchange({
    required String userId,
    required String qrToken,
    required Map<String, String> device,
    required int nowMs,
    String? secret,
  }) : _userId = userId,
       _secret = secret ?? KugouV4GradeProtocol.createExchangeSecret() {
    if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(_secret)) {
      throw const FormatException('Invalid Kugou exchange key');
    }
    final seconds = nowMs ~/ 1000;
    body = jsonEncode({
      'dfid': device['dfid'],
      'plat': 1,
      'userid': userId,
      'clienttime_ms': '$nowMs',
      // A QR authorization does not have an earlier native device token.
      't1': '',
      't2': '',
      'pk': KugouV4GradeProtocol.sealExchangeKey(
        jsonEncode({'clienttime_ms': '$nowMs', 'key': _secret}),
      ),
      'p3': _sealQrToken(qrToken, seconds),
      'params': KugouV4GradeProtocol.sealExchangeParams(
        jsonEncode({'users': const []}),
        _secret,
      ),
      'need_toneinfo': 1,
    });
    final query = <String, String>{
      'appid': KugouV4GradeProtocol.standardAppId,
      'clientver': '20889',
      'clienttime': '$seconds',
      for (final name in ['mid', 'uuid', 'dfid']) name: device[name]!,
    };
    query['signature'] = KugouV4GradeProtocol.signature(query, body);
    endpoint = Uri.https(
      'gateway.kugou.com',
      '/login.user/v5/login_by_token',
      query,
    );
  }

  final String _userId;
  final String _secret;
  late final Uri endpoint;
  late final String body;

  static String _sealQrToken(String token, int seconds) {
    // The apk's NativeParams._x serializes the two values as JSON. Its
    // LoginAESEncrypt uses these fixed protocol bytes and lowercase hex.
    // This envelope handles formatting. HTTPS secures the network exchange.
    final bytes =
        _cipher(
          encrypt: true,
          key: '90b8382a1bb4ccdcf063102053fd75b8',
          iv: 'f063102053fd75b8',
        ).process(
          Uint8List.fromList(
            utf8.encode(jsonEncode({'clienttime': seconds, 'token': token})),
          ),
        );
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  KugouBiCredential decode(Map<String, dynamic> response) {
    // Normalize all decoder failures before they reach UI or diagnostics. In
    // particular, FormatException.source can contain credential-bearing data.
    try {
      final rawData = response['data'];
      final data = rawData is String && rawData.length <= 32768
          ? jsonDecode(rawData)
          : rawData;
      if ('${response['status']}' != '1' ||
          data is! Map ||
          '${data['userid']}' != _userId) {
        throw const FormatException();
      }
      final encrypted = data['secu_params'];
      if (encrypted is! String ||
          encrypted.length > 16384 ||
          !RegExp(r'^(?:[0-9a-fA-F]{2})+$').hasMatch(encrypted)) {
        throw const FormatException();
      }
      final bytes = Uint8List.fromList([
        for (var i = 0; i < encrypted.length; i += 2)
          int.parse(encrypted.substring(i, i + 2), radix: 16),
      ]);
      final secretHash = md5.convert(utf8.encode(_secret)).toString();
      final plaintext = _cipher(
        encrypt: false,
        key: secretHash,
        iv: secretHash.substring(16),
      ).process(bytes);
      final fields = jsonDecode(utf8.decode(plaintext));
      final token = fields is Map ? fields['token'] : null;
      final totpKey = data['totp_key'];
      final serverTimestamp = int.tryParse('${data['totp_server_timestamp']}');
      if (token is! String ||
          totpKey is! String ||
          serverTimestamp == null ||
          serverTimestamp <= 0 ||
          serverTimestamp > 0xffffffff ||
          !KugouShortToken.supports(token, totpKey)) {
        throw const FormatException();
      }
      return KugouBiCredential(
        longToken: token,
        totpKey: totpKey,
        serverTimestamp: serverTimestamp,
      );
    } on Object {
      throw const FormatException('Invalid Kugou playback authorization');
    }
  }

  static PaddedBlockCipher _cipher({
    required bool encrypt,
    required String key,
    required String iv,
  }) => PaddedBlockCipher('AES/CBC/PKCS7')
    ..init(
      encrypt,
      PaddedBlockCipherParameters(
        ParametersWithIV(
          KeyParameter(Uint8List.fromList(utf8.encode(key))),
          Uint8List.fromList(utf8.encode(iv)),
        ),
        null,
      ),
    );
}
