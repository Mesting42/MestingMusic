import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/experience/presentation/music_functions_page.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/netease/full/netease_catalog.dart';
import 'package:mesting_music/features/music_platform/netease/full/netease_content.dart';
import 'package:mesting_music/features/music_platform/netease/full/netease_full_page.dart';
import 'package:mesting_music/features/music_platform/netease/full/netease_full_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_item_artwork.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/platform_capabilities.dart';
import 'package:mesting_music/features/recognition/song_recognition_page.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'netease_v112_listening_test.dart' show session;
import 'support/release_133_qa.dart';

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => const PlatformSession(
    platform: MusicPlatform.netease,
    userId: '7',
    token: 'fixture-only',
  );
}

NeteaseEndpoint _endpoint(String route, String category) => NeteaseEndpoint(
  route: route,
  title: category,
  tab: '功能',
  category: category,
  description: '',
  parameters: const [],
  write: false,
);

http.Response _reply(Map<String, Object?> data) => http.Response(
  jsonEncode({'code': 200, 'data': data}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences preferences;
  setUpAll(() async {
    await initialize133QA();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.record/messages'),
          (_) async => null,
        );
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  test(
    'history retains date covers and resolves missing covers from day details',
    () async {
      const cover = 'https://p1.music.126.net/list-cover.jpg';
      const songCover = 'https://p1.music.126.net/album-cover.jpg';
      final api = NeteaseApi(
        MockClient((request) async {
          if (request.url.path.endsWith('/history/recent')) {
            return _reply({
              'dates': [
                {'date': '2026-11-17', 'coverImgUrl': cover},
                '2026-11-16',
              ],
            });
          }
          expect(
            request.url.path,
            '/weapi/discovery/recommend/songs/history/detail',
          );
          return _reply({
            'songs': [
              {'id': 1, 'name': '无封面'},
              {
                'songInfo': {
                  'id': 2,
                  'name': '有封面',
                  'al': {'picUrl': songCover},
                },
              },
            ],
          });
        }),
      )..configure(session);
      final music = NeteaseMusicRepository(api);
      final dates = await NeteaseFeaturesRepository(
        music,
      ).load(NeteaseFeed.historyDates);
      expect(dates.items.map((item) => item.id), ['2026-11-17', '2026-11-16']);
      expect(dates.items.first.cover, cover);
      expect(
        await NeteaseArtworkRepository(music).history(dates.items.last.id),
        [songCover],
      );
    },
  );

  test(
    'NetEase matching submits a fingerprint and keeps NetEase song identity',
    () async {
      final api = NeteaseApi(
        MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.host, 'interface.music.163.com');
          expect(request.url.path, '/api/music/audio/match');
          expect(request.url.queryParameters['rawdata'], 'fixture-fingerprint');
          expect(request.url.queryParameters['duration'], '5');
          expect(request.bodyBytes, isEmpty);
          return _reply({
            'result': [
              {
                'song': {
                  'id': 17,
                  'name': '识别到的歌曲',
                  'ar': [
                    {'name': '歌手'},
                  ],
                  'al': {'name': '专辑'},
                },
              },
            ],
          });
        }),
      )..configure(session);
      final payload = await NeteaseFullRepository(
        NeteaseMusicRepository(api),
      ).matchFingerprint('fixture-fingerprint', 5);
      final track = NeteaseContent.parse(
        payload,
        '/audio/match',
      ).rows.map((row) => row.track).whereType<Track>().single;
      expect(track.id, 'netease_17');
      expect(track.source, TrackSource.netease);
    },
  );

  testWidgets(
    'functions removes only the two NetEase categories and shows shared recognition',
    (tester) async {
      final desktop = defaultTargetPlatform == TargetPlatform.windows;
      if (desktop) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1150, 780);
        addTearDown(tester.view.reset);
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            platformAccountProvider.overrideWith(_Account.new),
            usesNeteaseProvider.overrideWithValue(true),
            neteaseCatalogProvider.overrideWith(
              (_) async => [
                _endpoint('/topic/list', '云村与话题'),
                _endpoint('/comment/hotwall/list', '评论与云村'),
                _endpoint('/mv/detail', '视频与MV'),
                _endpoint('/lyric', '歌曲与歌词'),
                _endpoint('/dj/detail', '播客与声音'),
                _endpoint('/sheet/list', '乐谱'),
                _endpoint('/audio/match', '听歌工具'),
                _endpoint('/listentogether/status/get', '一起听'),
              ],
            ),
          ],
          child: MaterialApp(
            theme: theme133(true),
            home: const Scaffold(body: MusicFunctionsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('function-发现')), findsNothing);
      expect(find.byKey(const ValueKey('function-下载管理')), findsOneWidget);
      expect(find.byKey(const ValueKey('function-收藏')), findsOneWidget);
      expect(find.byKey(const ValueKey('function-本地音乐')), findsOneWidget);
      final recognition = find.byKey(const ValueKey('function-听歌识曲'));
      final tools = find.text('听歌工具');
      if (desktop) {
        final fm = find.byKey(const ValueKey('function-私人 FM'));
        final daily = find.byKey(const ValueKey('function-每日推荐'));
        expect(tester.getTopLeft(fm).dy, tester.getTopLeft(daily).dy);
        for (final card in [fm, daily]) {
          expect(tester.widget<InkWell>(card).onTap, isNotNull);
          expect(
            find.descendant(
              of: card,
              matching: find.byIcon(Icons.arrow_forward_rounded),
            ),
            findsNothing,
          );
        }
      }
      // The desktop design puts the NetEase section before the additional
      // discovery links. Both layouts must still expose both destinations.
      for (final target
          in desktop ? [tools, recognition] : [recognition, tools]) {
        await tester.scrollUntilVisible(
          target,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(target, findsOneWidget);
      }
      expect(find.text('云村与话题'), findsNothing);
      expect(find.text('评论与云村'), findsNothing);
      if (desktop) {
        final grid = find.byKey(
          const ValueKey('desktop-netease-category-grid'),
        );
        await tester.scrollUntilVisible(
          grid,
          -240,
          scrollable: find.byType(Scrollable).first,
        );
        Finder tile(String title) =>
            find.byKey(ValueKey(('desktop-netease-category', title)));
        final video = tile('视频与MV');
        final lyrics = tile('歌曲与歌词');
        final podcast = tile('播客与声音');
        final sheet = tile('乐谱');
        expect(tester.getTopLeft(video).dy, tester.getTopLeft(lyrics).dy);
        expect(tester.getTopLeft(video).dy, tester.getTopLeft(podcast).dy);
        expect(
          tester.getTopLeft(sheet).dy,
          greaterThan(tester.getTopLeft(video).dy),
        );
        tester.view.physicalSize = const Size(500, 680);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          grid,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          tester.getTopLeft(podcast).dy,
          greaterThan(tester.getTopLeft(video).dy),
        );
      }
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('the legacy NetEase entry uses the same recognition controls', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        platformAccountProvider.overrideWith(_Account.new),
        usesNeteaseProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);
    await container.read(platformAccountProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme133(true),
          home: NeteaseFullTaskPage(
            endpoint: _endpoint('/audio/match', '听歌工具'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SongRecognitionPage), findsOneWidget);
    expect(find.text('开始识别'), findsOneWidget);
    expect(find.text('浏览内容'), findsNothing);
    expect(
      supportsPlatformFeature(
        MusicPlatform.netease,
        PlatformFeature.recognition,
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
