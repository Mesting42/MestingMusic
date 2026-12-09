import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/cache/browse_response_cache.dart';
import 'package:mesting_music/features/experience/presentation/discovery_catalogue.dart';
import 'package:mesting_music/features/experience/presentation/discovery_playlist_showcase.dart';
import 'package:mesting_music/shared/widgets/music_skeleton.dart';
import 'package:mesting_music/features/experience/presentation/editorial_widgets.dart';
import 'package:mesting_music/features/experience/presentation/music_landing_page.dart';
import 'package:mesting_music/features/experience/presentation/music_discovery_sections.dart';
import 'package:mesting_music/features/history/listening_history_providers.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/retained_kugou_scope.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_page.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_repository.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/platform_catalog_providers.dart';
import 'package:mesting_music/features/music_platform/platform_explore_providers.dart';
import 'package:mesting_music/features/music_platform/platform_recommendation_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/retained_platform_snapshot.dart';
import 'package:mesting_music/features/search/data/hot_music_repository.dart';
import 'package:mesting_music/features/search/search_providers.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/music_refresh_indicator.dart';
import 'package:mesting_music/shared/widgets/music_skeleton_reveal.dart';

import 'support/personal_profile_fixture.dart';

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async =>
      const PlatformSession(userId: 'first', token: 'first-token');
  void change() => state = const AsyncData(
    PlatformSession(userId: 'second', token: 'second-token'),
  );
}

class _Hot extends HotMusicController {
  @override
  Future<HotMusicSnapshot> build() async => HotMusicSnapshot(
    tracks: const [],
    updatedAt: DateTime(2026),
    sourceLabel: 'synthetic',
  );
}

Track _track(String title) => Track(
  id: 'netease_17',
  title: title,
  artist: '合成歌手',
  album: '合成专辑',
  duration: const Duration(minutes: 4),
  audioAsset: '',
  coverAsset: profileFixtureCover,
  lyricsAsset: '',
  source: TrackSource.netease,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(LiquidGlassWidgets.initialize);

  testWidgets(
    'cold discovery data fades in place and retains the result subtree',
    (tester) async {
      const loadingKey = ValueKey('discovery-loading-placeholder');
      const resultKey = ValueKey('discovery-loading-result');
      Widget page({required bool ready, bool reduce = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduce),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                height: 80,
                child: MusicSkeletonReveal(
                  loading: !ready,
                  reveal: ready,
                  child: ColoredBox(
                    key: ready ? resultKey : loadingKey,
                    color: ready ? Colors.blue : Colors.grey,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      double resultOpacity() => tester
          .widget<FadeTransition>(
            find
                .ancestor(
                  of: find.byKey(resultKey),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;

      await tester.pumpWidget(page(ready: false));
      await tester.pumpWidget(page(ready: true));
      final result = tester.renderObject(find.byKey(resultKey));
      final position = tester.getRect(find.byKey(resultKey));
      expect(resultOpacity(), 0);
      expect(find.byKey(loadingKey), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      expect(resultOpacity(), inExclusiveRange(0, 1));
      expect(tester.getRect(find.byKey(resultKey)), position);
      await tester.pumpAndSettle();
      expect(find.byKey(loadingKey), findsNothing);
      expect(resultOpacity(), 1);
      expect(tester.renderObject(find.byKey(resultKey)), same(result));
      await tester.pumpWidget(page(ready: true));
      expect(resultOpacity(), 1);

      await tester.pumpWidget(page(ready: false, reduce: true));
      await tester.pumpWidget(page(ready: true, reduce: true));
      expect(resultOpacity(), 1);
      expect(find.byKey(loadingKey), findsNothing);
    },
  );

  for (final directory in [false, true]) {
    testWidgets(
      directory
          ? 'category directory uses row shimmer'
          : 'playlist grid uses grid shimmer',
      (tester) async {
        final batch = Completer<DiscoveryCatalogueBatch>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CustomScrollView(
                slivers: [
                  DiscoveryCatalogue(
                    textOnly: directory,
                    load: (_, _) => batch.future,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(MusicSkeletonBlock), findsWidgets);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('已到底'), findsNothing);
        expect(
          find.byType(SliverGrid),
          directory ? findsNothing : findsOneWidget,
        );
        batch.complete(
          DiscoveryCatalogueBatch([
            DiscoveryPlaylistCard(
              title: '目录数据',
              cover: '',
              id: 'fixture',
              open: () {},
            ),
          ]),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('目录数据'), findsOneWidget);
        expect(find.text('已到底'), findsOneWidget);
        expect(find.byType(MusicSkeletonBlock), findsNothing);
      },
    );
  }

  for (final netease in [true, false]) {
    testWidgets(
      'production ${netease ? 'NetEase' : 'Kugou'} discovery keeps old rows during a slow pull refresh',
      (tester) async {
        Completer<List<Track>>? pending;
        var discoveryCalls = 0;
        Future<List<Track>> songs() async {
          discoveryCalls++;
          return pending?.future ?? [_track('old-song')];
        }

        final fixture = (await tester.runAsync(
          () => PersonalProfileFixture.create(
            extraOverrides: [
              usesNeteaseProvider.overrideWithValue(netease),
              savedKugouSessionProvider.overrideWith((ref) async => null),
              platformDailyProvider.overrideWith((ref) async => []),
              platformNewSongsProvider.overrideWith((ref) async => []),
              kugouNicheDiscoveryProvider.overrideWith((ref) async => []),
              platformDiscoveryProvider.overrideWith(
                (ref) async => netease ? [] : songs(),
              ),
              platformFeaturedProvider.overrideWith((ref) async => []),
              platformFmProvider.overrideWith(
                (ref) async => netease ? songs() : [],
              ),
              platformExploreProvider.overrideWith((ref, kind) async => []),
              neteaseFeedPreviewProvider.overrideWith(
                (ref, feed) async => const NeteaseBatch([]),
              ),
              hotMusicControllerProvider.overrideWith(_Hot.new),
              recentPlaybackProvider.overrideWith((ref) => Stream.value([])),
            ],
          ),
        ))!;
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: MusicLandingPage()),
            ),
            GoRoute(
              path: '/music',
              builder: (_, state) => Scaffold(
                body: Text('view=${state.uri.queryParameters['view']}'),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: fixture.container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        final daily = find.byKey(
          const ValueKey('discovery-daily-recommendations'),
        );
        expect(daily, findsOneWidget);
        expect(find.text('今日推荐'), findsNothing);
        expect(
          find.byKey(const ValueKey('cover-play-mode-daily')),
          findsOneWidget,
        );
        final repository = fixture.container.read(
          neteaseMusicRepositoryProvider,
        );
        // Discovery uses the platform-specific song groups below the showcase.
        Finder song(String title) => find.byWidgetPredicate(
          (widget) =>
              widget is EditorialTrackRow && widget.track.title == title,
        );
        final discoveryScroll = find
            .descendant(
              of: find.byType(MusicRefreshIndicator).first,
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          song('old-song'),
          240,
          scrollable: discoveryScroll,
        );
        expect(song('old-song'), findsOneWidget);
        pending = Completer<List<Track>>();
        final refresh = tester
            .widget<MusicRefreshIndicator>(
              find.byType(MusicRefreshIndicator).first,
            )
            .onRefresh();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(discoveryCalls, 2);
        expect(song('old-song'), findsOneWidget);
        expect(song('fresh-song'), findsNothing);
        expect(
          fixture.container.read(neteaseMusicRepositoryProvider),
          same(repository),
        );
        pending.complete([_track('fresh-song')]);
        await tester.pump();
        await refresh;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(song('old-song'), findsNothing);
        expect(song('fresh-song'), findsOneWidget);
        tester.state<ScrollableState>(discoveryScroll).position.jumpTo(0);
        await tester.pumpAndSettle();
        final dailyTap = find
            .descendant(of: daily, matching: find.byType(InkWell))
            .first;
        final card = tester.getRect(dailyTap);
        await tester.tapAt(Offset(card.center.dx, card.top + 48));
        await tester.pumpAndSettle();
        expect(find.text('view=daily'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(fixture.dispose);
      },
    );
  }

  testWidgets(
    'a refresh failure retains data but an account switch strips previous values',
    (tester) async {
      final container = ProviderContainer(
        overrides: [platformAccountProvider.overrideWith(_Account.new)],
      );
      await container.read(platformAccountProvider.future);
      Completer<String>? pending;
      final content = FutureProvider<String>((ref) async {
        final owner = ref.watch(platformAccountProvider).value?.userId;
        return pending?.future ?? '$owner-owner-content';
      }, retry: (_, _) => null);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                return RetainedPlatformSnapshot(
                  value: ref.watch(content),
                  loading: () => const Text('loading-current-owner'),
                  error: (_, _) => const Text('current-owner-error'),
                  data: Text.new,
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('first-owner-content'), findsOneWidget);
      pending = Completer<String>();
      container.invalidate(content);
      await tester.pump();
      expect(find.text('first-owner-content'), findsOneWidget);
      final failed = expectLater(
        container.read(content.future),
        throwsStateError,
      );
      pending.completeError(StateError('offline'));
      await tester.pump();
      await failed;
      await tester.pump();
      expect(find.text('first-owner-content'), findsOneWidget);
      pending = Completer<String>();
      (container.read(platformAccountProvider.notifier) as _Account).change();
      await tester.pump();
      expect(find.text('first-owner-content'), findsNothing);
      expect(find.text('loading-current-owner'), findsOneWidget);
      final secondFailed = expectLater(
        container.read(content.future),
        throwsStateError,
      );
      pending.completeError(StateError('second account offline'));
      await tester.pump();
      await secondFailed;
      await tester.pump();
      expect(find.text('current-owner-error'), findsOneWidget);
      pending = null;
      container.invalidate(content);
      await tester.pump();
      await tester.pump();
      expect(find.text('second-owner-content'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    },
  );

  for (final outcome in ['ready', 'image failed', 'network failed']) {
    test(
      'refresh completion waits for the cached network/cover transaction: $outcome',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'mesting-144-refresh-',
        );
        final cache = BrowseResponseCache(
          waitForArtwork: true, // Explicit legacy atomic-preview contract.
          directory: () async => directory,
          initializeOnRead: true,
        );
        final watch = BrowseCacheWatch(() {});
        var fresh = false;
        final response = Completer<BrowseJson>();
        final prepare = Completer<bool>();
        final preparing = Completer<void>();
        cache.prepareRefresh = (_, _) {
          preparing.complete();
          return prepare.future;
        };
        Future<BrowseJson> read() => watch.run(
          () => cache.read(
            scope: 'netease:synthetic',
            route: '/recommend/songs',
            query: const {},
            checkCurrent: () {},
            load: () async => fresh ? response.future : {'title': 'old'},
          ),
        );
        expect((await read())['title'], 'old');
        fresh = true;
        cache.revalidateScope('netease:synthetic');
        expect((await read())['title'], 'old');
        var settled = false;
        final completion = cache
            .settleRefreshes('netease:synthetic')
            .then((_) => settled = true);
        await Future<void>.delayed(Duration.zero);
        expect(settled, false);
        if (outcome == 'network failed') {
          response.completeError(StateError('synthetic offline'));
        } else {
          response.complete({'title': 'fresh'});
          await preparing.future;
          expect(settled, false);
          expect((await BrowseResponseCache.restoreOnly(read))['title'], 'old');
          prepare.complete(outcome == 'ready');
        }
        await completion;
        expect(
          (await BrowseResponseCache.restoreOnly(read))['title'],
          outcome == 'ready' ? 'fresh' : 'old',
        );
        watch.dispose();
        await directory.delete(recursive: true);
      },
    );
  }
}
