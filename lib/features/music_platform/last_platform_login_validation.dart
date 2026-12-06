import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/cache/browse_response_cache.dart';
import '../../core/network/music_http_client.dart';
import 'data/last_platform_login.dart';
import 'data/music_platform_api.dart';
import 'music_platform_providers.dart';
import 'netease/netease_providers.dart';
import 'netease/netease_request_exception.dart';
import 'netease/netease_session.dart';
import 'qishui/qishui_api.dart';
import 'qishui/qishui_providers.dart';

typedef LastPlatformLoginValidator =
    Future<LastPlatformLogin?> Function(LastPlatformLogin);

/// Check a saved login in a private request jar before it can reach the live
/// player. A rejection needs fresh login. An ambiguous response stays retryable.
final lastPlatformLoginValidatorProvider = Provider<LastPlatformLoginValidator>(
  (ref) =>
      (saved) => BrowseResponseCache.live(() async {
        switch (saved) {
          case LastKugouLogin(:final session):
            final client = MusicHttpClient();
            final api = MusicPlatformApi(
              server: ref.read(musicServerProvider),
              client: client,
            )..session = session;
            try {
              final reply = await api
                  .get('/user/detail', expectedSession: session)
                  .timeout(const Duration(seconds: 12));
              final data = MusicPlatformApi.objectMap(reply['data']);
              final ownProfile = data.isEmpty ? reply : data;
              final uid = ownProfile['userid'] ?? ownProfile['user_id'];
              if (uid != null && '$uid' != session.userId) return null;
              if (uid == null && ownProfile['nickname'] == null) {
                throw const FormatException('Missing Kugou account profile');
              }
              return saved;
            } on MusicPlatformException catch (error) {
              if (const {'20017', '20018'}.contains(error.code)) return null;
              rethrow;
            } finally {
              client.close();
            }

          case LastNeteaseLogin(:final session):
            final api = ref.read(neteaseApiProvider).loginClient()
              ..configure(session);
            final Map<String, dynamic> reply;
            try {
              reply = await api
                  .call(
                    '/login/status',
                    expectedCredential: session.credentialId,
                  )
                  .timeout(const Duration(seconds: 12));
            } on MusicPlatformException catch (error) {
              if (const {'301', '302', '401'}.contains(error.code) ||
                  error is NeteaseRequestException && error.httpStatus == 401) {
                return null;
              }
              rethrow;
            }
            final data = MusicPlatformApi.objectMap(reply['data']);
            final status = data.isEmpty ? reply : data;
            final code = status['code'];
            if (code != null && '$code' != '200') {
              if (const {'301', '302', '401'}.contains('$code')) return null;
              throw const FormatException('Unknown NetEase login status');
            }
            final account = MusicPlatformApi.objectMap(status['account']);
            final profile = MusicPlatformApi.objectMap(status['profile']);
            final user = account['id'] ?? profile['userId'];
            if (user == null &&
                !status.containsKey('account') &&
                !status.containsKey('profile')) {
              throw const FormatException('Missing NetEase account status');
            }
            if ('$user' != session.userId ||
                (api.cookies['MUSIC_U'] ?? '').isEmpty) {
              return null;
            }
            return LastNeteaseLogin(
              NeteaseSession(
                userId: session.userId,
                cookies: api.cookies,
                deviceId: session.deviceId,
                nickname: '${profile['nickname'] ?? session.nickname}',
                avatarUrl: '${profile['avatarUrl'] ?? session.avatarUrl}',
              ),
            );

          case LastQishuiLogin(:final session):
            final api = ref.read(qishuiApiProvider).loginClient()
              ..configure(session);
            try {
              final reply = await api
                  .request(
                    '/luna/me',
                    get: true,
                    expectedCredential: session.credentialId,
                  )
                  .timeout(const Duration(seconds: 12));
              final profile = MusicPlatformApi.objectMap(reply['my_info']);
              final user = profile['id'];
              if (user == null) {
                throw const FormatException('Missing Qishui account profile');
              }
              if ('$user' != session.userId) return null;
              final updated = api.snapshot(
                session.userId,
                name: '${profile['nickname'] ?? session.nickname}',
                avatar: session.avatarUrl,
              );
              return updated.complete ? LastQishuiLogin(updated) : null;
            } on QishuiException catch (error) {
              if (error.kind == QishuiFailureKind.authentication) return null;
              rethrow;
            } finally {
              api.dispose();
            }
        }
      }),
);
