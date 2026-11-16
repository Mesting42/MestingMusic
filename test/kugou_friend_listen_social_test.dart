import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_social_pages.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_report.dart';
import 'package:mesting_music/features/notifications/notification_target.dart';
import 'package:mesting_music/shared/widgets/beta_bottom_search.dart';
import 'support/release_152_qa.dart';
import 'support/ui_fix_capture.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/kugou_together/together_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/notification_models.dart';

const _account = PlatformSession(
  userId: '12345',
  token: 'fixture-lite',
  kugouStandardToken: 'fixture-main',
);
const _device = {'mid': 'test-mid', 'uuid': 'test-uuid', 'dfid': 'test-dfid'};
final _now = DateTime.fromMillisecondsSinceEpoch(1794744000000);

http.Response _ok(Object? data) => http.Response(
  jsonEncode({'status': 1, 'data': data}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

KugouSocialApi _api(
  Future<http.Response> Function(http.Request) serve, {
  PlatformSession? Function()? owner,
}) => KugouSocialApi(
  KugouOfficialApi(
    client: MockClient(serve),
    currentIdentity: owner ?? () => _account,
    device: () async => _device,
    clock: () => _now,
  ),
);

class _Playback implements TogetherPlayback {
  _Playback(this.current);
  final updates = StreamController<String>.broadcast(sync: true);
  @override
  Track? current;
  @override
  List<Track> get queue => current == null ? [] : [current!];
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
  }) async {
    current = song.track;
    playing = autoplay;
    this.position = position;
  }

  @override
  Future<void> seek(Duration value) async => position = value;
  @override
  Future<void> setPlaying(bool value) async => playing = value;
}

void main() {
  setUpAll(initialize151QA);
  setUpAll(initializeUiFixCapture);

  test(
    'private text sends the official native token and preserves the supplied tag',
    () async {
      final requests = <http.Request>[];
      final api = _api((request) async {
        requests.add(request);
        return _ok({'msgid': 900});
      });
      await KugouSocialRepository(api).send(
        _account,
        const NoticeTarget(
          kind: NoticeTargetKind.conversation,
          id: '54321',
          tag: 'chat:12345_54321',
        ),
        '你好',
      );
      final request = requests.single;
      expect(request.url.host, 'msg.mobile.kugou.com');
      expect(request.url.path, '/v3/chat/push/');
      expect(request.url.queryParameters['token'], 'fixture-main');
      expect(request.url.queryParameters['userid'], '12345');
      final body = noticeMap(request.body);
      expect(body['mtag'], 'chat:12345_54321');
      expect(body['message'], containsPair('msgtype', 801));
      expect(body['message'], containsPair('alert', '你好'));
    },
  );

  test('private text requires the official message receipt', () async {
    final api = _api((request) async => _ok({}));
    await expectLater(
      KugouSocialRepository(api).send(
        _account,
        const NoticeTarget(
          kind: NoticeTargetKind.conversation,
          id: '54321',
          tag: 'chat:12345_54321',
        ),
        '你好',
      ),
      throwsA(
        isA<KugouOfficialException>().having(
          (error) => error.message,
          'message',
          contains('发送回执'),
        ),
      ),
    );
  });

  test('friend recommendations use the official legacy relation contract', () async {
    final requests = <http.Request>[];
    final api = _api((request) async {
      requests.add(request);
      return _ok({
        'list': [
          {
            'userid': 67890,
            'nickname': '推荐听友',
            'source_desc': '可能认识的人',
          },
        ],
      });
    });
    final page = await KugouSocialRepository(api).recommendations(_account);
    expect(page.contacts.single.displayName, '推荐听友');
    expect(requests.single.url.host, 'acsing.kugou.com');
    expect(
      requests.single.url.path,
      '/sing7/relation/json/v2/friend_recommend_list',
    );
    expect(requests.single.url.queryParameters['sign'], isNotEmpty);
  });

  testWidgets(
    'playback intent drains after an invite and a playing background keeps polling',
    (tester) async {
      final inviteReply = Completer<http.Response>();
      final operations = <Map<String, dynamic>>[];
      var statusReads = 0;
      final api = _api((request) async {
        if (request.url.path.endsWith('/musicroom/init')) {
          return _ok({
            'roomid': 42,
            'eid': 'pair-event',
            'list_version': 'list-1',
          });
        }
        if (request.url.path.endsWith('/member/batch_invite')) {
          return inviteReply.future;
        }
        if (request.url.path.endsWith('/music/player_opr')) {
          operations.add(noticeMap(request.body));
          return _ok({});
        }
        if (request.url.path.endsWith('/musicroom/get_status')) {
          statusReads++;
          return _ok({'status': 1, 'hbt_intval': 20});
        }
        if (request.url.path.endsWith('/musicroom/userlist')) {
          return _ok({
            'members': [
              {'userid': 12345, 'nickname': '自己'},
              {'userid': 54321, 'nickname': '听友'},
            ],
          });
        }
        return _ok({});
      });
      final playback = _Playback(
        const TogetherSong(
          hash: '0123456789abcdef0123456789abcdef',
          mixId: '73',
        ).track,
      );
      final controller = KugouFriendListenController(
        KugouFriendListenRepository(api, _account),
        playback,
        hasPublicRoom: () => false,
      );
      try {
        final invited = controller.invite(
          playback.current!,
          const KugouContact(id: '54321', name: '听友'),
        );
        await tester.pump();
        expect(controller.busy, isTrue);
        playback.updates.add('play');
        playback.updates.add('pause');
        inviteReply.complete(_ok({'cnt': 1}));
        expect(await invited, isTrue);
        await tester.pump(const Duration(milliseconds: 200));
        expect(operations, hasLength(1));
        expect(operations.single, containsPair('action', 3));
        expect(operations.single, containsPair('pause', 2));
        for (var tick = 0; tick < 10 && controller.busy; tick++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(controller.busy, isFalse);

        controller.didChangeAppLifecycleState(AppLifecycleState.paused);
        // Resuming the poll loop starts one request immediately. Let that
        // in-flight read finish instead of waiting on a second coalesced call.
        for (var tick = 0; tick < 20 && controller.peer == null; tick++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(statusReads, 1);
        expect(controller.peer?.id, '54321');
      } finally {
        // A stand-alone controller has no widget owner. Dispose it before
        // Flutter checks that the fake-async zone has no active poll timer.
        controller.dispose();
        await playback.updates.close();
      }
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'real relation rows navigate between tabs and profile dark=$dark',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final navigation = BetaBottomSearchHost(
          location: '/music/me',
          openMusicSearch: () {},
        );
        addTearDown(navigation.dispose);
        final requests = <String>[];
        final api = _api((request) async {
          requests.add(request.url.path);
          if (request.url.path.endsWith('relationuser/v3/get_rel')) {
            final body = noticeMap(request.body);
            expect(body['t_userid'], 54321);
            expect(body['params'], isNotEmpty);
            return _ok({
              'relation': 3,
              'ta_info': {
                'userid': 54321,
                'nickname': '测试听友',
                'descri': '音乐里的普通一天',
                'follows': 4,
                'fans': 6,
                'friends': 2,
              },
            });
          }
          if (request.url.path.endsWith('getOneListenReport')) {
            return _ok({
              'nickName': 'Mesting',
              'toNickName': '测试听友',
              'duration': 540,
              'songCount': 9,
              'rank_song': [
                {'name': '空空', 'singer_name': '陈粒'},
                {'name': '走马', 'singer_name': '陈粒'},
                {'name': '下雨天', 'singer_name': '南拳妈妈'},
              ],
            });
          }
          return _ok({
            'total': 1,
            'lists': [
              {'userid': 54321, 'nickname': '测试听友', 'signature': '音乐里的普通一天'},
            ],
          });
        });
        Future<void> mount(Widget page) => tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              platformAccountProvider.overrideWithBuild((_, _) => _account),
              kugouSocialRepositoryProvider.overrideWithValue(
                KugouSocialRepository(api),
              ),
            ],
            child: MaterialApp(
              theme: theme152(dark),
              builder: (context, child) => BetaBottomSearchScope(
                host: navigation,
                child: RepaintBoundary(key: uiFixCaptureKey, child: child!),
              ),
              home: page,
            ),
          ),
        );
        await mount(const KugouContactsScreen(owner: _account));
        await tester.pumpAndSettle();
        expect(find.text('测试听友'), findsOneWidget);
        await tester.tap(find.text('关注'));
        await tester.pumpAndSettle();
        expect(find.text('搜索已关注的人'), findsOneWidget);
        expect(requests, contains('/v4/follow_list'));
        await captureUiFix(tester, '130-following-${dark ? 'dark' : 'light'}');
        final readsBeforeFiltering = requests.length;
        await tester.tap(find.byKey(const ValueKey('kugou-follow-singer')));
        await tester.pumpAndSettle();
        expect(find.text('测试听友'), findsNothing);
        expect(find.text('还没有关注歌手'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('kugou-follow-all')));
        await tester.pumpAndSettle();
        expect(requests.length, readsBeforeFiltering);
        await tester.tap(find.text('测试听友'));
        await tester.pumpAndSettle();
        expect(find.text('互相关注'), findsOneWidget);
        expect(find.text('4 关注'), findsOneWidget);
        expect(find.text('6 粉丝'), findsOneWidget);
        await captureUiFix(tester, '130-profile-${dark ? 'dark' : 'light'}');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await mount(
          const KugouFriendListenReport(
            owner: _account,
            peerId: '54321',
            roomId: '42',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('初遇心动'), findsOneWidget);
        expect(find.text('9 首'), findsOneWidget);
        await captureUiFix(
          tester,
          '130-together-report-${dark ? 'dark' : 'light'}',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  test(
    'official pair creation and invitation have a separate contract',
    () async {
      final requests = <String>[];
      final api = _api((request) async {
        final body = noticeMap(request.body);
        requests.add(request.url.path);
        expect(request.method, 'POST');
        expect(request.url.scheme, 'https');
        expect(request.url.queryParameters['appid'], '1005');
        expect(request.url.queryParameters.containsKey('token'), isFalse);
        expect(body['token'], 'fixture-main');
        expect(body['userid'], 12345);
        if (request.url.path.endsWith('/musicroom/init')) {
          expect(body['live_mode'], 1);
          expect(body['room_type'], 1);
          expect(body['progress_info'], containsPair('progress', 13));
          expect(body['progress_info'], containsPair('pause', 1));
          expect(body['progress_info'], containsPair('album_audio_id', 73));
          return _ok({
            'roomid': 42,
            'eid': 'pair-event',
            'list_version': 'list-1',
          });
        }
        expect(body['roomid'], 42);
        expect(body['invite_ids'], '54321');
        return _ok({'cnt': 1});
      });
      final repository = KugouFriendListenRepository(api, _account);
      final room = await repository.create(
        const TogetherSong(
          hash: '0123456789abcdef0123456789abcdef',
          mixId: '73',
        ),
        const Duration(milliseconds: 13456),
        true,
      );
      expect(await repository.invite(room, '54321'), isTrue);
      expect(await repository.invite(room, _account.userId), isFalse);
      expect(requests, [
        '/genting/v4/musicroom/init',
        '/genting/v4/member/batch_invite',
      ]);
    },
  );

  test(
    'invite accepts only the official notification type and current event',
    () async {
      final row = {
        'msgtype': 3011,
        'message': jsonEncode({
          'roomid': 42,
          'live_mode': 1,
          'eid': 'old-event',
          'invitor': 54321,
          'invitor_name': '好友',
          'songname': '一首歌',
        }),
      };
      final invite = KugouFriendInvitation.decode(row);
      expect(invite?.inviter.name, '好友');
      expect(KugouFriendInvitation.decode({...row, 'msgtype': 3002}), isNull);
      final routes = <String>[];
      final api = _api((request) async {
        routes.add(request.url.path);
        return _ok({
          'creator': 54321,
          'room_type': 1,
          'status': 1,
          'eid': 'new-event',
        });
      });
      await expectLater(
        KugouFriendListenRepository(api, _account).join(invite!),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(routes, ['/genting/v4/musicroom/get_status']);
    },
  );

  test(
    'confirmed friends list uses encrypted native fields and no plain token',
    () async {
      final api = _api((request) async {
        expect(request.url.path, '/v2/friends_list');
        final body = noticeMap(request.body);
        expect(body['p'], matches(r'^[0-9A-F]{256}$'));
        expect(body['params'], matches(r'^[0-9a-f]+$'));
        expect(body['userid'], 12345);
        expect(request.body, isNot(contains('fixture-main')));
        expect(request.url.queryParameters.containsKey('token'), isFalse);
        return _ok({
          'total': 1,
          'lists': [
            {'userid': 54321, 'nickname': '互关好友'},
          ],
        });
      });
      final friends = await KugouSocialRepository(
        api,
      ).contacts(_account, KugouContacts.friends);
      expect(friends.total, 1);
      expect(friends.contacts.single.displayName, '互关好友');
      expect(friends.hasMore, isFalse);
    },
  );

  test('retired accounts cannot publish late relationship results', () async {
    PlatformSession? owner = _account;
    final api = _api((request) async {
      owner = null;
      return _ok({'total': 0, 'lists': []});
    }, owner: () => owner);
    await expectLater(
      KugouSocialRepository(api).contacts(_account, KugouContacts.fans),
      throwsA(isA<KugouOfficialException>()),
    );
  });

  test(
    'history uses the report contract and keeps records if the ranking fails',
    () async {
      final api = _api((request) async {
        expect(request.method, 'GET');
        expect(request.url.queryParameters['clientver'], '1000');
        expect(request.url.queryParameters['srcappid'], '2919');
        expect(
          request.url.queryParameters['clienttime'],
          '${_now.millisecondsSinceEpoch ~/ 1000}',
        );
        if (request.url.path.endsWith('getUserListenTopX')) {
          return http.Response('temporarily unavailable', 503);
        }
        expect(request.url.queryParameters['pageSize'], '20');
        return _ok({
          'list': [
            {
              'toUserId': 54321,
              'toNickName': '好友',
              'roomId': 42,
              'duration': 545,
              'songCount': 9,
              'meetTime': 1794743890,
            },
          ],
        });
      });
      final result = await KugouFriendListenRepository(
        api,
        _account,
      ).history(1);
      expect(result.recent.single.songs, 9);
      expect(result.frequent, isNull);
      final report = KugouFriendListenRepository.reportUri(
        peerId: '54321',
        roomId: '42',
      );
      expect(report.queryParameters['onlyType'], 'one');
      expect(report.queryParameters['roomid'], '42');
      expect(report.queryParameters.keys, isNot(contains('token')));
    },
  );
}
