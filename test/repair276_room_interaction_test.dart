import 'dart:async';
import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/app/router/app_router.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/auth/beta_entry_flow.dart';
import 'package:mesting_music/features/legal/presentation/disclaimer_dialog.dart';
import 'package:mesting_music/features/music_platform/data/kugou_message_center_store.dart';
import 'package:mesting_music/features/notifications/kugou_conversation_history.dart';
import 'package:mesting_music/features/notifications/notification_coordinator.dart';
import 'package:mesting_music/features/notifications/kugou_foreground_push.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_page.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/together_controller.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';
import 'package:mesting_music/features/lyrics/lyric_timing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/notifications/kugou_notice_history.dart';
import 'package:mesting_music/features/notifications/notification_models.dart';
import 'package:mesting_music/features/notifications/notification_sources.dart';
import 'package:mesting_music/features/player/presentation/now_playing_page.dart';
import 'package:mesting_music/features/player/presentation/now_playing_route.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/features/library/data/song_favorite_count.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';

import 'support/release_152_qa.dart';
import 'support/ui_fix_capture.dart';

const _owner = PlatformSession(userId: '12345', token: 'test-only');
const _peer = KugouContact(id: '54321', name: '测试听友');
const _song = Track(
  id: 'kugou_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  title: '固定测试歌曲',
  artist: '合成歌手',
  album: '',
  source: TrackSource.kugou,
  platformSongId: '73',
  duration: Duration(minutes: 4),
  audioAsset: '',
  lyricsAsset: '',
  coverAsset: 'assets/images/theme_playlists/shinchan/cover-01.jpg',
);

// Room layout needs only the seek signal. Keep native/audio lifecycle out of
// a presentation fixture instead of opening a real audio service.
class _NoSeekHandler implements MestingAudioHandler {
  @override
  double get desktopPlaybackVolume => .5;

  @override
  bool get isSeeking => false;
  @override
  Stream<bool> get seekingStream => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Playback implements TogetherPlayback {
  final updates = StreamController<String>.broadcast(sync: true);
  @override
  Track? current = _song;
  @override
  List<Track> get queue => [current!];
  @override
  Duration position = const Duration(seconds: 15);
  @override
  bool playing = true;
  @override
  Stream<String> get commands => updates.stream;
  @override
  Future<void> load(
    TogetherSong song, {
    required bool autoplay,
    required Duration position,
    List<TogetherSong> queue = const [],
  }) async {}
  @override
  Future<void> seek(Duration value) async => position = value;
  @override
  Future<void> setPlaying(bool value) async => playing = value;
}

class _Repository extends KugouFriendListenRepository {
  _Repository(this.read)
    : super(
        KugouSocialApi(
          KugouOfficialApi(
            currentIdentity: () => _owner,
            device: () async => const {
              'mid': 'mid',
              'uuid': 'uuid',
              'dfid': 'dfid',
            },
            client: MockClient(
              (request) async => http.Response(
                jsonEncode(await read(request)),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              ),
            ),
          ),
        ),
        _owner,
      );
  final FutureOr<Map<String, Object?>> Function(http.Request) read;
  @override
  Future<List<KugouNoticeChatMessage>> chat(KugouFriendRoom room) async => [];
}

class _Room extends KugouFriendListenController {
  _Room(super.repository, super.playback) : super(hasPublicRoom: () => false);

  void busyForTest(bool value) {
    busy = value;
    notifyListeners();
  }

  void waitingForTest() {
    peer = null;
    pendingInvite = _peer;
    notifyListeners();
  }
}

class _PushSpy extends KugouForegroundPush {
  _PushSpy({
    required super.owner,
    required super.device,
    required super.isCurrent,
    required super.deliver,
    required this.onStart,
  });
  final VoidCallback onStart;
  @override
  Future<void> start() async => onStart();
  @override
  void close() {}
}

class _EntryStage extends BetaEntryFlow {
  _EntryStage(this.stage);
  final BetaEntryStage stage;
  @override
  BetaEntryStage build() => stage;
}

class _EmptyContacts extends KugouSocialRepository {
  const _EmptyContacts(super.api);
  @override
  Future<KugouContactsPage> contacts(
    PlatformSession owner,
    KugouContacts group, {
    int page = 1,
  }) async => const KugouContactsPage([], 0, false);
}

Map<String, Object?> _ok(Object? data) => {'status': 1, 'data': data};

void main() {
  testWidgets(
    'one-screen room keeps long lyrics and controls without page scrolling',
    (tester) async {
      tester.view.physicalSize = const Size(411, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final playback = _Playback();
      final room = _Room(_Repository((_) => _ok({})), playback)
        ..room = const KugouFriendRoom(
          id: 42,
          eventId: 'event',
          ownerId: '12345',
          listVersion: '',
        )
        ..peer = _peer;
      final handler = _NoSeekHandler();
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              platformAccountProvider.overrideWithBuild((_, _) => _owner),
              audioHandlerProvider.overrideWithValue(handler),
              kugouFriendListenControllerProvider.overrideWithValue(room),
              currentTrackProvider.overrideWithValue(_song),
              favoriteTrackIdsProvider.overrideWithValue(const {}),
              songFavoriteCountProvider.overrideWith((_, _) async => null),
              positionProvider.overrideWith(
                (_) => Stream.value(const Duration(seconds: 15)),
              ),
              playbackStateProvider.overrideWith(
                (_) => Stream.value(PlaybackState(playing: true)),
              ),
              currentTimedLyricsProvider.overrideWith(
                (_) async => const LyricsDocument(
                  isSynced: true,
                  lines: [
                    LyricsLine(
                      time: Duration.zero,
                      text: '这是一句比较长的歌词需要完整换行显示仍然保留固定字号和整个播放页面的完整内容',
                    ),
                    LyricsLine(
                      time: Duration(seconds: 20),
                      text: '下一句歌词也保持完整显示而且不将播放控件挤出当前屏幕',
                    ),
                  ],
                ),
              ),
            ],
            child: MaterialApp(
              theme: theme152(false),
              home: const KugouFriendListenPage(_owner),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(ListView), findsNothing);
        expect(find.byType(SingleChildScrollView), findsNothing);
        expect(find.byTooltip('上一首'), findsOneWidget);
        expect(find.byTooltip('下一首'), findsOneWidget);
        expect(
          tester.getRect(find.byTooltip('上一首')).bottom,
          lessThanOrEqualTo(840),
        );
        expect(find.textContaining('这是一句比较长的歌词'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        room.dispose();
        await playback.updates.close();
      }
    },
  );
  setUpAll(initialize151QA);
  setUpAll(initializeUiFixCapture);

  testWidgets(
    'wide Windows room puts lyrics beside playback and adapts on resize',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final playback = _Playback();
      final room = _Room(_Repository((_) => _ok({})), playback)
        ..room = const KugouFriendRoom(
          id: 42,
          eventId: 'event',
          ownerId: '12345',
          listVersion: '',
        )
        ..peer = _peer;
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(preferences),
              platformAccountProvider.overrideWithBuild((_, _) => _owner),
              audioHandlerProvider.overrideWithValue(_NoSeekHandler()),
              kugouFriendListenControllerProvider.overrideWithValue(room),
              currentTrackProvider.overrideWithValue(_song),
              favoriteTrackIdsProvider.overrideWithValue(const {}),
              songFavoriteCountProvider.overrideWith((_, _) async => null),
              positionProvider.overrideWith((_) => Stream.value(Duration.zero)),
              playbackStateProvider.overrideWith(
                (_) => Stream.value(PlaybackState()),
              ),
              currentTimedLyricsProvider.overrideWith(
                (_) async => const LyricsDocument(
                  isSynced: true,
                  lines: [LyricsLine(time: Duration.zero, text: '当前歌词')],
                ),
              ),
            ],
            child: MaterialApp(
              theme: theme152(true),
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => openKugouFriendRoom(context, _owner),
                    child: const Text('打开酷狗一起听'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开酷狗一起听'));
        await tester.pumpAndSettle();
        final lyrics = find.byKey(const ValueKey('kugou-room-desktop-lyrics'));
        final transport = find.byKey(
          const ValueKey('kugou-room-playback-controls'),
        );
        expect(lyrics, findsOneWidget);
        expect(
          tester.getRect(lyrics).left,
          greaterThan(tester.getRect(transport).right),
        );
        expect(find.byTooltip('音频输出'), findsOneWidget);
        expect(find.text('音频输出'), findsNothing);
        expect(find.byTooltip('退出一起听'), findsNothing);
        expect(find.byTooltip('一起听播放列表'), findsOneWidget);
        expect(900 - tester.getRect(transport).bottom, lessThan(115));
        final menu = find.byKey(const ValueKey('kugou-room-menu'));
        await tester.tap(menu);
        await tester.pumpAndSettle();
        expect(find.text('退出一起听'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        final artwork = find.byKey(const ValueKey('kugou-room-artwork'));
        final members = find.byKey(const ValueKey('kugou-room-members'));
        expect(
          tester.getCenter(artwork).dx,
          closeTo(tester.getCenter(members).dx, .1),
        );
        final dismiss = find.byTooltip('返回房间上一页');
        expect(
          find.descendant(
            of: dismiss,
            matching: find.byIcon(CupertinoIcons.xmark),
          ),
          findsOneWidget,
        );
        expect(
          ModalRoute.of(tester.element(artwork))?.settings,
          isA<NowPlayingTransitionPage>(),
        );
        await tester.tap(find.byTooltip('歌词'));
        await tester.pump();
        expect(lyrics, findsNothing);
        await tester.tap(find.byTooltip('歌词'));
        await tester.pump();
        expect(lyrics, findsOneWidget);
        tester.view.physicalSize = const Size(820, 900);
        await tester.pump();
        expect(lyrics, findsNothing);
        expect(find.byTooltip('上一首'), findsOneWidget);
        expect(menu, findsOneWidget);
        await tester.tap(dismiss);
        await tester.pumpAndSettle();
        expect(find.text('打开酷狗一起听'), findsOneWidget);
        expect(room.room?.id, 42);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        room.dispose();
        await playback.updates.close();
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  test(
    'invitation feed deduplicates rooms, sorts newest first and excludes the sender',
    () {
      Map<String, Object?> invitation(
        String id,
        int time, {
        String from = '54321',
      }) => {
        'msgid': id,
        'addtime': time,
        'message': {
          'msgtype': 3011,
          'live_mode': 1,
          'roomid': id,
          'eid': 'event-$id',
          'invitor': from,
          'invitor_name': '测试听友',
        },
      };
      final feed = parseKugouInvitationFeed({
        'list': [
          invitation('1', 1700000000),
          invitation('2', 1700000010),
          invitation('2', 1700000010),
          invitation('3', 1700000020, from: '12345'),
        ],
      }, _owner.userId);
      expect(feed.events.map((e) => e.id), [
        'together:2:event-2:2',
        'together:1:event-1:1',
      ]);
    },
  );

  testWidgets(
    '30002 is a pending invitation and member status confirms entry',
    (tester) async {
      var status = 0;
      var sends = 0;
      final playback = _Playback();
      final repository = _Repository((request) {
        if (request.url.path.endsWith('/member/batch_invite')) {
          sends++;
          return {'status': 0, 'errcode': 30002};
        }
        if (request.url.path.endsWith('/musicroom/userlist')) {
          return _ok({
            'members': [
              {'userid': 54321, 'nickname': '测试听友', 'status': status},
            ],
          });
        }
        return _ok({'status': 1});
      });
      final room = _Room(repository, playback)
        ..room = const KugouFriendRoom(
          id: 42,
          eventId: 'event',
          ownerId: '12345',
          listVersion: '',
        );
      try {
        expect(await room.invite(_song, _peer), isTrue);
        expect(sends, 1);
        expect(room.error, isEmpty);
        expect(room.invitationConfirmed, isFalse);
        expect(room.pendingRecipient, '54321');
        await room.refresh();
        expect(room.peer, isNull);
        expect(room.pendingInvite?.displayName, '测试听友');
        expect(room.invitationConfirmed, isTrue);
        status = 1;
        await room.refresh();
        expect(room.peer?.id, '54321');
        expect(room.pendingInvite, isNull);
        expect(sends, 1);
      } finally {
        room.dispose();
        await playback.updates.close();
      }
    },
  );

  for (final (liveOnly, visibleEntry) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets(
      'Windows foreground invitation live=$liveOnly visibleEntry=$visibleEntry',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        SharedPreferences.setMockInitialValues({
          disclaimerAcceptedPreferenceKey: true,
          BetaEntryFlow.completedKey: false,
          'mesting_notice_permission_prompted_v1': true,
        });
        final preferences = await SharedPreferences.getInstance();
        final playback = _Playback();
        var invitationEvent = 'first-event';
        var invitationMessage = '1';
        final room = _Room(
          _Repository(
            (request) => _ok({
              'status': 1,
              'creator': 54321,
              'eid': invitationEvent,
              'room_type': 1,
            }),
          ),
          playback,
        );
        var inboxReads = 0;
        var pushStarts = 0;
        final history = KugouMessageCenterStore(
          owner: _owner,
          isCurrent: () => true,
          cacheFile: () async => null,
          pull: (_) async {
            inboxReads++;
            return const KugouConversationHistoryPage(
              cursor: 'end',
              syncToken: '',
              isEnd: true,
              messages: [],
            );
          },
        );
        NoticeFeed invitationFeed(NoticeAccount account) =>
            parseKugouInvitationFeed({
              'list': [
                {
                  'msgid': invitationMessage,
                  'tag': 'gentingsys',
                  'msgtype': 0,
                  'message': {
                    'msgtype': 3011,
                    'live_mode': 1,
                    'roomid': 42,
                    'eid': invitationEvent,
                    'invitor': 54321,
                    'invitor_name': '测试听友',
                    'songname': '测试邀请歌曲',
                    'singername': '测试歌手',
                  },
                },
              ],
            }, account.identity.userId);
        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                favoriteTrackIdsProvider.overrideWithValue(const {}),
                songFavoriteCountProvider.overrideWith((_, _) async => null),
                sharedPreferencesProvider.overrideWithValue(preferences),
                platformAccountProvider.overrideWithBuild((_, _) => _owner),
                betaEntryFlowProvider.overrideWith(
                  () => _EntryStage(
                    visibleEntry ? BetaEntryStage.welcome : BetaEntryStage.idle,
                  ),
                ),
                kugouFriendListenControllerProvider.overrideWithValue(room),
                kugouMessageCenterStoreProvider(
                  _owner.ownerId,
                ).overrideWithValue(history),
              ],
              child: MaterialApp(
                navigatorKey: appRootNavigatorKey,
                home: MusicNotificationCoordinator(
                  pushFactory:
                      ({
                        required owner,
                        required device,
                        required isCurrent,
                        required deliver,
                      }) => _PushSpy(
                        owner: owner,
                        device: device,
                        isCurrent: isCurrent,
                        deliver: deliver,
                        onStart: () => pushStarts++,
                      ),
                  invitationFeed: (account) async => liveOnly
                      ? const NoticeFeed('together-invitations', [])
                      : invitationFeed(account),
                  messageFeed: (account, cursor) async => NoticeFeed(
                    'messages',
                    const [],
                    cursor: 'committed',
                    kugouRows: liveOnly
                        ? [
                            {
                              'msgid': invitationMessage,
                              'tag': 'gentingsys',
                              'msgtype': 0,
                              'message': {
                                'msgtype': 3011,
                                'live_mode': 1,
                                'roomid': 42,
                                'eid': invitationEvent,
                                'invitor': 54321,
                                'invitor_name': '测试听友',
                                'songname': '测试邀请歌曲',
                                'singername': '测试歌手',
                              },
                            },
                          ]
                        : const [],
                  ),
                  child: const Scaffold(body: Text('主页')),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(preferences.getBool(BetaEntryFlow.completedKey), isFalse);
          if (visibleEntry) {
            expect(pushStarts, 0);
            expect(find.text('测试听友邀请你一起听'), findsNothing);
            expect(inboxReads, 0);
            return;
          }
          expect(pushStarts, 1);
          expect(find.text('测试听友邀请你一起听'), findsOneWidget);
          expect(find.text('测试邀请歌曲'), findsOneWidget);
          expect(find.text('测试歌手'), findsOneWidget);
          expect(inboxReads, greaterThan(0));
          expect(room.room, isNull);
          expect(find.text('加入'), findsOneWidget);
          await tester.tap(find.byTooltip('关闭邀请提示'));
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 9));
          await tester.pumpAndSettle();
          expect(find.text('测试听友邀请你一起听'), findsNothing);
          invitationMessage = '2';
          await tester.pump(const Duration(seconds: 9));
          await tester.pumpAndSettle();
          expect(find.text('测试听友邀请你一起听'), findsOneWidget);
          expect(room.room, isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          debugDefaultTargetPlatformOverride = null;
          history.dispose();
          room.dispose();
          await playback.updates.close();
        }
      },
    );
  }

  testWidgets('cold room recovery opens from the normal song page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final playback = _Playback();
    final repository = _Repository((request) {
      return switch (request.url.path) {
        '/msg.mobile/v3/msgtag/history' => _ok({
          'list': [
            {
              'msgid': '1234',
              'message': {
                'msgtype': 3011,
                'live_mode': 1,
                'roomid': 42,
                'eid': 'earlier-event',
                'invitor': 54321,
              },
            },
          ],
        }),
        '/genting/v4/musicroom/get_status' => _ok({
          'status': 1,
          'room_type': 1,
          'me_online': 1,
          'creator': 54321,
          'eid': 'current-event',
        }),
        '/genting/v4/musicroom/userlist' => _ok({
          'members': [
            {'userid': 54321, 'nickname': '测试听友', 'status': 1},
            {'userid': 12345, 'nickname': '我', 'status': 1},
          ],
        }),
        '/genting/v4/music/sync_player' => _ok({
          'progress_info': {
            'cur_song': _song.id.substring(6),
            'album_audio_id': _song.platformSongId,
            'progress': 15,
          },
          'pause': 1,
          'list_version': 'fixture-list',
        }),
        '/genting/v4/music/fetch_list' => _ok({
          'quantity': 1,
          'list_version': 'fixture-list',
          'songs_info': [
            {
              'hash': _song.id.substring(6),
              'album_audio_id': _song.platformSongId,
            },
          ],
        }),
        _ => throw StateError('Unexpected room path ${request.url.path}'),
      };
    });
    final room = _Room(repository, playback);
    try {
      expect(room.room, isNull);
      await room.restore();
      expect(room.room?.eventId, 'current-event');
      expect(room.peer?.id, '54321');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            favoriteTrackIdsProvider.overrideWithValue(const {}),
            songFavoriteCountProvider.overrideWith((_, _) async => null),
            platformAccountProvider.overrideWithBuild((_, _) => _owner),
            kugouFriendListenControllerProvider.overrideWithValue(room),
            currentTrackProvider.overrideWithValue(_song),
            positionProvider.overrideWith(
              (_) => Stream.value(const Duration(seconds: 15)),
            ),
            playbackStateProvider.overrideWith(
              (_) => Stream.value(PlaybackState(playing: true)),
            ),
            currentTimedLyricsProvider.overrideWith(
              (_) async => const LyricsDocument(lines: [], isSynced: false),
            ),
          ],
          child: MaterialApp(
            theme: theme152(false),
            home: const NowPlayingPage(),
          ),
        ),
      );
      await _advanceRoomMotion(tester);
      expect(find.byType(KugouFriendListenPage), findsOneWidget);
      expect(find.text('正在同步一起听时长'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      room.dispose();
      await playback.updates.close();
    }
  });

  for (final dark in [false, true]) {
    testWidgets(
      'active player entry, busy controls and chat keyboard dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        String? clipboard;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard = (call.arguments as Map)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        final playback = _Playback();
        final shareReply = Completer<Map<String, Object?>>();
        final repository = _Repository(
          (request) => request.url.path.endsWith('/musicroom/getcode')
              ? shareReply.future
              : _ok({}),
        );
        final room = _Room(repository, playback)
          ..room = const KugouFriendRoom(
            id: 42,
            eventId: 'event',
            ownerId: '12345',
            listVersion: '',
          )
          ..peer = _peer;
        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                favoriteTrackIdsProvider.overrideWithValue(const {}),
                songFavoriteCountProvider.overrideWith((_, _) async => null),
                platformAccountProvider.overrideWithBuild((_, _) => _owner),
                kugouFriendListenControllerProvider.overrideWithValue(room),
                kugouSocialRepositoryProvider.overrideWithValue(
                  _EmptyContacts(repository.api),
                ),
                currentTrackProvider.overrideWithValue(_song),
                positionProvider.overrideWith(
                  (_) => Stream.value(const Duration(seconds: 15)),
                ),
                playbackStateProvider.overrideWith(
                  (_) => Stream.value(PlaybackState(playing: true)),
                ),
                currentTimedLyricsProvider.overrideWith(
                  (_) async => const LyricsDocument(lines: [], isSynced: false),
                ),
              ],
              child: MaterialApp(
                theme: theme152(dark),
                builder: (_, child) =>
                    RepaintBoundary(key: uiFixCaptureKey, child: child!),
                home: const NowPlayingPage(),
              ),
            ),
          );
          await _advanceRoomMotion(tester);
          expect(find.byType(KugouFriendListenPage), findsOneWidget);
          expect(find.text('一起听'), findsOneWidget);
          expect(tester.getRect(find.text('一起听')).top, greaterThanOrEqualTo(0));
          expect(tester.getRect(find.text('一起听')).bottom, lessThan(100));
          expect(find.text('正在同步一起听时长'), findsOneWidget);
          final slider = find.byType(GlassSlider);
          final originalState = tester.state(slider);
          final originalSize = tester.getSize(slider);
          final play = find.byTooltip('暂停');
          final playSize = tester.getSize(play);
          for (var i = 0; i < 3; i++) {
            room.busyForTest(true);
            await tester.pump();
            expect(tester.state(slider), same(originalState));
            expect(tester.getSize(slider), originalSize);
            expect(tester.getSize(play), playSize);
            room.busyForTest(false);
            await tester.pump();
          }
          await tester.tap(find.text('氛围'));
          await _advanceRoomMotion(tester);
          expect(tester.state(slider), same(originalState));
          expect(tester.getSize(slider), originalSize);
          await tester.tap(find.text('氛围'));
          await _advanceRoomMotion(tester);
          await captureUiFix(
            tester,
            '138-room-${dark ? 'dark' : 'light'}',
            settleAnimations: false,
          );
          expect(
            find.byKey(const ValueKey('kugou-room-chat-voice')),
            findsNothing,
          );
          await tester.tap(find.text('聊天'));
          await _advanceRoomMotion(tester);
          expect(
            find.byKey(const ValueKey('kugou-room-chat-voice')),
            findsOneWidget,
          );
          expect(find.text('语音对讲'), findsOneWidget);
          await tester.tap(find.byType(EditableText));
          await tester.enterText(find.byType(EditableText), '测试');
          for (final inset in [90.0, 180.0, 280.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: inset);
            await tester.pump();
            final editor = tester.getRect(find.byType(EditableText));
            expect(editor.bottom, lessThanOrEqualTo(844 - inset));
            expect(tester.takeException(), isNull);
          }
          await tester.pump(const Duration(milliseconds: 250));
          await captureUiFix(
            tester,
            '139-room-keyboard-${dark ? 'dark' : 'light'}',
            settleAnimations: false,
          );
          tester.view.viewInsets = const FakeViewPadding();
          tester.state<NavigatorState>(find.byType(Navigator).first).pop();
          await _advanceRoomMotion(tester);
          room.waitingForTest();
          await tester.pump(const Duration(milliseconds: 150));
          expect(find.text('等待好友加入 · 邀请送达待确认'), findsOneWidget);
          final invited = find.byKey(const ValueKey('kugou-waiting-friend'));
          expect(
            find.byKey(const ValueKey('kugou-waiting-self')),
            findsOneWidget,
          );
          expect(invited, findsOneWidget);
          expect(
            find.byKey(const ValueKey('kugou-waiting-wave')),
            findsOneWidget,
          );
          expect(find.byType(CircularProgressIndicator), findsNothing);
          final roomMenu = find.byKey(const ValueKey('kugou-room-menu'));
          expect(roomMenu.hitTestable(), findsOneWidget);
          await tester.tap(roomMenu);
          await _advanceRoomMotion(tester);
          await tester.tap(find.text('退出一起听'));
          await _advanceRoomMotion(tester);
          expect(find.text('将结束本次等待，并恢复普通播放。'), findsOneWidget);
          await tester.tap(find.text('继续等待'));
          await _advanceRoomMotion(tester);
          expect(invited, findsOneWidget);
          await captureUiFix(
            tester,
            '138-room-waiting-${dark ? 'dark' : 'light'}',
            settleAnimations: false,
          );
          await tester.tap(invited);
          await tester.pump(const Duration(milliseconds: 500));
          await tester.tap(find.text('复制链接'));
          await tester.pump();
          expect(find.byType(LinearProgressIndicator), findsNothing);
          expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
          shareReply.complete(
            _ok({'snapshot': 'https://activity.kugou.com/followlisten/test'}),
          );
          await tester.pump(const Duration(milliseconds: 400));
          for (var tick = 0; tick < 20 && room.busy; tick++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(room.busy, isFalse);
          await tester.pump(const Duration(milliseconds: 100));
          final copied = find.text('邀请链接已复制');
          expect(clipboard, 'https://activity.kugou.com/followlisten/test');
          expect(copied, findsOneWidget, reason: room.error);
          final foreground = tester.widget<Text>(copied).style!.color!;
          final materials = find.ancestor(
            of: copied,
            matching: find.byType(Material),
          );
          final background = materials
              .evaluate()
              .map((e) => e.widget as Material)
              .where((m) => m.color != null && m.color!.a == 1)
              .last
              .color!;
          final high = foreground.computeLuminance();
          final low = background.computeLuminance();
          final ratio = high > low
              ? (high + .05) / (low + .05)
              : (low + .05) / (high + .05);
          expect(ratio, greaterThan(4.5));
          await captureUiFix(
            tester,
            '138-share-copy-${dark ? 'dark' : 'light'}',
            settleAnimations: false,
          );
          await tester.pump(const Duration(seconds: 3));
          await tester.pump(const Duration(milliseconds: 250));
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          room.dispose();
          await playback.updates.close();
        }
      },
    );
  }
}

/// The live disc and invitation pulse keep animating while a route settles.
Future<void> _advanceRoomMotion(WidgetTester tester) async {
  for (var frame = 0; frame < 34; frame++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}
