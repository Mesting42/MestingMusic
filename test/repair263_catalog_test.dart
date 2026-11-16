import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/kugou_listening_profile_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_medal_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_medals_page.dart';
import 'package:mesting_music/shared/widgets/beta_selection_controls.dart';

import 'support/release_152_qa.dart';

const _owner = PlatformSession(
  userId: '7',
  token: 'fixture-base',
  nickname: '示例账号',
  kugouStandardToken: 'fixture-main',
);
const _device = {
  'mid': 'fixture-mid',
  'uuid': 'fixture-uuid',
  'dfid': 'fixture-dfid',
};
final _now = DateTime(2026, 11, 15, 12);

class _UnusedServer implements MusicServer {
  @override
  Future<Uri> start() async =>
      throw StateError('The official catalog must not use the local server');
}

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => _owner;
}

KugouOfficialApi _official(
  Future<http.Response> Function(http.Request) handler, {
  DateTime Function()? clock,
}) => KugouOfficialApi(
  client: MockClient(handler),
  currentIdentity: () => _owner,
  device: () async => _device,
  clock: clock ?? () => _now,
);

http.Response _ok(Map<String, Object?> data) => http.Response(
  jsonEncode({'status': 1, 'error_code': 0, 'data': data}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

KugouListeningProfileRepository _profile(KugouOfficialApi official) =>
    KugouListeningProfileRepository(
      api: MusicPlatformApi(
        server: _UnusedServer(),
        client: MockClient((_) async => throw StateError('Unexpected request')),
      ),
      official: official,
    );

// Field projection of one song from the anonymous module 7 response.
const _recommendation = {
  'hash': '8909E1809908CD8E3BF6CF85D98B93F0',
  'songname': '稻香',
  'author_name': '周杰伦',
  'singerinfo': [
    {'name': '周杰伦', 'id': '3520', 'is_publish': '1'},
  ],
  'mixsongid': '32042828',
  'album_audio_id': '32042828',
  'album_name': '魔杰座',
  'sizable_cover':
      'http://imge.kugou.com/stdmusic/{size}/20241118/20241118160622508429.jpg',
  'time_length': 223,
};

// Model the current medal-page-next schema, including true zeros, omitted
// counts, legacy labels, and one missing title in a partial response.
const _summary = {
  'user_info': {'medal_total': 2},
  'classify_list': [
    {
      'type': 'star',
      'type_name': '乐迷勋章',
      'name': '旧的主分类名称',
      'total': 2,
      'have_total': 7,
      'secondary_menu': [
        {'type': 'singer_energy', 'type_name': '歌手能量', 'have_total': '0'},
        {'type': 'song_publish', 'type_name': '首发收藏'},
        {'type': 'unknown', 'type_name': '   ', 'have_total': 0},
      ],
    },
    {'type': 'listen', 'name': '畅听勋章'},
  ],
};

const _badge = {
  'id': 1,
  'classify_id': 10,
  'type': 'singer_energy',
  'name': '能量勋章',
  'is_light_up': 1,
  'is_exptime': 0,
  'selected_no': 1,
};

void main() {
  setUpAll(initialize151QA);

  test(
    'report module 7 sends one signed request to the official gateway',
    () async {
      var clockReads = 0;
      final requests = <http.Request>[];
      final repo = _profile(
        _official((request) async {
          requests.add(request);
          return _ok({
            'song_list_size': 1,
            'song_list': [_recommendation],
          });
        }, clock: () => _now.add(Duration(seconds: clockReads++))),
      );
      final song = (await repo.reportRecommendations(_owner)).single;
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.scheme, 'https');
      expect(request.url.host, 'gateway.kugou.com');
      expect(
        request.url.path,
        '/everydayrec.service/v2/everyday_song_recommend',
      );
      final query = Map<String, String>.of(request.url.queryParameters);
      final signature = query.remove('signature');
      expect(query['token'], 'fixture-main');
      expect(query['appid'], '1005');
      expect(jsonDecode(request.body), {
        'module_id': 7,
        'platform': 'android',
        'appid': 1005,
        'clientver': int.parse(query['clientver']!),
        'clienttime': int.parse(query['clienttime']!),
        'userid': 7,
        'mid': query['mid'],
      });
      expect(signature, KugouOfficialApi.signature(query, request.body));
      expect(song.title, '稻香');
      expect(song.artist, '周杰伦');
      expect(song.platformSongId, '32042828');
      expect(song.duration, const Duration(seconds: 223));
      expect(Uri.parse(song.coverAsset).host, 'imge.kugou.com');
    },
  );

  test(
    'report distinguishes a real empty list from an unusable response',
    () async {
      var data = <String, Object?>{'song_list': []};
      final repo = _profile(_official((_) async => _ok(data)));
      expect(await repo.reportRecommendations(_owner), isEmpty);
      for (final incomplete in [
        <String, Object?>{},
        {
          'song_list': [
            {'songname': '歌曲标识缺失'},
          ],
        },
      ]) {
        data = incomplete;
        await expectLater(
          repo.reportRecommendations(_owner),
          throwsA(isA<KugouOfficialException>()),
        );
      }
    },
  );

  test(
    'gallery keeps the account, category, owned and page counts distinct',
    () async {
      final repo = KugouMedalRepository(
        _official((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['target_userid'], 7);
          if (request.url.path.endsWith('user_summary_medal')) {
            return _ok({
              ..._summary,
              'medals': [_badge],
            });
          }
          expect(body['type'], 'singer_energy');
          expect(body['page'], 2);
          expect(body['page_size'], 30);
          return _ok({
            'total': 70,
            'have_total': '4',
            'list': [_badge],
          });
        }),
      );
      final summary = await repo.summary(_owner);
      expect(summary.total, 2);
      expect(summary.categoriesIncomplete, isTrue);
      final group = summary.categories.first;
      expect(group.name, '乐迷勋章');
      expect(group.total, 2);
      expect(group.earnedCount, 7);
      expect(group.children.map((c) => c.name), ['歌手能量', '首发收藏']);
      expect(group.children.map((c) => c.earnedCount), [0, null]);
      expect(summary.categories.last.name, '畅听勋章');
      expect(summary.worn.single.selected(1), 1);
      final page = await repo.list(_owner, 'singer_energy', page: 2);
      expect(page.total, 70);
      expect(page.earnedCount, 4);
      expect(page.hasMore, isTrue);
      expect(page.items.single.earned, isTrue);
    },
  );

  testWidgets('gallery shows named filters, actual zero and a partial retry', (
    tester,
  ) async {
    final requested = <String>[];
    final repo = KugouMedalRepository(
      _official((request) async {
        if (request.url.path.endsWith('user_summary_medal')) {
          return _ok(_summary);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requested.add(body['type'] as String);
        return body['type'] == 'singer_energy'
            ? _ok({
                'total': 8,
                'have_total': 0,
                'list': [_badge],
              })
            : _ok({'list': []});
      }),
    );
    final container = ProviderContainer(
      overrides: [
        platformAccountProvider.overrideWith(_Account.new),
        kugouMedalRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
    await container.read(platformAccountProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: capture151Builder(const KugouMedalGalleryPage(session: _owner)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requested, ['singer_energy']);
    expect(find.text('乐迷勋章 2 枚'), findsOneWidget);
    expect(find.text('歌手能量 已获 0/8'), findsOneWidget);
    expect(find.text('首发收藏'), findsOneWidget);
    expect(find.text('0'), findsNothing);
    expect(find.text('部分勋章分类暂未读取'), findsOneWidget);
    expect(find.byType(BetaSelectionChip), findsNWidgets(4));
    await tester.tap(find.text('首发收藏'));
    await tester.pumpAndSettle();
    expect(requested, ['singer_energy', 'song_publish']);
    expect(find.text('这个分类暂未返回徽章'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
