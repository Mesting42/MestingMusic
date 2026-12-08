import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../core/network/music_http_client.dart';
import '../../core/network/music_network_diagnostics.dart';
import '../../core/network/kugou_playback_diagnostics.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/data/kugou_social_api.dart';
import '../music_platform/domain/platform_session.dart';
import '../notifications/notification_models.dart';

/// Official Concept 5.2.9 uses rmservice biz 1012 for a friend pair, while
/// md3Music's original music rooms use biz 1009. Neither is a main-app v4 room.
/// Keep this allowlist separate so a supplemental main login can never select
/// the app id, token, or endpoint used for Concept room playback.
enum KugouConceptPairRoute {
  create('/rmservice/v1/group/create', write: true, groupAuth: true),
  join('/rmservice/v1/group/join', write: true, groupAuth: true),
  status('/rmservice/v1/user/get_status', groupAuth: true),
  heartbeat('/rmservice/v1/group/heartbeat', groupAuth: true),
  leave('/rmservice/v1/group/leave', write: true, groupAuth: true),
  dismiss('/rmservice/v1/group/dismiss', write: true, groupAuth: true),
  info('/youth/v1/genting/get_musicroom_info', get: true),
  inviteInfo('/youth/v1/genting/get_invite_info', get: true),
  privateRecord('/youth/v1/genting/get_private_record', get: true),
  invite('/youth/v1/genting/invite', write: true),
  initialize('/youth/v1/genting/init_musicroom', write: true),
  snapshot('/youth/v1/genting/music_sync_player'),
  playlist('/youth/v1/genting/music_fetch_list'),
  add('/youth/v2/genting/music_add', write: true),
  player('/youth/v1/genting/music_player_opr', write: true),
  select('/youth/v1/genting/music_sw', write: true),
  playback('/youth/v1/genting/music_reqcmd'),
  chat('/rmservice/v1/group/chat', write: true, groupAuth: true),
  chatHistory('/rmservice/v1/group/msg_history', groupAuth: true);

  const KugouConceptPairRoute(
    this.path, {
    this.get = false,
    this.write = false,
    this.groupAuth = false,
  });
  final String path;
  final bool get, write, groupAuth;
}

/// One guarded account and registered device back every request. The signature
/// covers the exact serialized JSON, including the empty POST body {}.
class KugouConceptPairApi {
  KugouConceptPairApi(this.social);
  final KugouSocialApi social;

  static const business = '1012';
  static const eventPrefix = 'concept1012:';
  static const _key = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';

  static String signature(Map<String, String> query, String body) {
    final keys = query.keys.where((key) => key != 'signature').toList()..sort();
    final fields = keys.map((key) => '$key=${query[key]}').join();
    return md5.convert(utf8.encode('$_key$fields$body$_key')).toString();
  }

  Future<Map<String, dynamic>> call(
    KugouConceptPairRoute route,
    PlatformSession owner, {
    Map<String, Object?> query = const {},
    Map<String, Object?> body = const {},
  }) async {
    social.check(owner);
    final device = await social.registeredDevice();
    social.check(owner);
    final fields = <String, Object?>{
      if (route.groupAuth) ...{
        'userid': owner.userId,
        'token': owner.token,
        'biz': business,
      },
      ...body,
    };
    final encoded = route.get ? '' : jsonEncode(fields);
    final trace =
        route == KugouConceptPairRoute.invite ||
        route == KugouConceptPairRoute.create ||
        route == KugouConceptPairRoute.join;
    String fingerprint(Object? value) =>
        sha256.convert(utf8.encode('$value')).toString().substring(0, 8);
    if (trace && kugouPlaybackDiagnosticsEnabled) {
      traceKugouPlayback(
        'concept route=${route.name} phase=request appid=3116 '
        'owner=${fingerprint(owner.userId)} peer=${fingerprint(query['invitee_id'])}',
      );
    }
    final params = <String, String>{
      ...device,
      'appid': '3116',
      'clientver': '11590',
      'clienttime': '${social.official.clock().millisecondsSinceEpoch ~/ 1000}',
      if (!route.groupAuth) ...{'userid': owner.userId, 'token': owner.token},
      for (final entry in query.entries)
        if (entry.value != null) entry.key: '${entry.value}',
    };
    params['signature'] = signature(params, encoded);
    final response = await sendMusicRequest(
      client: social.official.client,
      platform: 'kugou',
      operation: route.write
          ? MusicNetworkOperation.kugouTogetherWrite
          : MusicNetworkOperation.kugouSocialRead,
      timeout: const Duration(seconds: 12),
      maximumResponseBytes: 2 * 1024 * 1024,
      phase: MusicDiagnosticPhase.networkSend,
      build: (abort) {
        final request = http.AbortableRequest(
          route.get ? 'GET' : 'POST',
          Uri.https('gateway.kugou.com', route.path, params),
          abortTrigger: abort,
        )..followRedirects = false;
        request.headers['Accept'] = 'application/json';
        if (!route.get) {
          request.headers['Content-Type'] = 'application/json;charset=utf-8';
          request.body = encoded;
        }
        return request;
      },
    );
    social.check(owner);
    if (response.statusCode != 200) {
      throw const KugouOfficialException('概念版一起听暂时无法连接，请重试');
    }
    final result = noticeMap(
      jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true)),
    );
    if (trace && kugouPlaybackDiagnosticsEnabled) {
      traceKugouPlayback(
        'concept route=${route.name} phase=response '
        'status=${result['status']} code=${result['error_code'] ?? result['errcode'] ?? 0}',
      );
    }
    if ('${result['status']}' != '1') {
      final code = int.tryParse('${result['error_code'] ?? result['errcode']}');
      throw KugouOfficialException(
        switch (code) {
          20006 => '当前账号已有概念版一起听房间，请先恢复该房间',
          20005 || 55006 => '概念版一起听房间已结束，请重新邀请',
          51002 || 90116 => '概念版登录已失效，请重新登录酷狗账号',
          _ => '概念版一起听未完成请求${code == null ? '' : '（$code）'}，请重试',
        },
        serviceCode: code,
        loginRequired: code == 51002 || code == 90116,
      );
    }
    return noticeMap(result['data']);
  }
}
