import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';
import '../../notifications/notification_models.dart';
import '../../notifications/notification_sources.dart';
import '../domain/kugou_voice_message.dart';
import '../domain/platform_session.dart';
import 'kugou_official_api.dart';
import 'kugou_short_token.dart';
import 'kugou_social_api.dart';

/// Voice uploads are bound to the account that requested the authorization.
/// Upload acknowledgement and private-message acknowledgement are separate.
class KugouVoiceRepository {
  const KugouVoiceRepository(this.api);

  final KugouSocialApi api;
  static const _uploadHost = 'bssulbig.service.kugou.com';
  static const _authorizationHost = 'bsstrackercdngz.kugou.com';
  static const _bucket = 'voicemsg';
  // This is the public client protocol's per-bucket verification material,
  // not an account credential. Keep it local to the voice upload contract.
  static const _bucketVerification = 'c77f76454454eee2';
  static const maxBytes = 1024 * 1024;

  Future<KugouVoiceMessage> upload(
    PlatformSession owner,
    Uint8List bytes, {
    required int seconds,
    Future<void>? abortTrigger,
  }) async {
    api.check(owner);
    if (seconds < 1 ||
        seconds > KugouVoiceMessage.maxSeconds ||
        bytes.isEmpty ||
        bytes.length > maxBytes) {
      throw const KugouOfficialException('录音格式、大小或时长无效');
    }
    final device = await api.registeredDevice();
    api.check(owner);
    final now = api.official.clock().millisecondsSinceEpoch ~/ 1000;
    final identity = {
      'appid': '${owner.kugouAppId}',
      'clientver': '${owner.kugouClientVersion}',
      'dfid': device['dfid'] ?? '-',
      'mid': device['mid'] ?? '',
      'bucket': _bucket,
    };
    // UploadVoiceChatMsg requests the signed type-3 authorization before the
    // v3 binary upload. A legacy v2 grant can be issued successfully yet be
    // rejected by the v3 upload service, so these two contracts must agree.
    final authorizationQuery = {
      ...identity,
      'filename': '',
      'method': 'POST',
      'userid': owner.userId,
      'token': kugouNativeToken(owner, now),
      'clienttime': '$now',
      'version': '${owner.kugouClientVersion}',
      'extranet': '1',
      'loginType': '1',
      'buVerifyCode': md5
          .convert(
            utf8.encode('${owner.kugouAppId}$_bucket$_bucketVerification'),
          )
          .toString(),
    };
    if (authorizationQuery['dfid']!.isEmpty) {
      authorizationQuery['dfid'] = '-';
    }
    authorizationQuery['signature'] = kugouNoticeSignature(
      owner,
      authorizationQuery,
      '',
    );
    // The official type-3 serializer preserves `filename=` on the HTTP wire.
    // Uri's queryParameters constructor drops the equals sign for empty values,
    // even though that value was included in the signed parameter string.
    final encodedAuthorizationQuery = authorizationQuery.entries
        .map((entry) {
          final key = Uri.encodeQueryComponent(entry.key);
          final value = Uri.encodeQueryComponent(entry.value);
          return '$key=$value';
        })
        .join('&');
    final authorization = await _request(
      owner,
      Uri(
        scheme: 'https',
        host: _authorizationHost,
        path: '/v1/upload/auth',
        query: encodedAuthorizationQuery,
      ),
      failure: '酷狗未发放语音上传授权',
      abortTrigger: abortTrigger,
    );
    final grant = authorization['authorization'];
    if (grant is! String || grant.isEmpty || grant.length > 4096) {
      throw const KugouOfficialException('酷狗未发放语音上传授权');
    }
    // Ordinary voice chat signs the upload parameters with body_empty=1.
    // The binary recording is still the HTTP body; it is excluded from signing.
    final upload = {
      ...identity,
      'authorization': grant,
      'extendname': 'm4a',
      'userid': owner.userId,
      'token': kugouNativeToken(
        owner,
        api.official.clock().millisecondsSinceEpoch ~/ 1000,
      ),
      'body_empty': '1',
    };
    upload['signature'] = kugouNoticeSignature(owner, upload, '');
    final receipt = await _request(
      owner,
      Uri.https(_uploadHost, '/v3/upload', upload),
      bytes: bytes,
      failure: '酷狗未确认录音上传',
      abortTrigger: abortTrigger,
    );
    final name = receipt['x-bss-filename'];
    if (receipt['x-bss-bucket'] != _bucket ||
        name is! String ||
        !RegExp(r'^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9]+)?$').hasMatch(name)) {
      throw const KugouOfficialException('酷狗未返回有效的语音上传回执');
    }
    final voice = KugouVoiceMessage.fromPayload(
      'https://voicemsgbssdlbig.kugou.com/$name',
      seconds,
    );
    if (voice == null) {
      throw const KugouOfficialException('酷狗未返回有效的语音地址');
    }
    return voice;
  }

  Future<Map<String, dynamic>> _request(
    PlatformSession owner,
    Uri uri, {
    Uint8List? bytes,
    required String failure,
    Future<void>? abortTrigger,
  }) async {
    api.check(owner);
    try {
      final response = await sendMusicRequest(
        client: api.official.client,
        platform: 'kugou',
        operation: MusicNetworkOperation.kugouVoiceUpload,
        maximumResponseBytes: 64 * 1024,
        abortTrigger: abortTrigger,
        phase: MusicDiagnosticPhase.networkSend,
        build: (abort) {
          final request = http.AbortableRequest(
            bytes == null ? 'GET' : 'POST',
            uri,
            abortTrigger: abort,
          )..followRedirects = false;
          if (bytes != null) {
            request.headers['Content-Type'] = 'application/octet-stream';
            request.bodyBytes = bytes;
          }
          return request;
        },
      );
      api.check(owner);
      final envelope = noticeMap(
        jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true)),
      );
      if (response.statusCode != 200 || '${envelope['status']}' != '1') {
        final code = int.tryParse(
          '${envelope['errcode'] ?? envelope['error_code']}',
        );
        MusicNetworkDiagnostics.shared.record(
          platform: 'kugou',
          operation: MusicNetworkOperation.kugouVoiceUpload,
          outcome: MusicNetworkOutcome.business,
          phase: MusicDiagnosticPhase.responseValidate,
          status: code,
        );
        throw KugouOfficialException(
          '$failure${code == null ? '' : '（错误码 $code）'}',
          serviceCode: code,
        );
      }
      return noticeMap(envelope['data']);
    } on KugouOfficialException {
      rethrow;
    } on Object {
      api.check(owner);
      throw KugouOfficialException(failure);
    }
  }
}
