import 'package:mesting_music/core/audio/playback_mode.dart';
// This historical fixture covers NetEase/Kugou; Soda is covered by qishui_* tests.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:audio_service/audio_service.dart';
import 'package:mesting_music/features/player/presentation/beta_playback_actions.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/source_media_scope.dart';
import 'package:mesting_music/features/music_platform/data/platform_explore.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_search_landing.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/models/track_page.dart';
import 'support/personal_profile_fixture.dart';
import 'support/release_152_qa.dart';
import 'release_148_data_test.dart' show Metadata148;
import 'release_146_ui_test.dart' show ready146;
import 'release_157_ranking_test.dart' show rank157, song157, api157, reply157;
import 'release_158_collections_test.dart' show playlist158;
import 'package:mesting_music/features/experience/presentation/music_landing_page.dart';
import 'package:mesting_music/features/experience/presentation/music_discovery_sections.dart';
import 'package:mesting_music/features/player/sharing/song_share_sheet.dart';
import 'package:mesting_music/features/experience/presentation/editorial_widgets.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_collection_play.dart';
import 'package:mesting_music/features/music_platform/platform_catalog_providers.dart';
import 'package:mesting_music/features/music_platform/platform_recommendation_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_page.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_repository.dart';

class _Account extends PlatformAccountController {
  _Account(this.platform);
  final MusicPlatform platform;
  @override
  Future<PlatformSession?> build() async => PlatformSession(
    userId: '7001',
    token: 'fixture-only',
    platform: platform,
  );
}

class _Queue extends Fake implements MestingAudioHandler {
  @override
  int get transportRevision => 0;
  List<Track> received = [];
  List<MediaItem> pending = [];
  @override
  get manuallyQueuedItems => pending;
  @override
  Future<void> replaceQueue(
    List<Track> tracks, {
    int initialIndex = 0,
    Duration initialPosition = Duration.zero,
    bool autoplay = true,
    bool recommendationContext = false,
    bool resetSingleRepeat = false,
    bool roomUpdate = false,
    PlaybackOrder? playbackOrder,
    bool Function()? togetherGuard,
  }) async => received = tracks;
}

class _Pages extends PlatformExploreRepository {
  _Pages() : super(api157((_) async => reply157({'status': 1, 'data': {}})));
  @override
  Future<TrackPage> tracksPage(
    PlatformExploreItem item, {
    int offset = 0,
    int limit = 30,
  }) async {
    final end = (offset + 30).clamp(0, 77);
    return TrackPage(
      [
        for (var n = offset; n < end; n++)
          song157(n).copyWith(coverAsset: profileFixtureCover),
      ],
      offset: offset,
      nextOffset: end,
      total: 77,
      hasMore: end < 77,
    );
  }
}

void main() {
  setUpAll(initialize151QA);
  for (final platform in [MusicPlatform.kugou, MusicPlatform.netease]) {
    for (final dark in [false, true]) {
      for (final large in [false, true]) {
        testWidgets(
          'public playlist controls render and play every page; ${platform.name} dark=$dark large=$large',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(large ? 320 : 390, 844);
            addTearDown(tester.view.reset);
            var subscribed = false;
            final queue = _Queue();
            final music = Metadata148((route, query) async {
              if (route == '/playlist/subscribe') {
                subscribed = query['subscribe'] == true;
                return {'code': 200};
              }
              return {
                'playlist': {
                  'trackCount': 77,
                  'subscribedCount': 13234000,
                  'commentCount': 319000,
                  'shareCount': 67679,
                  'subscribed': subscribed,
                  'updateTime': DateTime(2026, 11, 5).millisecondsSinceEpoch,
                  'description': '合成榜单 · 每日更新，保持完整歌曲顺序。',
                },
              };
            });
            final fixture = await PersonalProfileFixture.create(
              musicRepository: music,
              audioHandler: queue,
              accountFactory: () => _Account(platform),
              extraOverrides: [
                // This historical paging fixture uses Kugou song157 records
                // under both UIs. Provide its retained source login explicitly;
                // the test still verifies all 77 tracks and page ordering.
                sourceMediaScopeProvider(TrackSource.kugou).overrideWith(
                  (ref) async => SourceMediaScope(
                    source: TrackSource.kugou,
                    api: api157(
                      (_) async => throw StateError(
                        'No source network in paging fixture',
                      ),
                    ),
                    isCurrent: () => true,
                  ),
                ),
                platformExploreRepositoryProvider.overrideWithValue(_Pages()),
                musicPlatformApiProvider.overrideWithValue(
                  api157(
                      (_) async => reply157({
                        'status': 1,
                        'data': {
                          'info': [
                            {
                              'global_collection_id': playlist158.id,
                              'count': 77,
                              'intro': '合成公开歌单',
                              'list_create_username': '合成创建者',
                              'list_create_userid': 9,
                              'list_create_listid': 12,
                            },
                          ],
                        },
                      }),
                    )
                    ..session = PlatformSession(
                      userId: '7001',
                      token: 'fixture-only',
                      platform: platform,
                    ),
                ),
              ],
            );
            addTearDown(fixture.dispose);
            // A synthetic loopback reply supplies only rank metadata. No platform
            // host, real account, native player or phone is involved in this test.
            await tester.pumpWidget(
              UncontrolledProviderScope(
                container: fixture.container,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: theme152(dark),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
                    child: capture151Builder(child!),
                  ),
                  home: PlatformExploreSongsPage(
                    item: platform == MusicPlatform.netease
                        ? const PlatformExploreItem(
                            id: '3812895',
                            title: '真实格式的网易云歌单编号',
                            cover: profileFixtureCover,
                            kind: PlatformExploreKind.playlist,
                          )
                        : playlist158,
                  ),
                ),
              ),
            );
            for (var i = 0; i < 12; i++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
            await ready146(tester);
            expect(
              find.byKey(const ValueKey('playlist-play-all')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('collection-save-playlist')),
              findsOneWidget,
            );
            expect(find.text('网易云音乐'), findsNothing);
            expect(find.text('酷狗音乐'), findsNothing);
            expect(find.byTooltip('更多曲目操作'), findsOneWidget);
            expect(
              find.byKey(const ValueKey('ranking-action-share')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
            expect(find.text('11月5日更新'), findsNothing);
            await shot151(
              tester,
              '158-playlist-${platform.name}-${dark ? 'dark' : 'light'}-${large ? 'large' : 'normal'}',
            );
            if (platform == MusicPlatform.netease) {
              await Scrollable.ensureVisible(
                tester.element(
                  find.byKey(const ValueKey('collection-save-playlist')),
                ),
                alignment: .42,
              );
              await tester.pump();
              await tester.tap(
                find.byKey(const ValueKey('collection-save-playlist')),
              );
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 100));
              expect(subscribed, isTrue);
              expect(find.byTooltip('取消收藏歌单'), findsOneWidget);
              await tester.tap(
                find.byKey(const ValueKey('collection-save-playlist')),
              );
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 100));
              expect(subscribed, isFalse);
            }
            await Scrollable.ensureVisible(
              tester.element(find.byKey(const ValueKey('playlist-play-all'))),
              alignment: .4,
            );
            await tester.pump(const Duration(milliseconds: 400));
            await tester.tap(find.byKey(const ValueKey('playlist-play-all')));
            for (var i = 0; i < 8; i++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
            expect(queue.received.length, 77);
            expect(queue.received.last.id, song157(76).id);
            final shares = <String>[];
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(
                  const MethodChannel('com.mesting.music/share'),
                  (call) async {
                    shares.add('${(call.arguments as Map)['text']}');
                    return null;
                  },
                );
            addTearDown(
              () => TestDefaultBinaryMessengerBinding
                  .instance
                  .defaultBinaryMessenger
                  .setMockMethodCallHandler(
                    const MethodChannel('com.mesting.music/share'),
                    null,
                  ),
            );
            await Scrollable.ensureVisible(
              tester.element(
                find.byKey(const ValueKey('ranking-action-share')),
              ),
              alignment: .3,
            );
            await tester.pump(const Duration(milliseconds: 300));
            await tester.tap(
              find.byKey(const ValueKey('ranking-action-share')),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 450));
            expect(find.byType(SongShareSheet), findsOneWidget);
            expect(
              find.text(platform == MusicPlatform.netease ? '网易云私信' : '酷狗私信'),
              findsOneWidget,
            );
            expect(shares, isEmpty);
            await tester.tap(find.byTooltip('其他分享'));
            await tester.pumpAndSettle();
            await tester.ensureVisible(find.text('通过其他应用分享链接'));
            await tester.tap(find.text('通过其他应用分享链接'));
            await tester.pumpAndSettle();
            expect(
              shares.single,
              contains(
                platform == MusicPlatform.netease
                    ? 'music.163.com'
                    : 'kugou.com',
              ),
            );
            expect(shares.single, isNot(contains('fixture-only')));
            await tester.ensureVisible(find.text('返回'));
            await tester.tap(find.text('返回'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('取消'));
            await tester.pumpAndSettle();
            // Starting a list drag on an action must cancel its tap while
            // leaving a usable back control after the masthead scrolls away.
            final gesture = await tester.startGesture(
              tester.getCenter(
                find.byKey(const ValueKey('ranking-action-share')),
              ),
            );
            await gesture.moveBy(const Offset(0, -40));
            await gesture.moveBy(const Offset(0, -220));
            await tester.pump(const Duration(milliseconds: 100));
            expect(
              find.byKey(const ValueKey('ranking-collapsed-back')),
              findsOneWidget,
            );
            expect(shares, hasLength(1));
            expect(find.byType(SongShareSheet), findsNothing);
            await gesture.up();
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
            await tester.pump();
          },
        );
        testWidgets(
          'discovery has platform modes and independent collection play; ${platform.name} dark=$dark large=$large',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(large ? 320 : 390, 844);
            addTearDown(tester.view.reset);
            final songs = [
              for (var n = 0; n < 12; n++)
                song157(n).copyWith(coverAsset: profileFixtureCover),
            ];
            final fixture = await PersonalProfileFixture.create(
              accountFactory: () => _Account(platform),
              extraOverrides: [
                // This historical paging fixture uses Kugou song157 records
                // under both UIs. Provide its retained source login explicitly;
                // the test still verifies all 77 tracks and page ordering.
                sourceMediaScopeProvider(TrackSource.kugou).overrideWith(
                  (ref) async => SourceMediaScope(
                    source: TrackSource.kugou,
                    api: api157(
                      (_) async => throw StateError(
                        'No source network in paging fixture',
                      ),
                    ),
                    isCurrent: () => true,
                  ),
                ),
                kugouNicheDiscoveryProvider.overrideWith(
                  (ref) async => [song157(101)],
                ),
                platformDailyProvider.overrideWith((ref) async => songs),
                platformFmProvider.overrideWith((ref) async => songs),
                platformDiscoveryProvider.overrideWith((ref) async => songs),
                platformNewSongsProvider.overrideWith((ref) async => songs),
                platformExploreProvider.overrideWith(
                  (ref, kind) async => [
                    PlatformExploreItem(
                      id: '8888',
                      title: '合成热歌榜',
                      cover: profileFixtureCover,
                      kind: kind,
                    ),
                  ],
                ),
                platformFeaturedProvider.overrideWith(
                  (ref) async => [
                    {
                      'global_collection_id': playlist158.id,
                      'name': playlist158.title,
                      'pic': profileFixtureCover,
                    },
                  ],
                ),
                neteaseFeedPreviewProvider.overrideWith(
                  (ref, feed) async => NeteaseBatch([
                    NeteaseItem(
                      id: feed == NeteaseFeed.recommended
                          ? '42'
                          : '${100 + feed.index}',
                      name: feed == NeteaseFeed.podcastTop ? '测试播客' : '合成推荐',
                      cover: profileFixtureCover,
                      kind: switch (feed) {
                        NeteaseFeed.intelligence => NeteaseEntity.song,
                        NeteaseFeed.podcastTop => NeteaseEntity.podcast,
                        NeteaseFeed.albums => NeteaseEntity.album,
                        NeteaseFeed.artists => NeteaseEntity.artist,
                        NeteaseFeed.mvs => NeteaseEntity.mv,
                        _ => NeteaseEntity.playlist,
                      },
                      track: songs.first,
                    ),
                  ]),
                ),
              ],
            );
            addTearDown(fixture.dispose);
            await tester.pumpWidget(
              UncontrolledProviderScope(
                container: fixture.container,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: theme152(dark),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
                    child: capture151Builder(child!),
                  ),
                  home: const Scaffold(body: MusicLandingPage()),
                ),
              ),
            );
            await ready146(tester);
            for (var n = 0; n < 10; n++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
            // The real home preserves a readiness fence until visible artwork
            // is decoded. Precache exact resized providers even while fenced;
            // this is host fixture preparation, not a product timing bypass.
            for (var pass = 0; pass < 4; pass++) {
              final images = tester
                  .widgetList<Image>(find.byType(Image, skipOffstage: false))
                  .toList();
              await tester.runAsync(() async {
                await Future.wait([
                  for (final image in images)
                    precacheImage(
                      image.image,
                      tester.element(find.byType(MaterialApp)),
                    ),
                ]);
              });
              await tester.pump(const Duration(milliseconds: 350));
            }
            expect(find.text('今日推荐'), findsOneWidget);
            final featuredId = platform == MusicPlatform.netease
                ? '42'
                : playlist158.id;
            expect(
              find.byKey(ValueKey('cover-play-playlist-$featuredId')),
              findsOneWidget,
            );
            expect(find.text('我的喜欢'), findsNothing);
            if (!large) {
              await tester.tap(find.text('排行榜'));
              await tester.pumpAndSettle();
              expect(find.text('合成热歌榜'), findsOneWidget);
              expect(find.text('今日推荐'), findsNothing);
              expect(
                Navigator.of(tester.element(find.text('发现'))).canPop(),
                isFalse,
              );
              await tester.tap(find.text('推荐'));
              await tester.pumpAndSettle();
              expect(find.text('今日推荐'), findsOneWidget);
            }
            await shot151(
              tester,
              '158-home-${platform.name}-${dark ? 'dark' : 'light'}-${large ? 'large' : 'normal'}',
            );
            final heading = platform == MusicPlatform.netease
                ? '为你精选 · 播客热榜'
                : '为你精选 · 小众探索';
            await tester.scrollUntilVisible(
              find.text(heading),
              260,
              scrollable: find.byType(Scrollable).first,
            );
            expect(find.text(heading), findsOneWidget);
            await shot151(
              tester,
              '158-modes-${platform.name}-${dark ? 'dark' : 'light'}-${large ? 'large' : 'normal'}',
            );
            for (var step = 0; step < 2; step++) {
              await tester.drag(
                find.byType(CustomScrollView).first,
                const Offset(0, -360),
              );
              await ready146(tester);
              await tester.pump(const Duration(milliseconds: 400));
            }
            await shot151(
              tester,
              '158-feed-${platform.name}-${dark ? 'dark' : 'light'}-${large ? 'large' : 'normal'}',
            );
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
            await tester.pump();
          },
        );
      }
    }
    testWidgets(
      'cover play is independent from navigation and reads all 77 songs ${platform.name}',
      (tester) async {
        final queue = _Queue();
        var opened = 0;
        final fixture = await PersonalProfileFixture.create(
          accountFactory: () => _Account(platform),
          audioHandler: queue,
          extraOverrides: [
            // This historical paging fixture uses Kugou song157 records
            // under both UIs. Provide its retained source login explicitly;
            // the test still verifies all 77 tracks and page ordering.
            sourceMediaScopeProvider(TrackSource.kugou).overrideWith(
              (ref) async => SourceMediaScope(
                source: TrackSource.kugou,
                api: api157(
                  (_) async =>
                      throw StateError('No source network in paging fixture'),
                ),
                isCurrent: () => true,
              ),
            ),
            platformExploreRepositoryProvider.overrideWithValue(_Pages()),
          ],
        );
        addTearDown(fixture.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: fixture.container,
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: EditorialCover(
                    cover: profileFixtureCover,
                    title: playlist158.title,
                    onTap: () => opened++,
                    coverAction: const PlatformCollectionPlayButton(
                      item: playlist158,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await ready146(tester);
        final held = await tester.startGesture(
          tester.getCenter(
            find.byKey(ValueKey('cover-play-playlist-${playlist158.id}')),
          ),
        );
        await held.moveBy(const Offset(0, -40));
        await held.moveBy(const Offset(0, -40));
        await tester.pump(const Duration(milliseconds: 350));
        expect(queue.received, isEmpty);
        expect(opened, 0);
        await held.up();
        await tester.tap(
          find.byKey(ValueKey('cover-play-playlist-${playlist158.id}')),
        );
        for (var n = 0; n < 8; n++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(opened, 0);
        expect(queue.received, hasLength(77));
        await tester.tap(find.text(playlist158.title));
        await tester.pump();
        expect(opened, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      },
    );
  }
  for (final platform in [MusicPlatform.kugou, MusicPlatform.netease]) {
    testWidgets(
      'rank cover plays every page without opening details ${platform.name}',
      (tester) async {
        final queue = _Queue();
        var opened = 0;
        final music = Metadata148(
          (_, _) async => {
            'playlist': {'trackCount': 77},
          },
        );
        final api =
            api157(
                (_) async => reply157({
                  'status': 1,
                  'data': {'rank_cid': 42},
                }),
              )
              ..session = PlatformSession(
                userId: '7001',
                token: 'fixture-only',
                platform: platform,
              );
        final fixture = await PersonalProfileFixture.create(
          musicRepository: music,
          accountFactory: () => _Account(platform),
          audioHandler: queue,
          extraOverrides: [
            // This historical paging fixture uses Kugou song157 records
            // under both UIs. Provide its retained source login explicitly;
            // the test still verifies all 77 tracks and page ordering.
            sourceMediaScopeProvider(TrackSource.kugou).overrideWith(
              (ref) async => SourceMediaScope(
                source: TrackSource.kugou,
                api: api157(
                  (_) async =>
                      throw StateError('No source network in paging fixture'),
                ),
                isCurrent: () => true,
              ),
            ),
            platformExploreRepositoryProvider.overrideWithValue(_Pages()),
            musicPlatformApiProvider.overrideWithValue(api),
          ],
        );
        addTearDown(fixture.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: fixture.container,
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: EditorialCover(
                    cover: profileFixtureCover,
                    title: rank157.title,
                    onTap: () => opened++,
                    coverAction: const PlatformCollectionPlayButton(
                      item: rank157,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await ready146(tester);
        await tester.tap(find.byKey(const ValueKey('cover-play-rank-8888')));
        for (var n = 0; n < 8; n++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(queue.received, hasLength(77));
        expect(opened, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      },
    );
  }
  testWidgets(
    'a stale selection is rejected before playback with a pending queue',
    (tester) async {
      final queue = _Queue()
        ..pending = [const MediaItem(id: 'previous-pending', title: '待播样本')];
      final fixture = await PersonalProfileFixture.create(audioHandler: queue);
      addTearDown(fixture.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fixture.container,
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () => playBetaSelection(
                    context,
                    ref,
                    song157(1),
                    playAll: [song157(1)],
                    stillCurrent: () => false,
                  ),
                  child: const Text('播放样本'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('播放样本'));
      await tester.pumpAndSettle();
      expect(queue.received, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
