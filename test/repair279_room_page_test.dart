import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_page.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_room_visuals.dart';
import 'package:mesting_music/features/kugou_together/together_controller.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';
import 'package:mesting_music/features/lyrics/lyric_timing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/data/song_menu_details.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_song_artist_follow.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/beta_bottom_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/release_152_qa.dart';
import 'support/ui_fix_capture.dart';

const _owner = PlatformSession(userId: '12345', token: 'synthetic-room-only');

class _Audio extends Fake implements MestingAudioHandler {
  @override
  bool get isSeeking => false;
  @override
  Stream<bool> get seekingStream => const Stream.empty();
}

class _Playback extends Fake implements TogetherPlayback {
  @override
  Track? get current => _track;

  @override
  Stream<String> get commands => const Stream.empty();
}

const _track = Track(
  id: 'kugou_0123456789abcdef0123456789abcdef',
  source: TrackSource.kugou,
  title: '一起听布局验证歌曲',
  artist: '本地合成夹具',
  album: '',
  duration: Duration(minutes: 4, seconds: 20),
  audioAsset: '',
  coverAsset: 'assets/images/playlists/explore-24.jpg',
  lyricsAsset: '',
);

void main() {
  setUpAll(initialize151QA);
  setUpAll(initializeUiFixCapture);
  for (final (dark, width, height) in [
    (true, 411.0, 914.0),
    (false, 411.0, 914.0),
    (true, 411.0, 700.0),
    (true, 375.0, 812.0),
  ]) {
    testWidgets(
      'real room keeps Mesting controls, cover background and compact chat dark=$dark height=$height',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, height);
        tester.view.padding = const FakeViewPadding(top: 32, bottom: 16);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final handler = _Audio();
        final repository = KugouFriendListenRepository(
          KugouSocialApi(
            KugouOfficialApi(
              client: MockClient(
                (_) async => http.Response('{"status":1,"data":{}}', 200),
              ),
              currentIdentity: () => _owner,
              device: () async => {
                'mid': 'fixture',
                'uuid': 'fixture',
                'dfid': 'fixture',
              },
            ),
          ),
          _owner,
        );
        final room =
            KugouFriendListenController(
                repository,
                _Playback(),
                hasPublicRoom: () => false,
              )
              ..room = const KugouFriendRoom(
                id: 42,
                eventId: 'layout-room',
                ownerId: '12345',
                listVersion: 'fixture',
              )
              ..peer = const KugouContact(id: '54321', name: '本地听友')
              ..togetherTime = const Duration(hours: 6, minutes: 25);
        final host = BetaBottomSearchHost(
          location: '/music',
          openMusicSearch: () {},
        );
        addTearDown(host.dispose);
        addTearDown(room.dispose);
        // Reproduce a cold-start /player with no route underneath, then a
        // capsule entry with a real underlay. Neither collapse may leave room.
        final router = GoRouter(
          initialLocation: '/player',
          routes: [
            GoRoute(
              path: '/player',
              builder: (_, _) => const KugouFriendListenPage(_owner),
            ),
            GoRoute(
              path: '/music/recommend',
              builder: (_, _) =>
                  const Scaffold(body: Text('original music page')),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              audioHandlerProvider.overrideWithValue(handler),
              sharedPreferencesProvider.overrideWithValue(preferences),
              platformAccountProvider.overrideWithBuild((_, _) => _owner),
              kugouFriendListenControllerProvider.overrideWithValue(room),
              currentTrackProvider.overrideWithValue(_track),
              kugouSongArtistsProvider.overrideWith(
                (_, _) async => const [SongMenuPerson('本地合成夹具', id: '3060')],
              ),
              kugouSingerFollowingProvider.overrideWith((_, _) async => false),
              currentTimedLyricsProvider.overrideWith(
                (_) async => const LyricsDocument(
                  isSynced: true,
                  lines: [
                    LyricsLine(time: Duration.zero, text: '这是一句较长的歌词，保持完整换行显示'),
                    LyricsLine(time: Duration(minutes: 1), text: '下一句歌词仍在这里'),
                  ],
                ),
              ),
              favoriteTrackIdsProvider.overrideWithValue(<String>{}),
              positionProvider.overrideWith(
                (_) => Stream.value(const Duration(seconds: 13)),
              ),
              playbackStateProvider.overrideWith(
                (_) => Stream.value(
                  PlaybackState(
                    playing: false,
                    processingState: AudioProcessingState.ready,
                  ),
                ),
              ),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              theme: theme152(dark).copyWith(
                textTheme: theme152(
                  dark,
                ).textTheme.apply(fontFamily: 'UiFixCJK'),
              ),
              builder: (context, child) => BetaBottomSearchScope(
                host: host,
                child: RepaintBoundary(key: uiFixCaptureKey, child: child!),
              ),
            ),
          ),
        );
        for (var attempt = 0; attempt < 50; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 16));
          final backdrop = tester.widget<KugouRoomBackground>(
            find.byType(KugouRoomBackground),
          );
          if (backdrop.artwork.background != null) break;
        }
        expect(
          tester
              .widget<KugouRoomBackground>(find.byType(KugouRoomBackground))
              .artwork
              .background,
          isNotNull,
        );
        await tester.pumpAndSettle();
        expect(find.text('你们一起听了6小时25分钟'), findsOneWidget);
        expect(find.text('关注'), findsOneWidget);
        for (final key in [
          'player-actual-quality-badge',
          if (height >= 730) 'system-media-volume',
        ]) {
          final button = find.byKey(ValueKey(key));
          expect(button, findsOneWidget);
          expect(tester.getRect(button).bottom, lessThanOrEqualTo(height - 16));
        }
        if (height < 730) {
          expect(
            find.byKey(const ValueKey('system-media-volume')),
            findsNothing,
          );
        }
        expect(
          find.byKey(const ValueKey('player-output-glyph')),
          findsOneWidget,
        );
        for (final tooltip in ['上一首', '下一首', '显示或隐藏歌词', '播放队列', '更多操作']) {
          final button = find.byTooltip(tooltip);
          expect(button, findsOneWidget);
          expect(tester.getRect(button).bottom, lessThanOrEqualTo(height - 16));
        }
        expect(find.byType(Scrollable), findsNothing);
        final menu = find.byKey(const ValueKey('kugou-room-menu'));
        expect(tester.getCenter(menu).dx, greaterThan(width * .7));
        expect(tester.getRect(menu).top, lessThan(100));
        expect(find.byTooltip('结束一起听'), findsNothing);
        for (final key in [
          'playback-seek-slider',
          if (height >= 730) 'system-media-volume',
        ]) {
          expect(
            tester.getSize(find.byKey(ValueKey(key))).height,
            greaterThanOrEqualTo(44),
          );
        }
        await captureUiFix(
          tester,
          '279-room-${dark ? 'dark' : 'light'}-$height',
        );
        await tester.tap(find.text('聊天'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await captureUiFix(
          tester,
          '279-chat-middle-${dark ? 'dark' : 'light'}-$height',
          settleAnimations: false,
        );
        await tester.pumpAndSettle();
        expect(find.text('我来说说'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('kugou-room-chat-members')),
          findsOneWidget,
        );
        await captureUiFix(
          tester,
          '279-chat-${dark ? 'dark' : 'light'}-$height',
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byTooltip('上一首'), findsOneWidget);
        if (width == 375) {
          await tester.tap(menu);
          await tester.pumpAndSettle();
          for (final label in [
            '全屏歌词',
            '歌词特效',
            '待播列表与播放模式',
            '音效',
            '歌词时间调整',
            '分享歌曲',
            '下载音乐',
            '添加到歌单',
            '退出一起听',
          ]) {
            expect(find.text(label), findsOneWidget);
          }
          await tester.tap(find.text('待播列表与播放模式'));
          await tester.pumpAndSettle();
          expect(find.byTooltip('收起播放列表'), findsOneWidget);
          expect(find.byTooltip('结束一起听'), findsNothing);
          await tester.tap(find.byTooltip('收起播放列表'));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('kugou-room-back')));
        await tester.pumpAndSettle();
        expect(find.text('original music page'), findsOneWidget);
        expect(room.room, isNotNull);
        router.push<void>('/player');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('kugou-room-back')));
        await tester.pumpAndSettle();
        expect(find.text('original music page'), findsOneWidget);
        expect(room.room, isNotNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
