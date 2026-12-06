import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../domain/platform_session.dart';
import 'music_platform_api.dart';
import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';

/// 明确列举已从官版20.8.6或它实际加载的官方H5代码核实的服务。
/// 调用方不能传任意主机，也不能借查询参数覆盖账号归属。
enum KugouOfficialRoute {
  medalSummary('medal.kugou.com', '/v3/medal/user_summary_medal'),
  medalList('medal.kugou.com', '/v1/medal/user_medal_list'),
  medalLevels('medal.kugou.com', '/v1/medal/user_medal_levels'),
  medalDetail('medal.kugou.com', '/v1/medal/user_medal_detail'),
  medalWear('medal.kugou.com', '/v1/medal/append_wear'),
  medalSelect('medal.kugou.com', '/v1/medal/batch_select_medal'),
  medalReceive('medal.kugou.com', '/v1/user_center/receive_medal'),
  medalHave('medal.kugou.com', '/v1/medal/get_user_have'),
  levelInfo('songplay.kugou.com', '/v1/listen_level/my_info'),
  levelRank('songplay.kugou.com', '/v1/listen_level/rank'),
  levelLike('songplay.kugou.com', '/v1/listen_level/like_user'),
  levelUnlike('songplay.kugou.com', '/v1/listen_level/unlike_user'),
  rankCities('userinfo.user.kugou.com', '/v1/get_rank_citylist'),
  setRankCity('userinfo.user.kugou.com', '/v1/set_rank_city'),
  statistics('lstatistics2.kugou.com', '/v1/listen_statistics'),
  // The report H5 routes everydayrec through its default isGateway rewrite.
  reportRecommendations(
    'gateway.kugou.com',
    '/everydayrec.service/v2/everyday_song_recommend',
  ),
  listenRewardTask(
    'gateway.kugou.com',
    '/youth/v1/activity/get_listen_song_task',
  ),
  listenRewardClaim(
    'gateway.kugou.com',
    '/youth/v1/recharge/receive_vip_listen_song',
  ),
  friendRank('gateway.kugou.com', '/songplay/v1/rank/friend_play_duration'),
  medals('gateway.kugou.com', '/medal/v2/user_center/my_medals'),
  medalConfigs('gateway.kugou.com', '/medal/v1/medal/configs'),
  medalTotal('gateway.kugou.com', '/medal/v2/medal/user_total'),
  annual2019('inventory2018.kugou.com', '/v1/user_year_2019/get_data'),
  annual2020('inventory2018.kugou.com', '/v1/user_year_2020/get_data'),
  annual2021('inventory2018.kugou.com', '/v1/user_year_2021/get_data'),
  annual2022('inventory2018.kugou.com', '/v1/user_year_2022/get_data'),
  annual2023('inventory2018.kugou.com', '/v1/user_year_2023/get_data'),
  annualOverview('inventory2018.kugou.com', '/v1/user_year/song_count_stats'),
  annual('inventory2018.kugou.com', '/v1/user_year/get_data');

  const KugouOfficialRoute(this.host, this.path);
  final String host, path;
}

class KugouOfficialException implements Exception {
  const KugouOfficialException(
    this.message, {
    this.loginRequired = false,
    this.outcome,
    this.serviceCode,
  });
  final String message;
  final bool loginRequired;
  final MusicNetworkOutcome? outcome;
  final int? serviceCode;
  @override
  String toString() => message;
}

/// 签名按官方H5已发布的2919协议完成，按实际授权使用3116或1005身份。
/// 不能将Lite token改标成1005。网络回执和账号变化都在返回结果前核对。
class KugouOfficialApi {
  KugouOfficialApi({
    required this.client,
    required this.currentIdentity,
    required this.device,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final http.Client client;
  final PlatformSession? Function() currentIdentity;
  final Future<Map<String, String>> Function() device;
  final DateTime Function() clock;
  static const _h5Key = 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt';

  static String signature(Map<String, String> query, String body) {
    final keys = query.keys.where((k) => k != 'signature').toList()..sort();
    return md5
        .convert(
          utf8.encode(
            '$_h5Key${keys.map((k) => '$k=${query[k]}').join()}$body$_h5Key',
          ),
        )
        .toString();
  }

  static Future<Map<String, String>> registeredDevice(
    MusicPlatformApi api,
  ) async {
    await api.ensureRegisteredDevice();
    final directory = await getApplicationSupportDirectory();
    final file = File(
      '${directory.path}/music_platform/runtime/device_info.json',
    );
    if (!await file.exists() || await file.length() > 16384) {
      throw const KugouOfficialException('设备注册尚未完成，请稍后重试');
    }
    final data = jsonDecode(await file.readAsString());
    if (data is! Map) {
      throw const KugouOfficialException('设备信息读取失败，请重试');
    }
    final values = {
      for (final k in ['mid', 'uuid', 'dfid']) k: '${data[k] ?? ''}',
    };
    if (values.values.any((v) => v.isEmpty || v == '-' || v.length > 128)) {
      throw const KugouOfficialException('设备注册尚未完成，请稍后重试');
    }
    return values;
  }

  bool isCurrent(PlatformSession owner) =>
      currentIdentity()?.platform == MusicPlatform.kugou &&
      currentIdentity()?.userId == owner.userId &&
      currentIdentity()?.token == owner.token &&
      currentIdentity()?.kugouAppId == owner.kugouAppId &&
      currentIdentity()?.kugouStandardToken == owner.kugouStandardToken;
  void _check(PlatformSession owner) {
    if (!isCurrent(owner)) {
      throw const KugouOfficialException('账号已变化，请重新打开页面');
    }
  }

  Future<Map<String, dynamic>> request(
    KugouOfficialRoute route,
    PlatformSession owner, {
    Map<String, String> query = const {},
    Map<String, Object?>? body,
  }) async {
    _check(owner);
    final identity = await device();
    _check(owner);
    final requestTime = clock().millisecondsSinceEpoch;
    final claim = route == KugouOfficialRoute.listenRewardClaim;
    final conceptReward = claim || route == KugouOfficialRoute.listenRewardTask;
    final encoded = body == null
        ? ''
        : jsonEncode({
            ...body,
            if (route == KugouOfficialRoute.reportRecommendations) ...{
              // 42240.X puts these identity fields into the JSON body as well as
              // the shared signed query. Caller fields cannot override this owner.
              'appid': owner.kugouAppId,
              'clientver': owner.kugouClientVersion,
              'clienttime': requestTime ~/ 1000,
              'userid': int.parse(owner.userId),
              'mid': identity['mid'],
            },
          });
    final report =
        route.host == 'lstatistics2.kugou.com' ||
        route.host == 'inventory2018.kugou.com' ||
        route.host == 'gateway.kugou.com';
    final parameters = <String, String>{
      // 身份字段始终由本次实际授权生成，调用方查询参数无权覆盖或混入。
      for (final entry in query.entries)
        if (!{
          'userid',
          'token',
          'clienttoken',
          'kugouid',
          'appid',
          'clientver',
          'clienttime',
          'mid',
          'uuid',
          'dfid',
          'srcappid',
          'signature',
        }.contains(entry.key))
          entry.key: entry.value,
      ...identity,
      'srcappid': '2919',
      // The youth reward belongs to the retained Concept credential.
      'appid': conceptReward ? '3116' : '${owner.kugouAppId}',
      'clientver': conceptReward ? '11440' : '${owner.kugouClientVersion}',
      // 听歌报告显式按秒；新版等级/勋章H5通用签名补全使用毫秒。
      'clienttime':
          '${report && !conceptReward ? requestTime ~/ 1000 : requestTime}',
      'userid': owner.userId,
      if (route.host == 'inventory2018.kugou.com' &&
          route != KugouOfficialRoute.annualOverview) ...{
        // 官版年度报告采用 year 模式，不能把普通token参数套到年度合同。
        'kugouid': owner.userId, 'clienttoken': owner.kugouOfficialToken,
      } else
        'token': conceptReward ? owner.token : owner.kugouOfficialToken,
    };
    parameters['signature'] = signature(parameters, encoded);
    final headers = {
      'Accept': 'application/json',
      'Cache-Control': 'no-cache',
      'Referer': conceptReward
          ? 'https://activity.kugou.com/'
          : 'https://h5.kugou.com/',
      'Origin': conceptReward
          ? 'https://activity.kugou.com'
          : 'https://h5.kugou.com',
    };
    if (body != null) {
      headers['Content-Type'] = 'application/json;charset=utf-8';
    }
    final operation = switch (route) {
      KugouOfficialRoute.listenRewardTask =>
        MusicNetworkOperation.rewardQualification,
      KugouOfficialRoute.listenRewardClaim => MusicNetworkOperation.rewardClaim,
      KugouOfficialRoute.statistics => MusicNetworkOperation.kugouReportRead,
      _ => MusicNetworkOperation.read,
    };
    try {
      // One bounded transaction covers headers AND body, with real abort and
      // no retry of uncertain writes (likes, medal wearing/claims or cities).
      final response = await sendMusicRequest(
        client: client,
        platform: 'kugou',
        operation: operation,
        timeout: const Duration(seconds: 15),
        maximumResponseBytes: 4 * 1024 * 1024,
        phase: MusicDiagnosticPhase.networkSend,
        build: (abort) {
          final request =
              http.AbortableRequest(
                  body != null || claim ? 'POST' : 'GET',
                  Uri.https(route.host, route.path, parameters),
                  abortTrigger: abort,
                )
                ..followRedirects = false
                ..headers.addAll(headers);
          if (body != null) request.body = encoded;
          return request;
        },
      );
      _check(owner);
      if (response.statusCode != 200) {
        throw const KugouOfficialException(
          '酷狗服务响应异常，请重试',
          outcome: MusicNetworkOutcome.http,
        );
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) {
        throw const FormatException();
      }
      final payload = Map<String, dynamic>.from(decoded);
      if (conceptReward) return payload; // The task has its own business codes.
      if ('${payload['status']}' != '1') {
        final code = '${payload['errcode'] ?? payload['error_code'] ?? ''}';
        // listen-report-next 1_0_510 treats 30000 as its empty report,
        // not expired authorization. Scope this meaning to this exact route:
        // another service may use the same numeric code differently.
        if (route == KugouOfficialRoute.statistics && code == '30000') {
          return {
            'status': 1,
            'data': {'mesting_official_no_listening': true},
          };
        }
        final auth = {'30000', '20018'}.contains(code);
        MusicNetworkDiagnostics.shared.record(
          platform: 'kugou',
          operation: operation,
          outcome: MusicNetworkOutcome.business,
          status: int.tryParse(code),
          phase: MusicDiagnosticPhase.responseValidate,
        );
        throw KugouOfficialException(
          auth ? '该官方服务需要重新验证酷狗登录' : '酷狗暂未返回这项资料，请重试',
          loginRequired: auth,
          outcome: MusicNetworkOutcome.business,
        );
      }
      return payload;
    } on KugouOfficialException {
      rethrow;
    } on MusicTransportException catch (error) {
      throw KugouOfficialException(error.message, outcome: error.outcome);
    } catch (_) {
      // A received but malformed payload is distinct from DNS/TLS/timeout.
      // Only closed categories are retained, never the signed URL or body.
      MusicNetworkDiagnostics.shared.record(
        platform: 'kugou',
        operation: operation,
        outcome: MusicNetworkOutcome.format,
        phase: MusicDiagnosticPhase.responseDecode,
      );
      throw const KugouOfficialException(
        '酷狗资料格式异常，请稍后重试',
        outcome: MusicNetworkOutcome.format,
      );
    }
  }
}
