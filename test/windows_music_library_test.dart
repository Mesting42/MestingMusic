import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/features/experience/presentation/desktop_music_library.dart';
import 'package:mesting_music/features/experience/presentation/music_library_page.dart';
import 'package:mesting_music/features/history/listening_history_providers.dart';
import 'package:mesting_music/features/library/favorite_pins_provider.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/features/music_platform/data/cloud_library_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_browse_providers.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_models.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:mesting_music/shared/models/track.dart';

const _windows = TargetPlatformVariant({TargetPlatform.windows});

void main() {
  testWidgets(
    'Windows opens Songs first, then reflows playlists and keeps details reachable',
    (tester) async {
      _setWindow(tester, const Size(880, 760));
      const account = PlatformSession(
        userId: 'fixture',
        token: '',
        platform: MusicPlatform.netease,
      );
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final initial = [
        _playlist('owned-weekend', '松弛周末'),
        _playlist('saved-french', '浪漫法语'),
        _playlist('owned-bass', '未来贝斯'),
        _playlist('saved-piano', '钢琴独奏'),
        _playlist('owned-radio', '深夜电台'),
      ];
      final repository = _CloudLibrary(database, [
        ...initial,
        _playlist('owned-late', '暗夜'),
      ], ownerId: account.ownerId);
      addTearDown(repository.dispose);
      final router = GoRouter(
        initialLocation: '/music/library',
        routes: [
          GoRoute(
            path: '/music/library',
            builder: (_, _) => const Scaffold(body: MusicLibraryPage()),
          ),
          GoRoute(
            path: '/music/playlists/:id',
            builder: (_, state) =>
                Scaffold(body: Text('打开 ${state.pathParameters['id']}')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAccountProvider.overrideWith(() => _Account(account)),
            libraryRepositoryProvider.overrideWithValue(repository),
            playlistsProvider.overrideWith((_) => Stream.value(initial)),
            favoriteDisplayTracksProvider.overrideWithValue(
              const AsyncData([]),
            ),
            favoriteCollectionCountProvider.overrideWithValue(0),
            recentPlaybackProvider.overrideWith((_) => Stream.value(const [])),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('还没有收藏，点亮爱心留住喜欢的歌。'), findsOneWidget);
      expect(_card('owned-weekend'), findsNothing);
      expect(find.text('新建歌单'), findsNothing);
      final more = find.byTooltip('音乐库更多操作');
      expect(more, findsOneWidget);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('新建歌单').hitTestable(), findsOneWidget);
      await tester.tap(find.text('新建歌单'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('playlist-editor-name-field')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('playlist-editor-close')));
      await tester.pumpAndSettle();
      expect(find.text('新建歌单'), findsNothing);
      await tester.tap(find.text('歌单'));
      await tester.pumpAndSettle();
      expect(find.text('默认顺序'), findsOneWidget);
      expect(repository.completeReads, 0);

      final weekend = _card('owned-weekend');
      final piano = _card('saved-piano');
      expect(tester.getTopLeft(piano).dy, tester.getTopLeft(weekend).dy);
      expect(
        tester.getTopLeft(piano).dx,
        greaterThan(tester.getTopLeft(weekend).dx),
      );

      tester.view.physicalSize = const Size(580, 690);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(piano).dy,
        greaterThan(tester.getTopLeft(weekend).dy),
      );
      expect(tester.getTopLeft(piano).dx, tester.getTopLeft(weekend).dx);

      await tester.tap(_filter('我收藏的'));
      await tester.pumpAndSettle();
      expect(weekend, findsNothing);
      expect(piano, findsOneWidget);
      await tester.tap(find.text('歌曲'));
      await tester.pumpAndSettle();
      expect(find.text('还没有收藏，点亮爱心留住喜欢的歌。'), findsOneWidget);
      await tester.tap(find.text('最近播放'));
      await tester.pumpAndSettle();
      expect(find.text('播放一首歌后，在这里继续聆听。'), findsOneWidget);
      await tester.tap(find.text('歌单'));
      await tester.pumpAndSettle();
      expect(weekend, findsNothing);
      expect(piano, findsOneWidget);
      await tester.tap(_filter('全部'));
      await tester.pumpAndSettle();
      final sort = find.text('默认顺序');
      final sortPosition = tester.getCenter(sort);
      await tester.tap(sort);
      await tester.pumpAndSettle();
      expect(find.byType(BetaLiquidMenu), findsOneWidget);
      await tester.tapAt(sortPosition);
      await tester.pumpAndSettle();
      expect(find.byType(BetaLiquidMenu), findsNothing);
      await tester.tap(sort);
      await tester.pumpAndSettle();
      await tester.tap(find.text('按名称').last);
      await tester.pumpAndSettle();

      // Sorting must include entries past the original page and use Chinese
      // pronunciation for name order.
      expect(repository.completeReads, 1);
      final late = _card('owned-late');
      expect(late, findsOneWidget);
      expect(tester.getTopLeft(late).dx, lessThan(tester.getTopLeft(piano).dx));
      await tester.tap(late);
      await tester.pumpAndSettle();
      expect(find.text('打开 owned-late'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _windows,
  );

  testWidgets(
    'Windows keeps the Qishui favorites entry and routes saved and owned lists correctly',
    (tester) async {
      _setWindow(tester, const Size(620, 620));
      const account = PlatformSession(
        userId: 'fixture',
        token: '',
        platform: MusicPlatform.qishui,
      );
      final opened = <(String, bool)>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAccountProvider.overrideWith(() => _Account(account)),
            qishuiBrowseProvider('playlists').overrideWith(
              (_) async => const [
                QishuiPlaylist('liked', '我喜欢', '', count: 20, kind: 1),
                QishuiPlaylist(
                  'mine',
                  '汽水我的歌单',
                  '',
                  count: 6,
                  ownerId: 'fixture',
                ),
                QishuiPlaylist(
                  'saved',
                  '汽水收藏歌单',
                  '',
                  count: 7,
                  collected: true,
                ),
              ],
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: DesktopLibraryPlaylists(
                onOpenQishui: (playlist, owned) =>
                    opened.add((playlist.id, owned)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(_card('liked'));
      await tester.tap(_filter('我创建的'));
      await tester.pumpAndSettle();
      expect(_card('liked'), findsNothing);
      expect(_card('saved'), findsNothing);
      await tester.tap(_card('mine'));
      await tester.tap(_filter('我收藏的'));
      await tester.pumpAndSettle();
      expect(_card('mine'), findsNothing);
      await tester.tap(_card('saved'));
      expect(opened, [('liked', true), ('mine', true), ('saved', false)]);
      expect(tester.takeException(), isNull);
    },
    variant: _windows,
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'Windows Soda has a distinct library in ${brightness.name} mode',
      (tester) async {
        _setWindow(tester, const Size(1040, 860));
        const account = PlatformSession(
          userId: 'fixture',
          token: '',
          platform: MusicPlatform.qishui,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              platformAccountProvider.overrideWith(() => _Account(account)),
              qishuiBrowseProvider(
                'history',
              ).overrideWith((_) async => const <Track>[]),
              qishuiBrowseProvider('playlists').overrideWith(
                (_) async => const [
                  QishuiPlaylist(
                    'created',
                    '桌面自建歌单',
                    '',
                    ownerId: 'fixture',
                    count: 3,
                  ),
                  QishuiPlaylist(
                    'saved',
                    '桌面收藏歌单',
                    '',
                    collected: true,
                    count: 2,
                  ),
                ],
              ),
            ],
            child: MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: const Scaffold(body: MusicLibraryPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('音乐库'), findsOneWidget);
        expect(find.text('我喜欢的音乐'), findsOneWidget);
        expect(find.text('账号与服务'), findsNothing);
        expect(find.text('桌面自建歌单'), findsOneWidget);
        expect(find.text('桌面收藏歌单'), findsNothing);
        await tester.tap(find.widgetWithText(ChoiceChip, '我收藏的'));
        await tester.pumpAndSettle();
        expect(find.text('桌面自建歌单'), findsNothing);
        expect(find.text('桌面收藏歌单'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: _windows,
    );
  }
}

void _setWindow(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

Finder _card(String id) => find.byKey(ValueKey('desktop-library-playlist:$id'));

Finder _filter(String label) =>
    find.byKey(ValueKey('desktop-playlist-filter-$label'));

UserPlaylist _playlist(String id, String title) => UserPlaylist(
  ownerId: 'netease:fixture',
  id: id,
  name: title,
  description: '',
  coverAsset: 'assets/images/playlists/explore-11.jpg',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

class _Account extends PlatformAccountController {
  _Account(this.session);

  final PlatformSession session;

  @override
  Future<PlatformSession?> build() async => session;
}

class _CloudLibrary extends CloudLibraryRepository {
  _CloudLibrary(super.database, this.rows, {required super.ownerId});

  final List<UserPlaylist> rows;
  int completeReads = 0;

  @override
  bool canManage(String id) => id.startsWith('owned-');

  @override
  Stream<List<UserPlaylist>> watchPlaylists() {
    completeReads++;
    return Stream.value(rows);
  }

  @override
  Future<String> commentId(String id) async => id;
}
