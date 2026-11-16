import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';
import '../../notifications/notification_sources.dart';
import '../domain/platform_session.dart';
import 'kugou_official_api.dart';
import 'kugou_short_token.dart';
import 'kugou_v4_grade_protocol.dart';

enum KugouSocialRoute {
  friends('relationuser.kugou.com', '/v2/friends_list'),
  following('relationuser.kugou.com', '/v4/follow_list'),
  fans('relationuser.kugou.com', '/v3/fans_list'),
  visitors('usercenter.kugou.com', '/v3/get_visitors'),
  friendRecommendations(
    'acsing.kugou.com',
    '/sing7/relation/json/v2/friend_recommend_list',
  ),
  friendRecommendationsAfterFollow(
    'acsing.kugou.com',
    '/sing7/relation/json/v2/friend_recommend_after_follow',
  ),
  chatRelation('gateway.kugou.com', '/relationuser/v3/get_rel'),
  // UikitMsgSendApi uses the dedicated message host. The relation gateway
  // accepts the read contracts above, but it does not acknowledge this write
  // contract reliably and returns the generic business-error response.
  chatSend('msg.mobile.kugou.com', '/v3/chat/push/'),
  // ChatGetFriendInfoProtocol and the public profile use the same relation
  // response. The ta_info object contains the profile fields and relation.
  profile('gateway.kugou.com', '/relationuser/v3/get_rel'),
  follow('relationuser.kugou.com', '/v2/follow'),
  unfollow('relationuser.kugou.com', '/v1/unfollow'),
  // FollowListen's current official base is m2fxgroup/genting/v4. The older
  // gateway/yiqiting prefix can return a generic status=0 even with a valid
  // room payload, which made every pair action look unconfirmed.
  invitations('m2fxgroup.kugou.com', '/genting/v4/member/friends'),
  createRoom('m2fxgroup.kugou.com', '/genting/v4/musicroom/init'),
  enterRoom('m2fxgroup.kugou.com', '/genting/v4/musicroom/enter'),
  roomStatus('m2fxgroup.kugou.com', '/genting/v4/musicroom/get_status'),
  roomHeartbeat('m2fxgroup.kugou.com', '/genting/v4/member/rpt'),
  roomMembers('m2fxgroup.kugou.com', '/genting/v4/musicroom/userlist'),
  roomCode('m2fxgroup.kugou.com', '/genting/v4/musicroom/getcode'),
  invite('m2fxgroup.kugou.com', '/genting/v4/member/batch_invite'),
  closeRoom('m2fxgroup.kugou.com', '/genting/v4/musicroom/close'),
  quitRoom('m2fxgroup.kugou.com', '/genting/v4/musicroom/quit'),
  roomMessage('m2fxgroup.kugou.com', '/genting/v4/musicroom/message'),
  atmosphere('m2fxgroup.kugou.com', '/genting/v4/musicroom/update_dress'),
  playerSnapshot('m2fxgroup.kugou.com', '/genting/v4/music/sync_player'),
  playerAction('m2fxgroup.kugou.com', '/genting/v4/music/player_opr'),
  switchSong('m2fxgroup.kugou.com', '/genting/v4/music/sw'),
  history(
    'm2fxgroup.kugou.com',
    '/genting/v4/history/getUserListenHistoryList',
  ),
  frequent('m2fxgroup.kugou.com', '/genting/v4/history/getUserListenTopX'),
  sessionReport(
    'm2fxgroup.kugou.com',
    '/genting/v4/history/getOneListenReport',
  ),
  partnerReport(
    'm2fxgroup.kugou.com',
    '/genting/v4/history/getUserListenReport',
  );

  const KugouSocialRoute(this.host, this.path);
  final String host, path;
}

/// Native relation-center auth is distinct from both the H5 signature and
/// the raw RSA envelope used by the listening-level protocol.
class KugouSocialApi {
  KugouSocialApi(this.official);
  final KugouOfficialApi official;
  Future<Map<String, String>>? _device;

  Future<Map<String, String>> registeredDevice() => _device ??= _readDevice();

  Future<Map<String, String>> _readDevice() async {
    try {
      return await official.device();
    } on Object {
      _device = null;
      rethrow;
    }
  }

  static final _publicKey = RSAPublicKey(
    BigInt.parse(
      'c8006ed03842d2628209bd314984ca5ed6cfe06e30c95f9d4704d9c49791d7a935'
      'ba950ecb0bc8ebf5f5994f0bac927a7eb151b3c1de343303fa539c83136eccfd7d'
      '7e511e2dbce18eaa9f784c9b50d443e75865979e0a5e216e46c684066a8d6b998'
      '580bbaa22d73f5790286bb14742e83244e44db6d707ffe162c5c7002d45',
      radix: 16,
    ),
    BigInt.from(65537),
  );

  // listen.usersdkparam.apprsa, observed in the public Kugou config response
  // and 20.8.8 DEX. ko5.b uses PKCS#1 v1.5 with randomized padding.
  static String relationKey(Map<String, Object?> values) {
    final cipher = PKCS1Encoding(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(_publicKey));
    final bytes = cipher.process(
      Uint8List.fromList(utf8.encode(jsonEncode(values))),
    );
    return bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
  }

  void check(PlatformSession owner) {
    if (!official.isCurrent(owner) ||
        official.currentIdentity()?.kugouBiCredential !=
            owner.kugouBiCredential) {
      throw const KugouOfficialException('酷狗账号已变化，请重新打开页面');
    }
  }

  String nativeToken(PlatformSession owner, int seconds) {
    final auth = owner.kugouBiCredential;
    if (auth == null) return owner.kugouOfficialToken;
    return KugouShortToken.calculate(
      longToken: auth.longToken,
      totpKey: auth.totpKey,
      serverTimeSeconds: seconds,
    );
  }

  Future<Object?> relation(
    KugouSocialRoute route,
    PlatformSession owner, {
    Map<String, Object?> fields = const {},
    Map<String, String> headers = const {},
    Map<String, Object?> sealedFields = const {},
    bool singleEnvelope = false,
  }) {
    return _request(
      route,
      owner,
      headers: headers,
      makeBody: (seconds) {
        final token = nativeToken(owner, seconds);
        if (singleEnvelope) {
          return {
            ...fields,
            'userid': int.parse(owner.userId),
            'p': KugouV4GradeProtocol.sealExchangeKey(
              jsonEncode({
                'clienttime': seconds,
                'token': token,
                ...sealedFields,
              }),
            ),
          };
        }
        final secret = KugouV4GradeProtocol.createExchangeSecret();
        return {
          ...fields,
          if (route != KugouSocialRoute.chatRelation) 'plat': 1,
          'userid': int.parse(owner.userId),
          'p': relationKey({'clienttime': seconds, 'key': secret}),
          'params': KugouV4GradeProtocol.sealExchangeParams(
            jsonEncode({'token': token, ...sealedFields}),
            secret,
          ),
        };
      },
    );
  }

  Future<Object?> listen(
    KugouSocialRoute route,
    PlatformSession owner, {
    Map<String, Object?> fields = const {},
  }) {
    return _request(
      route,
      owner,
      makeBody: (seconds) => {
        ...fields,
        'userid': int.parse(owner.userId),
        'token': nativeToken(owner, seconds),
      },
    );
  }

  /// Recommendation is an older relation-center contract. It uses the
  /// account/device query signature observed in RecommendFriendProtocol rather
  /// than the encrypted relation body used by friends_list and get_ta_info.
  Future<Object?> friendRecommendations(
    PlatformSession owner, {
    String afterUserId = '',
  }) async {
    check(owner);
    try {
      final device = await registeredDevice();
      check(owner);
      final now = official.clock().millisecondsSinceEpoch;
      final route = afterUserId.isEmpty
          ? KugouSocialRoute.friendRecommendations
          : KugouSocialRoute.friendRecommendationsAfterFollow;
      final query = <String, String>{
        'appid': '${owner.kugouAppId}',
        'token': owner.kugouOfficialToken,
        'pid': owner.userId,
        'version': '${owner.kugouClientVersion}',
        'platform': '1',
        'device': device['dfid'] ?? '',
        'times': '$now',
        'channel': 'android',
        'device2': device['uuid'] ?? '',
        'mid': device['mid'] ?? '',
        'playerId': owner.userId,
        'addrStatus': '0',
        'KG-TID': '200',
        'qqAppId': '205141',
        'playerIdList': '-1',
        if (afterUserId.isNotEmpty) 't_uid': afterUserId,
      };
      query['sign'] = kugouNoticeSignature(owner, query, '');
      final response = await sendMusicRequest(
        client: official.client,
        platform: 'kugou',
        operation: MusicNetworkOperation.other,
        timeout: const Duration(seconds: 12),
        maximumResponseBytes: 2 * 1024 * 1024,
        phase: MusicDiagnosticPhase.networkSend,
        build: (abort) => http.AbortableRequest(
          'GET',
          Uri.https(route.host, route.path, query),
          abortTrigger: abort,
        )..headers.addAll({'Accept': 'application/json'}),
      );
      check(owner);
      if (response.statusCode != 200) {
        throw const KugouOfficialException('酷狗推荐服务响应异常，请重试');
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) throw const FormatException();
      final payload = Map<String, dynamic>.from(decoded);
      if (payload.containsKey('status') && '${payload['status']}' != '1') {
        throw const KugouOfficialException('酷狗暂未返回好友推荐，请稍后重试');
      }
      return payload['data'] ?? payload;
    } on KugouOfficialException {
      rethrow;
    } on MusicTransportException catch (error) {
      check(owner);
      throw KugouOfficialException(error.message, outcome: error.outcome);
    } on Object {
      check(owner);
      throw const KugouOfficialException('好友推荐暂时无法读取');
    }
  }

  Future<Object?> sendChat(
    PlatformSession owner,
    Map<String, Object?> fields,
  ) => _request(KugouSocialRoute.chatSend, owner, makeBody: (_) => fields);

  Future<Object?> history(
    KugouSocialRoute route,
    PlatformSession owner,
    Map<String, String> query,
  ) => _request(route, owner, h5Query: query);

  Future<Object?> _request(
    KugouSocialRoute route,
    PlatformSession owner, {
    Map<String, String>? h5Query,
    Map<String, Object?> Function(int seconds)? makeBody,
    Map<String, String> headers = const {},
  }) async {
    check(owner);
    try {
      final device = await registeredDevice();
      check(owner);
      final now = official.clock().millisecondsSinceEpoch;
      final body = makeBody == null ? '' : jsonEncode(makeBody(now ~/ 1000));
      final h5 = h5Query != null;
      final historyIndex =
          route == KugouSocialRoute.history ||
          route == KugouSocialRoute.frequent;
      final query = {
        ...?h5Query,
        ...device,
        'appid': '${owner.kugouAppId}',
        'clientver': historyIndex ? '1000' : '${owner.kugouClientVersion}',
        'clienttime': '${h5 && !historyIndex ? now : now ~/ 1000}',
        if (route == KugouSocialRoute.friends ||
            route == KugouSocialRoute.following ||
            route == KugouSocialRoute.follow ||
            route == KugouSocialRoute.unfollow)
          'plat': '1',
        if (route == KugouSocialRoute.chatSend) ...{
          'userid': owner.userId,
          // UikitMsgSendApi uses ParamGenerator.T, which reads n1's current
          // login token. Relationship calls use o1's short token instead.
          'token': owner.kugouOfficialToken,
        },
        if (h5) ...{
          'srcappid': '2919',
          'userid': owner.userId,
          'token': owner.kugouOfficialToken,
        },
      };
      query['signature'] = h5
          ? KugouOfficialApi.signature(query, body)
          : kugouNoticeSignature(owner, query, body);
      final response = await sendMusicRequest(
        client: official.client,
        platform: 'kugou',
        operation: MusicNetworkOperation.other,
        timeout: const Duration(seconds: 12),
        maximumResponseBytes: 2 * 1024 * 1024,
        phase: MusicDiagnosticPhase.networkSend,
        build: (abort) {
          final request =
              http.AbortableRequest(
                  makeBody == null ? 'GET' : 'POST',
                  Uri.https(route.host, route.path, query),
                  abortTrigger: abort,
                )
                ..followRedirects = false
                ..headers.addAll({
                  'Accept': 'application/json',
                  if (makeBody != null)
                    'Content-Type': 'application/json;charset=utf-8',
                  if (h5) 'Origin': 'https://activity.kugou.com',
                  ...headers,
                });
          if (makeBody != null) request.body = body;
          return request;
        },
      );
      check(owner);
      if (response.statusCode != 200) {
        throw const KugouOfficialException('酷狗社交服务响应异常，请重试');
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) throw const FormatException();
      if ('${decoded['status']}' != '1') {
        final code = '${decoded['errcode'] ?? decoded['error_code']}';
        final login = const {'20018', '30000', '90116'}.contains(code);
        throw KugouOfficialException(
          login ? '请重新验证酷狗登录后再试' : '酷狗未确认这次操作，请稍后重试',
          loginRequired: login,
          serviceCode: int.tryParse(code),
          outcome: MusicNetworkOutcome.business,
        );
      }
      return decoded['data'] ?? decoded;
    } on KugouOfficialException {
      rethrow;
    } on MusicTransportException catch (error) {
      check(owner);
      throw KugouOfficialException(error.message, outcome: error.outcome);
    } on Object {
      check(owner);
      throw const KugouOfficialException('酷狗社交资料暂时无法读取');
    }
  }
}
