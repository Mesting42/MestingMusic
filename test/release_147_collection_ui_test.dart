import 'dart:io';
import 'support/release_147_qa.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/features/library/data/favorite_track_window.dart';
import 'package:mesting_music/features/library/data/library_repository.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/features/experience/presentation/favorite_tracks_search.dart';
import 'package:mesting_music/features/experience/presentation/music_library_page.dart';
import 'package:mesting_music/features/experience/presentation/editorial_widgets.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/models/track_page.dart';
import 'package:mesting_music/shared/widgets/music_list_footer.dart';
import 'package:mesting_music/features/music_platform/platform_catalog_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_recommendations_page.dart';
import 'support/personal_profile_fixture.dart';
import 'release_146_ui_test.dart'
    show capture, capture146Builder, theme146, shot, ready146;

class _Library extends LibraryRepository {
  _Library(super.db) : super(ownerId: 'netease:7001');
  final requests = <(int, String)>[];
  final tracks = List.generate(
    3000,
    (i) => Track(
      id: 'netease_${8000 + i}',
      title: '测试歌曲 $i',
      artist: '收藏样本',
      album: '合成数据',
      duration: const Duration(minutes: 3),
      audioAsset: '',
      coverAsset: profileFixtureCover,
      lyricsAsset: '',
    ),
  );
  @override
  Stream<TrackPage> watchFavoritePreview() => Stream.fromFuture(favoritePage());
  @override
  Future<TrackPage> favoritePage({
    int offset = 0,
    int limit = 30,
    String query = '',
  }) async {
    requests.add((offset, query));
    final selected = query.isEmpty
        ? tracks
        : tracks.where((track) => track.title.contains(query)).toList();
    final end = (offset + limit).clamp(offset, selected.length);
    return TrackPage(
      selected.sublist(offset, end),
      offset: offset,
      nextOffset: end,
      total: selected.length,
      hasMore: end < selected.length,
    );
  }

  @override
  Future<Set<String>> favoriteIds() async =>
      tracks.map((track) => track.id).toSet();
}

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize();
    if (capture) {
      await load147IconFonts();
      for (final family in [
        'MestingQA146',
        'Roboto',
        'CupertinoSystemText',
        'CupertinoSystemDisplay',
        'sans-serif',
      ]) {
        await (FontLoader(family)..addFont(
              File(
                'C:/Windows/Fonts/msyh.ttc',
              ).readAsBytes().then(ByteData.sublistView),
            ))
            .load();
      }
    }
  });
  testWidgets('favorites keeps one top search editor when the keyboard opens', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repository = _Library(db);
    final fixture = await PersonalProfileFixture.create(
      browsingLibrary: repository,
    );
    addTearDown(() async {
      await fixture.dispose();
      await db.close();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fixture.container,
        child: MaterialApp(
          home: Scaffold(
            body: FavoriteTracksSearch(
              tracks: repository.tracks.take(2).toList(),
              header: const SizedBox.shrink(),
              onRefresh: () async {},
              onCreatePlaylist: () {},
              coverHeader: true,
            ),
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    final originalEditor = tester.element(field);
    final headerTop = tester.getTopLeft(field).dy;
    await tester.tap(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    expect(field, findsOneWidget);
    expect(tester.element(field), same(originalEditor));
    expect(tester.getTopLeft(field).dy, headerTop);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await tester.enterText(field, '测试歌曲 1');
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<TextField>(field).controller!.text, '测试歌曲 1');
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final dark in [false, true]) {
    testWidgets(
      '3000 favorites page and complete-owner APIs retain paging without removed search dark=$dark',
      (tester) async {
        final db = AppDatabase(NativeDatabase.memory());
        final repository = _Library(db);
        final window = FavoriteTrackWindow(repository);
        final fixture = await PersonalProfileFixture.create(
          browsingLibrary: repository,
          favoritesWindow: window,
        );
        addTearDown(() async {
          await fixture.dispose();
          window.dispose();
          await db.close();
        });
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: fixture.container,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme146(dark),
              builder: capture146Builder,
              home: const Scaffold(body: MusicLibraryPage(view: 'favorites')),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await ready146(tester);
        expect(window.items, hasLength(30));
        expect(repository.requests, [(0, '')]);
        expect(find.text('3000 首歌曲'), findsOneWidget);
        expect(find.byType(EditorialTrackRow).evaluate().length, lessThan(25));
        expect(find.byType(MusicListEnd), findsNothing);
        await tester.runAsync(
          () => fixture.container.read(completeFavoriteIdsProvider.future),
        );
        expect(
          fixture.container.read(favoriteTrackIdsProvider),
          contains('netease_10999'),
        );
        await shot(tester, 'paged-favorites-${dark ? 'dark' : 'light'}');
        expect(find.byTooltip('搜索我的喜欢'), findsNothing);
        expect(find.byType(TextField), findsNothing);
        // Complete-owner queries remain available to existing non-cover
        // consumers, independently of the removed Beta page search control.
        final query = await tester.runAsync(
          () => repository.favoritePage(query: '2999'),
        );
        expect(query!.items.single.title, '测试歌曲 2999');
        expect(repository.requests.last, (0, '2999'));
        expect(window.items, hasLength(30));
        await shot(tester, 'paged-favorites-owner-${dark ? 'dark' : 'light'}');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'fixed new-song response reveals thirty rows at a time dark=$dark',
      (tester) async {
        final db = AppDatabase(NativeDatabase.memory());
        final repository = _Library(db);
        final fixture = await PersonalProfileFixture.create(
          extraOverrides: [
            platformNewSongsProvider.overrideWith(
              (ref) async => repository.tracks,
            ),
          ],
        );
        addTearDown(() async {
          await fixture.dispose();
          await db.close();
        });
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: fixture.container,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme146(dark),
              builder: capture146Builder,
              home: const Scaffold(
                body: PlatformRecommendationDetail(
                  title: '新歌速递',
                  newSongs: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await ready146(tester);
        expect(
          tester
              .widget<ListView>(find.byType(ListView))
              .childrenDelegate
              .estimatedChildCount,
          33, // Thirty songs, cover masthead, play-all row and paging footer.
        );
        expect(find.byType(MusicListEnd), findsNothing);
        await shot(tester, 'new-songs-first-window-${dark ? 'dark' : 'light'}');
        final scroll = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        scroll.position.jumpTo(scroll.position.maxScrollExtent - 50);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await ready146(tester);
        await tester.pump();
        expect(
          tester
              .widget<ListView>(find.byType(ListView))
              .childrenDelegate
              .estimatedChildCount,
          greaterThan(33),
        );
        expect(repository.tracks, hasLength(3000));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
