import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';
import '../domain/platform_session.dart';
import '../kugou_listening_profile_providers.dart';
import 'kugou_official_api.dart';
import 'kugou_v4_grade_protocol.dart';

enum KugouEffectRoute {
  soundIndex('ocean.kugou.com', '/v5/sound_index/index'),
  topConfig('ocean.kugou.com', '/v5/sound_index/top_config'),
  cards('ocean.kugou.com', '/v5/sound_index/get_card'),
  deviceMatch('ocean.kugou.com', '/v5/sound_index/device_match'),
  dtsList('gateway.kugou.com', '/ocean/v5/sound/dts_list'),
  dtsDetail('gateway.kugou.com', '/ocean/v5/sound/dts_sound_info'),
  ambientCategories(
    'gateway.kugou.com',
    '/ocean/v6/sound_virtual/classify',
    ambient: true,
  ),
  ambientSounds(
    'gateway.kugou.com',
    '/ocean/v6/sound_virtual/sound_list',
    ambient: true,
  ),
  cloudSettings(
    'gateway.kugou.com',
    '/miniyueku/v1/sound/pull_general_switch',
    account: true,
  ),
  search(
    'mobileservice.kugou.com',
    '/api/v5/sound/search',
    searchHeaders: true,
  ),
  hotwords(
    'mobileservice.kugou.com',
    '/api/v5/sound/search_hotword',
    searchHeaders: true,
  ),
  trialList('gateway.kugou.com', '/ocean/v5/sound_trial/list', trial: true),
  vipDetail(
    'gateway.kugou.com',
    '/vipos/v1/vip_info/detail/query',
    account: true,
  ),
  trialCheck('gateway.kugou.com', '/ocean/v5/sound_trial/check', trial: true),
  trialReceive(
    'gateway.kugou.com',
    '/ocean/v5/sound_trial/receive',
    trial: true,
  );

  const KugouEffectRoute(
    this.host,
    this.path, {
    this.trial = false,
    this.searchHeaders = false,
    this.ambient = false,
    this.account = false,
  });

  final String host;
  final String path;
  final bool trial;
  final bool searchHeaders;
  final bool ambient;
  final bool account;
  bool get requiresStandardAccount => trial || account;
}

final kugouEffectApiProvider = Provider<KugouEffectApi>((ref) {
  final official = ref.watch(kugouListeningProfileRepositoryProvider).official;
  return KugouEffectApi(official);
});

/// Sound-index and trial requests use the native 1005 ParamGenerator.p
/// signature. The fixed route determines whether account credentials are sent.
class KugouEffectApi {
  const KugouEffectApi(this._official);

  final KugouOfficialApi _official;

  DateTime now() => _official.clock();

  void checkOwner(PlatformSession? owner, {required bool trial}) {
    if (owner == null) {
      if (trial) {
        throw const KugouOfficialException(
          '此音效功能需要酷狗主版授权',
          loginRequired: true,
        );
      }
      return;
    }
    if (!_official.isCurrent(owner) ||
        owner.platform != MusicPlatform.kugou ||
        (int.tryParse(owner.userId) ?? 0) <= 0) {
      throw const KugouOfficialException('酷狗账号已变化，请重新打开页面');
    }
    if (trial && owner.kugouStandardToken.isEmpty) {
      throw const KugouOfficialException('此音效功能需要酷狗主版授权', loginRequired: true);
    }
  }

  Future<Object> request(
    KugouEffectRoute route, {
    PlatformSession? owner,
    Map<String, String> params = const {},
    Map<String, Object?>? body,
  }) async {
    checkOwner(owner, trial: route.requiresStandardAccount);
    if ((body != null) != (route == KugouEffectRoute.trialReceive)) {
      throw ArgumentError('Invalid Kugou effect request method');
    }
    if (body != null &&
        (body.length != 3 ||
            body['trial_activity_id'] is! int ||
            (body['trial_activity_id'] as int) <= 0 ||
            body['activity_recv_times'] != 0 ||
            body['group'] != 202301)) {
      throw ArgumentError('Invalid Kugou trial claim fields');
    }
    final device = await _official.device();
    checkOwner(owner, trial: route.requiresStandardAccount);
    final allowed = switch (route) {
      KugouEffectRoute.soundIndex => {'userid', 'vip_type'},
      KugouEffectRoute.cards => {'ids'},
      KugouEffectRoute.deviceMatch => {'bluetooth_name'},
      KugouEffectRoute.dtsDetail => {'sound_id'},
      KugouEffectRoute.ambientSounds => {'classify', 'page', 'pagesize'},
      KugouEffectRoute.search => {
        'keyword',
        'sound_ver',
        'earphone_vip',
        'super_vip',
        'page',
        'pagesize',
        'api_ver',
      },
      KugouEffectRoute.trialCheck => {'trial_activity_id'},
      _ => const <String>{},
    };
    if (params.keys.any((key) => !allowed.contains(key))) {
      throw ArgumentError('Invalid Kugou effect request fields');
    }
    final clientTime = '${now().millisecondsSinceEpoch ~/ 1000}';
    final query = <String, String>{
      ...params,
      'appid': KugouV4GradeProtocol.standardAppId,
      'clientver': KugouV4GradeProtocol.standardClientVersion,
      if (route.searchHeaders) 'plat': '0',
      if (!route.searchHeaders) ...{
        'clienttime': clientTime,
        for (final field in ['dfid', 'mid', 'uuid']) field: device[field] ?? '',
      },
      if (route.ambient) ...{
        // b1's public calls use ParamGenerator.E(32/33), whose restricted
        // identifier branch sends '-'. Keep the public variant here.
        'uuid': '-',
        'plat': '0',
        'version': KugouV4GradeProtocol.standardClientVersion,
      },
      if (route.trial) 'group': '202301',
      if (route == KugouEffectRoute.vipDetail) ...{
        // Native VIP info uses these credential fields, unlike sound trials.
        'kugouid': owner!.userId,
        'clientappid': KugouV4GradeProtocol.standardAppId,
        'clienttoken': owner.kugouStandardToken,
        'infotype': '0',
        'level_flag': '1',
        'tone_flag': '1',
        'tone_packet': '1',
        'nameplate_flag': '1',
        'fancy_flag': '1',
      } else if (route.requiresStandardAccount) ...{
        'userid': owner!.userId,
        'token': owner.kugouStandardToken,
      },
    };
    final encoded = body == null ? '' : jsonEncode(body);
    query['signature'] = KugouV4GradeProtocol.signature(query, encoded);
    final response = await sendMusicRequest(
      client: _official.client,
      platform: 'kugou',
      operation: body == null
          ? MusicNetworkOperation.read
          : MusicNetworkOperation.other,
      timeout: const Duration(seconds: 15),
      maximumResponseBytes: 3 * 1024 * 1024,
      build: (abort) {
        checkOwner(owner, trial: route.requiresStandardAccount);
        final request =
            http.AbortableRequest(
                body == null ? 'GET' : 'POST',
                Uri.https(route.host, route.path, query),
                abortTrigger: abort,
              )
              ..followRedirects = false
              ..headers['Accept'] = 'application/json'
              ..headers['Cache-Control'] = 'no-cache';
        if (route == KugouEffectRoute.vipDetail) {
          request.headers['KG-TID'] = '524';
        }
        if (route.searchHeaders) {
          // j0.e places clienttime, mid and dfid in HTTP headers. They are
          // excluded from the separate query signed by ParamGenerator.d.
          request.headers.addAll({
            'clienttime': clientTime,
            'mid': device['mid'] ?? '',
            'dfid': device['dfid'] ?? '-',
          });
        }
        if (body != null) {
          request.headers['Content-Type'] = 'application/json;charset=utf-8';
          request.body = encoded;
        }
        return request;
      },
    );
    checkOwner(owner, trial: route.requiresStandardAccount);
    if (response.statusCode != 200) {
      throw const KugouOfficialException('酷狗音效服务暂时不可用');
    }
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid Kugou effect response');
    }
    final errors = [
      for (final field in ['errcode', 'error_code', 'err_code', 'errno'])
        if (value.containsKey(field)) int.tryParse('${value[field]}'),
    ];
    final rejected = errors.any((code) => code == null || code != 0);
    final code = errors.whereType<int>().where((code) => code != 0).firstOrNull;
    if ('${value['status']}' != '1' || rejected) {
      throw KugouOfficialException(
        code == 32004 ? '这项试听已经过期' : '酷狗音效操作未完成，请稍后重试',
        serviceCode: code,
      );
    }
    final rawData = value['data'];
    final data = route == KugouEffectRoute.vipDetail && rawData is String
        ? jsonDecode(rawData)
        : rawData;
    if (data is! Map<String, dynamic> && data is! List) {
      throw const FormatException('Invalid Kugou effect response data');
    }
    return data as Object;
  }
}
