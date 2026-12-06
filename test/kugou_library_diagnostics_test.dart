import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/network/music_network_diagnostics.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';

class _Server implements MusicServer {
  @override
  Future<Uri> start() async => Uri.parse('http://127.0.0.1:12345');
}

void main() {
  for (final entry in {
    '/user/playlist': MusicNetworkOperation.kugouPlaylistRead,
    '/playlist/track/all/new': MusicNetworkOperation.kugouPlaylistTracksRead,
    '/playlist/track/all': MusicNetworkOperation.kugouPlaylistTracksRead,
    '/audio': MusicNetworkOperation.kugouArtistRead,
    '/search': MusicNetworkOperation.kugouArtistRead,
  }.entries) {
    test(
      '${entry.key} preserves 30227 with its fixed diagnostic stage',
      () async {
        final diagnostics = MusicNetworkDiagnostics.shared..clear();
        var calls = 0;
        final api =
            MusicPlatformApi(
                server: _Server(),
                client: MockClient((request) async {
                  calls++;
                  expect(
                    request.headers['Authorization'],
                    contains('synthetic-private-token'),
                  );
                  return http.Response(
                    jsonEncode({'status': 0, 'error_code': 30227}),
                    502,
                  );
                }),
              )
              ..session = const PlatformSession(
                userId: '123456',
                token: 'synthetic-private-token',
              );
        await expectLater(
          api.get(entry.key, query: {'listid': 'private-list'}),
          throwsA(
            isA<MusicPlatformException>().having(
              (error) => error.code,
              'code',
              '30227',
            ),
          ),
        );
        expect(calls, 1); // Business rejection is never retried as transport.
        expect(
          diagnostics.rows.map((event) => event['operation']),
          everyElement(entry.value.name),
        );
        expect(diagnostics.rows.last['status'], 30227);
        final report = diagnostics.export();
        for (final secret in [
          'synthetic-private-token',
          'private-list',
          '123456',
          entry.key,
          'Authorization',
        ]) {
          expect(report, isNot(contains(secret)));
        }
      },
    );
  }
  test('singer read is distinct from follow/unfollow mutations', () {
    expect(
      KugouSocialApi.operation(KugouSocialRoute.singerFollowInfo),
      MusicNetworkOperation.kugouSingerFollowRead,
    );
    expect(
      KugouSocialApi.operation(KugouSocialRoute.singerFollow),
      MusicNetworkOperation.kugouSocialFollow,
    );
    expect(
      KugouSocialApi.operation(KugouSocialRoute.singerUnfollow),
      MusicNetworkOperation.kugouSocialFollow,
    );
  });
}
