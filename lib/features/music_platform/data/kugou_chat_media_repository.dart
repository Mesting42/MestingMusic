import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';
import '../../notifications/notification_models.dart';
import '../../notifications/notification_sources.dart';
import '../domain/kugou_chat_content.dart';
import '../domain/platform_session.dart';
import 'kugou_official_api.dart';
import 'kugou_short_token.dart';
import 'kugou_social_api.dart';

/// Ordinary photo upload is independent from message submission. An uploaded
/// object becomes a chat message only after sendImage receives its own receipt.
/// The official q/n uploader uses the imagemsg bucket and normal BSS endpoint.
class KugouChatMediaRepository {
  const KugouChatMediaRepository(this.api);

  final KugouSocialApi api;
  static const maxBytes = 10 * 1024 * 1024;
  static const _bucket = 'imagemsg';
  // Public per-bucket verification material from official m.d.e, independent
  // from account credentials and the voicemsg bucket's verification material.
  static const _bucketVerification = 'b8a37aa141c842f9';

  Future<KugouChatImage> uploadImage(
    PlatformSession owner,
    Uint8List bytes, {
    required int width,
    required int height,
    Future<void>? abortTrigger,
  }) async {
    api.check(owner);
    final extension = _extension(bytes);
    if (bytes.isEmpty ||
        bytes.length > maxBytes ||
        extension == null ||
        width <= 0 ||
        height <= 0 ||
        width > 32768 ||
        height > 32768) {
      throw const KugouOfficialException('图片格式或大小无效，请重新选择');
    }
    final device = await api.registeredDevice();
    api.check(owner);
    final now = api.official.clock().millisecondsSinceEpoch ~/ 1000;
    final identity = {
      'appid': '${owner.kugouAppId}',
      'clientver': '${owner.kugouClientVersion}',
      'dfid': device['dfid']?.isNotEmpty == true ? device['dfid']! : '-',
      'mid': device['mid'] ?? '',
      'bucket': _bucket,
    };
    // vk3.b.f requests type 3 with loginType=1 before q.r uploads the binary.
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
    authorizationQuery['signature'] = kugouNoticeSignature(
      owner,
      authorizationQuery,
      '',
    );
    // Preserve filename= because the empty value participates in signing.
    final query = authorizationQuery.entries
        .map(
          (entry) =>
              '${Uri.encodeQueryComponent(entry.key)}='
              '${Uri.encodeQueryComponent(entry.value)}',
        )
        .join('&');
    final authorization = await _request(
      owner,
      Uri(
        scheme: 'https',
        host: 'bsstrackercdngz.kugou.com',
        path: '/v1/upload/auth',
        query: query,
      ),
      failure: '酷狗未发放图片上传授权',
      abortTrigger: abortTrigger,
    );
    final grant = authorization['authorization'];
    if (grant is! String || grant.isEmpty || grant.length > 4096) {
      throw const KugouOfficialException('酷狗未发放图片上传授权');
    }
    final upload = {
      ...identity,
      'authorization': grant,
      'extendname': extension,
      'userid': owner.userId,
      'token': kugouNativeToken(
        owner,
        api.official.clock().millisecondsSinceEpoch ~/ 1000,
      ),
      // q enables signing with an empty signing body. The actual binary is
      // transmitted as application/octet-stream, exactly as n.q specifies.
      'body_empty': '1',
    };
    upload['signature'] = kugouNoticeSignature(owner, upload, '');
    final receipt = await _request(
      owner,
      Uri.https('bssul.service.kugou.com', '/v3/upload', upload),
      bytes: bytes,
      failure: '酷狗未确认图片上传',
      abortTrigger: abortTrigger,
    );
    final name = receipt['x-bss-filename'];
    if (receipt['x-bss-bucket'] != _bucket ||
        name is! String ||
        !RegExp(r'^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9]+)?$').hasMatch(name)) {
      throw const KugouOfficialException('酷狗未返回有效的图片上传回执');
    }
    final photo = KugouChatImage.fromPayload(202, {
      // vk3.b.h uses BSS type 2 for imagemsg. Preserve this service URL.
      'url': 'http://imagemsg.bssdl.kugou.com/$name',
      'width': width,
      'height': height,
    });
    if (photo == null) {
      throw const KugouOfficialException('酷狗未返回有效的图片地址');
    }
    return photo;
  }

  /// Picker file names and MIME hints can be stale after image conversion.
  /// The BSS extension follows the actual encoded image signature.
  static String? _extension(Uint8List bytes) {
    if (bytes.length < 12) return null;
    if (bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) return 'jpg';
    if (bytes[0] == 0x89 &&
        ascii.decode(bytes.sublist(1, 4), allowInvalid: true) == 'PNG' &&
        bytes[4] == 13 &&
        bytes[5] == 10 &&
        bytes[6] == 26 &&
        bytes[7] == 10) {
      return 'png';
    }
    final prefix = ascii.decode(bytes.sublist(0, 6), allowInvalid: true);
    if (prefix == 'GIF87a' || prefix == 'GIF89a') return 'gif';
    if (prefix.startsWith('RIFF') &&
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP') {
      return 'webp';
    }
    return null;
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
        operation: MusicNetworkOperation.other,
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
      final envelope = noticeMap(jsonDecode(utf8.decode(response.bodyBytes)));
      if (response.statusCode != 200 || '${envelope['status']}' != '1') {
        final code = int.tryParse(
          '${envelope['errcode'] ?? envelope['error_code']}',
        );
        throw KugouOfficialException(
          '$failure${code == null ? '' : '（错误码 $code）'}',
          serviceCode: code,
        );
      }
      return noticeMap(envelope['data']);
    } on KugouOfficialException {
      rethrow;
    } on MusicTransportException catch (error) {
      api.check(owner);
      throw KugouOfficialException(error.message, outcome: error.outcome);
    } on Object {
      api.check(owner);
      throw KugouOfficialException(failure);
    }
  }
}
