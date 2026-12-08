import 'dart:io' show HttpDate;
import '../../../core/platform/windows_desktop.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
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
  searchUsers('gateway.kugou.com', '/extsearchservice/v3/user_search'),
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
  profile('usercenter.kugou.com', '/v5/get_ta_info'),
  ownProfile('usercenter.kugou.com', '/v3/get_my_info'),
  profilePlaylistCount(
    'gateway.kugou.com',
    '/cloudlist.service/v1/get_user_abstract',
  ),
  profileAvatarPendant('welfare.kugou.com', '/pendant/v2/get_user_pendant'),
  profileMultiBackground('relationuser.kugou.com', '/v1/get_ta_multi_bg'),
  profileFans('relationuser.kugou.com', '/v2/t_fans_list'),
  profileFollowing('relationuser.kugou.com', '/v3/t_follow_list'),
  // ChatSendProtocol's ordinary friend route is listen.mcenter.url.chat_send_v1.
  // The official gateway provides TLS for the configured legacy service.
  chatSend('gateway.kugou.com', '/msg.mobile/v1/chat/send'),
  offlineMessages('gateway.kugou.com', '/msg.mobile/v3/sync/fetch'),
  chatHistory('gateway.kugou.com', '/msg.mobile/v3/msgtag/history'),
  follow('gateway.kugou.com', '/relation.user/v2/follow'),
  unfollow('relationuser.kugou.com', '/v1/unfollow'),
  singerFollow('gateway.kugou.com', '/followservice/v3/follow_singer'),
  singerUnfollow('gateway.kugou.com', '/followservice/v3/unfollow_singer'),
  singerFollowInfo('gateway.kugou.com', '/followservice/v1/get_follow_info'),
  // FollowListen's current official base is m2fxgroup/genting/v4. The older
  // gateway/yiqiting prefix can return a generic status=0 even with a valid
  // room payload, which made every pair action look unconfirmed.
  invitations('m2fxgroup.kugou.com', '/genting/v4/member/friends'),
  createRoom('m2fxgroup.kugou.com', '/genting/v4/musicroom/init'),
  roomDiscovery(
    'gateway.kugou.com',
    '/homediscoverrec/v1/client/listen_together',
  ),
  enterRoom('m2fxgroup.kugou.com', '/genting/v4/musicroom/enter'),
  roomStatus('m2fxgroup.kugou.com', '/genting/v4/musicroom/get_status'),
  roomHeartbeat('m2fxgroup.kugou.com', '/genting/v4/member/rpt'),
  roomMembers('m2fxgroup.kugou.com', '/genting/v4/musicroom/userlist'),
  roomCode('m2fxgroup.kugou.com', '/genting/v4/musicroom/getcode'),
  invite('m2fxgroup.kugou.com', '/genting/v4/member/batch_invite'),
  closeRoom('m2fxgroup.kugou.com', '/genting/v4/musicroom/close'),
  quitRoom('m2fxgroup.kugou.com', '/genting/v4/musicroom/quit'),
  roomMessage('m2fxgroup.kugou.com', '/genting/v4/musicroom/message'),
  voiceConfig('m2fxgroup.kugou.com', '/genting/v4/mic/getMicConfig'),
  voicePermission('m2fxgroup.kugou.com', '/genting/v4/mic/checkCanMic'),
  atmosphere('m2fxgroup.kugou.com', '/genting/v4/musicroom/update_dress'),
  playerSnapshot('m2fxgroup.kugou.com', '/genting/v4/music/sync_player'),
  playerAction('m2fxgroup.kugou.com', '/genting/v4/music/player_opr'),
  switchSong('m2fxgroup.kugou.com', '/genting/v4/music/sw'),
  roomPlaylist('m2fxgroup.kugou.com', '/genting/v4/music/fetch_list'),
  addRoomSongs('m2fxgroup.kugou.com', '/genting/v4/music/add'),
  editRoomSongs('m2fxgroup.kugou.com', '/genting/v4/music/edit'),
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

  static MusicNetworkOperation operation(KugouSocialRoute route) =>
      switch (route) {
        KugouSocialRoute.follow ||
        KugouSocialRoute.singerFollow ||
        KugouSocialRoute.singerUnfollow ||
        KugouSocialRoute.unfollow => MusicNetworkOperation.kugouSocialFollow,
        KugouSocialRoute.chatSend => MusicNetworkOperation.kugouPrivateSend,
        KugouSocialRoute.createRoom ||
        KugouSocialRoute.enterRoom ||
        KugouSocialRoute.invite ||
        KugouSocialRoute.closeRoom ||
        KugouSocialRoute.quitRoom ||
        KugouSocialRoute.roomMessage ||
        KugouSocialRoute.playerAction ||
        KugouSocialRoute.switchSong ||
        KugouSocialRoute.addRoomSongs ||
        KugouSocialRoute.editRoomSongs ||
        KugouSocialRoute.atmosphere => MusicNetworkOperation.kugouTogetherWrite,
        _ => MusicNetworkOperation.kugouSocialRead,
      };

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
        final token = kugouNativeToken(owner, seconds);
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
          // SingerFollowDataModel uses SystemUtils.c3 -> b33.b.p, whose
          // Android value is the string "0". Relation-center account routes
          // retain their own numeric platform value.
          if (route != KugouSocialRoute.chatRelation)
            'plat':
                route == KugouSocialRoute.singerFollow ||
                    route == KugouSocialRoute.singerUnfollow ||
                    route == KugouSocialRoute.singerFollowInfo
                ? '0'
                : 1,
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
        'userid': route == KugouSocialRoute.profilePlaylistCount
            ? owner.userId
            : int.parse(owner.userId),
        'token': kugouNativeToken(owner, seconds),
      },
    );
  }

  /// FollowListen's initial short-queue recommendations use the room variant
  /// of Discover. It has a separate endpoint from ordinary listening and FM.
  Future<Object?> roomDiscovery(
    PlatformSession owner, {
    required int limit,
    required Future<void> abortTrigger,
  }) => _request(
    KugouSocialRoute.roomDiscovery,
    owner,
    abortTrigger: abortTrigger,
    extraQuery: {
      'platform': 'android',
      'module_key': 'home_discover_rec',
      'module_id': '1',
      'userid': owner.userId,
    },
    makeBody: (_) => {
      'support': 'only_song',
      'userid': int.parse(owner.userId),
      'recall_type': 'song',
      'today_play_num': 0,
      'pagesize': limit.clamp(3, 30),
      'go_ky_extra': const [
        {'key': 'play_mode', 'val': '2'},
        {'key': 'no_mv_ret', 'val': '1'},
      ],
    },
  );

  /// The mic endpoints use AbsFollowListenBaseProtocol.a/b (GET), while room
  /// mutations use j/k (JSON POST). Keep their parameters in the signed query
  /// so the server sees the room and account in the expected request location.
  Future<Object?> listenGet(
    KugouSocialRoute route,
    PlatformSession owner, {
    Map<String, String> fields = const {},
  }) => _request(
    route,
    owner,
    makeQuery: (seconds) => {
      ...fields,
      'userid': owner.userId,
      'token': kugouNativeToken(owner, seconds),
    },
  );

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

  Future<Object?> offlineMessages(PlatformSession owner) =>
      _request(KugouSocialRoute.offlineMessages, owner);

  /// The exact tag is obtained from a confirmed conversation/sync record.
  /// Reuse the current request's registered device, clock and account guard;
  /// do not construct a second client with an independent login snapshot.
  Future<Object?> chatHistory(
    PlatformSession owner,
    String tag, {
    String before = '',
  }) => _request(
    KugouSocialRoute.chatHistory,
    owner,
    extraQuery: {
      'tag': tag,
      'filter': '1',
      'pagesize': '30',
      if (before.isNotEmpty) 'maxid': before,
    },
  );

  /// SearchUserProtocol.b/c uses a string timestamp in the encrypted envelope.
  /// Only this allowlisted route is used;
  /// search cancellation must not continue publishing to an old query/account.
  Future<Object?> searchUsers(
    PlatformSession owner, {
    required String query,
    int page = 1,
    Future<void>? abortTrigger,
  }) {
    final text = query.trim();
    if (text.isEmpty || text.runes.length > 100 || page < 1 || page > 1000) {
      throw const KugouOfficialException('请检查要搜索的用户');
    }
    return _request(
      KugouSocialRoute.searchUsers,
      owner,
      abortTrigger: abortTrigger,
      makeBody: (seconds) {
        final secret = KugouV4GradeProtocol.createExchangeSecret();
        return {
          'userid': int.parse(owner.userId),
          'page': page,
          'pagesize': 20,
          'p': relationKey({'clienttime': '$seconds', 'key': secret}),
          'params': KugouV4GradeProtocol.sealExchangeParams(
            jsonEncode({
              'token': kugouNativeToken(owner, seconds),
              'query': text,
            }),
            secret,
          ),
        };
      },
    );
  }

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
    Future<void>? abortTrigger,
    Map<String, String> extraQuery = const {},
    Map<String, String> Function(int seconds)? makeQuery,
    int? correctedTime,
    bool relationGateway = false,
  }) async {
    check(owner);
    final contacts =
        isWindowsDesktop &&
        (route == KugouSocialRoute.friends ||
            route == KugouSocialRoute.following ||
            route == KugouSocialRoute.fans);
    try {
      final device = await registeredDevice();
      check(owner);
      final now = correctedTime ?? official.clock().millisecondsSinceEpoch;
      final legacyRelation =
          route == KugouSocialRoute.follow ||
          route == KugouSocialRoute.unfollow;
      final bodyFields = makeBody?.call(now ~/ 1000);
      if (legacyRelation && bodyFields != null) {
        // AbsUserInfoRequestPackage + AddFollowRequestPackage uses the legacy
        // appid/appkey/clientver/time MD5 key INSIDE JSON. Its query is dfid
        // only. Profile/follow-list routes override that base with a signed
        // query; that override does not describe follow/unfollow's wire format.
        final appKey = owner.kugouAppId == 1005
            ? 'OIlwieks28dk2k092lksi2UIkp'
            : 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
        bodyFields.remove('plat');
        bodyFields.addAll({
          'appid': owner.kugouAppId,
          'clientver': owner.kugouClientVersion,
          'mid': device['mid'],
          'clienttime': now ~/ 1000,
          'key': md5
              .convert(
                utf8.encode(
                  '${owner.kugouAppId}$appKey${owner.kugouClientVersion}${now ~/ 1000}',
                ),
              )
              .toString(),
          'dfid': device['dfid'],
        });
      }
      final body = bodyFields == null ? '' : jsonEncode(bodyFields);
      final h5 = h5Query != null;
      final historyIndex =
          route == KugouSocialRoute.history ||
          route == KugouSocialRoute.frequent;
      final query = legacyRelation
          ? <String, String>{'dfid': device['dfid'] ?? '-'}
          : {
              ...?h5Query,
              ...device,
              'appid': '${owner.kugouAppId}',
              'clientver': historyIndex
                  ? '1000'
                  : '${owner.kugouClientVersion}',
              'clienttime': '${h5 && !historyIndex ? now : now ~/ 1000}',
              if (route == KugouSocialRoute.following ||
                  route == KugouSocialRoute.follow ||
                  route == KugouSocialRoute.unfollow ||
                  route == KugouSocialRoute.profile ||
                  route == KugouSocialRoute.profileFans ||
                  route == KugouSocialRoute.profileFollowing ||
                  route == KugouSocialRoute.ownProfile)
                'plat': '1',
              if (route == KugouSocialRoute.searchUsers) 'plat': '1',
              if (route == KugouSocialRoute.chatSend ||
                  route == KugouSocialRoute.offlineMessages ||
                  route == KugouSocialRoute.chatHistory) ...{
                'userid': owner.userId,
                // ParamGenerator.T reads LoginHelper.n, which calculates a short
                // token when the official account has issued the required material.
                'token': kugouNativeToken(owner, now ~/ 1000),
              },
              if (route == KugouSocialRoute.offlineMessages)
                'machine': 'Android',
              if (h5) ...{
                'srcappid': '2919',
                'userid': owner.userId,
                'token': owner.kugouOfficialToken,
              },
              ...extraQuery,
              ...?makeQuery?.call(now ~/ 1000),
            };
      if (!legacyRelation) {
        query['signature'] = h5
            ? KugouOfficialApi.signature(query, body)
            : kugouNoticeSignature(owner, query, body);
      }
      final response = await sendMusicRequest(
        client: official.client,
        platform: 'kugou',
        operation: operation(route),
        timeout: Duration(seconds: contacts && !relationGateway ? 7 : 12),
        maximumResponseBytes: 2 * 1024 * 1024,
        phase: MusicDiagnosticPhase.networkSend,
        abortTrigger: abortTrigger,
        build: (abort) {
          final request =
              http.AbortableRequest(
                  makeBody == null ? 'GET' : 'POST',
                  relationGateway
                      ? Uri.https(
                          'gateway.kugou.com',
                          '/relation.user${route.path}',
                          query,
                        )
                      : Uri.https(route.host, route.path, query),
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
      // Some legacy rejections contain non-UTF8 text. Numeric service codes
      // and JSON keys are ASCII and must survive even if that text is malformed.
      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map) throw const FormatException();
      if ('${decoded['status']}' != '1') {
        final code = '${decoded['errcode'] ?? decoded['error_code']}';
        MusicNetworkDiagnostics.shared.record(
          platform: 'kugou',
          operation: operation(route),
          outcome: MusicNetworkOutcome.business,
          phase: MusicDiagnosticPhase.responseValidate,
          status: int.tryParse(code),
        );
        if (contacts && code == '20006' && correctedTime == null) {
          final serverTime = _relationServerTime(response.headers['date'], now);
          if (serverTime != null) {
            // Retry the read once, signing a new body and query for the same
            // account using the date returned by the validated HTTPS host.
            return await _request(
              route,
              owner,
              h5Query: h5Query,
              makeBody: makeBody,
              headers: headers,
              abortTrigger: abortTrigger,
              extraQuery: extraQuery,
              makeQuery: makeQuery,
              correctedTime: serverTime,
              relationGateway: relationGateway,
            );
          }
        }
        final login =
            (contacts && code == '20006') ||
            const {'20018', '30000', '90116'}.contains(code);
        final failure = switch (route) {
          KugouSocialRoute.createRoom => '酷狗未确认创建一起听房间',
          KugouSocialRoute.roomCode => '酷狗未确认生成一起听邀请码',
          KugouSocialRoute.invite => '酷狗未确认发送好友邀请',
          KugouSocialRoute.roomMessage => '酷狗未确认发送房间消息',
          _ => '酷狗未确认这次操作',
        };
        throw KugouOfficialException(
          '${login ? '请重新验证酷狗登录后再试' : failure}'
          '${int.tryParse(code) == null ? '' : '（错误码 $code）'}',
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
      // Retry these reads on the relation service's HTTPS gateway after a
      // connection failure. Each attempt signs for the same active account.
      if (contacts &&
          !relationGateway &&
          const {
            MusicNetworkOutcome.connection,
            MusicNetworkOutcome.dns,
            MusicNetworkOutcome.tls,
            MusicNetworkOutcome.timeout,
          }.contains(error.outcome)) {
        return _request(
          route,
          owner,
          h5Query: h5Query,
          makeBody: makeBody,
          headers: headers,
          abortTrigger: abortTrigger,
          extraQuery: extraQuery,
          makeQuery: makeQuery,
          relationGateway: true,
        );
      }
      throw KugouOfficialException(error.message, outcome: error.outcome);
    } on Object {
      check(owner);
      throw const KugouOfficialException('酷狗社交资料暂时无法读取');
    }
  }
}

/// Ignore missing, stale-looking or already aligned response dates. A server
/// date is used for at most one rejected read and never saved as device time.
int? _relationServerTime(String? header, int sent) {
  if (header == null) return null;
  try {
    final server = HttpDate.parse(header).millisecondsSinceEpoch;
    final drift = (server - sent).abs();
    return drift >= 30 * 1000 && drift <= 24 * 60 * 60 * 1000 ? server : null;
  } on FormatException {
    return null;
  }
}
