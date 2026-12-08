import 'dart:io' show HandshakeException, HttpDate;
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_social_pages.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_invite_actions.dart';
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
import 'package:mesting_music/features/music_platform/data/kugou_user_search_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_voice_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/kugou_notice_history.dart';
import 'package:mesting_music/features/notifications/notification_models.dart';
import 'package:mesting_music/features/notifications/notification_sources.dart';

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
    'private text sends the native token and a validated recipient',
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
      expect(request.url.host, 'gateway.kugou.com');
      expect(request.url.path, '/msg.mobile/v1/chat/send');
      expect(request.url.queryParameters['token'], 'fixture-main');
      expect(request.url.queryParameters['userid'], '12345');
      final body = noticeMap(request.body);
      expect(body['tuid'], 54321);
      expect(body, isNot(contains('mtag')));
      expect(body['message'], containsPair('msgtype', 201));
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

  test(
    'both users get the same private tag and unrelated tags cannot send',
    () async {
      final requests = <http.Request>[];
      final repository = KugouSocialRepository(
        _api((request) async {
          requests.add(request);
          return _ok({
            'ta_info': {'userid': 999, 'nickname': '听友'},
          });
        }),
      );
      final target = await repository.conversation(
        _account,
        const KugouContact(id: '999', name: ''),
      );
      expect(target.tag, 'chat:999_12345');
      await expectLater(
        repository.send(
          _account,
          const NoticeTarget(
            kind: NoticeTargetKind.conversation,
            id: '999',
            tag: 'chat:999_76543',
          ),
          '你好',
        ),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(requests.single.url.path, '/relationuser/v3/get_rel');
    },
  );

  test(
    'user search encrypts the query and keeps usable mixed search rows',
    () async {
      final requests = <http.Request>[];
      final repository = KugouUserSearchRepository(
        KugouSocialRepository(
          _api((request) async {
            requests.add(request);
            return _ok({
              'nextpage': 2,
              'lists': [
                {
                  'userid': 920,
                  'nickname': '听友',
                  'display_userid': 'encoded',
                  'relation': 1,
                  'fans': 18,
                },
                {'userid': 0, 'nickname': '无效条目'},
              ],
            });
          }),
        ),
      );
      final result = await repository.search(_account, '测试昵称');
      final request = requests.single;
      expect(request.url.path, '/extsearchservice/v3/user_search');
      expect(request.url.queryParameters['plat'], '1');
      expect(request.url.queryParameters.containsKey('token'), isFalse);
      final body = noticeMap(request.body);
      expect(body['p'], isNotEmpty);
      expect(body['params'], isNotEmpty);
      expect(request.body, isNot(contains('测试昵称')));
      expect(result.items.single.kugouUser?.relation, 1);
      expect(result.items.single.subtitle, '酷狗 ID：920 · 粉丝 18');
      expect(result.hasMore, isTrue);
      expect(result.nextPage, 2);
    },
  );

  test(
    'empty friend lists accept total zero and reject a missing nonempty list',
    () async {
      var count = 0;
      final repository = KugouSocialRepository(
        _api((_) async {
          return _ok({'total': count});
        }),
      );
      final page = await repository.contacts(_account, KugouContacts.friends);
      expect(page.contacts, isEmpty);
      expect(page.total, 0);
      count = 1;
      await expectLater(
        repository.contacts(_account, KugouContacts.friends),
        throwsA(isA<KugouOfficialException>()),
      );
    },
  );

  test('follow succeeds only after explicit profile readback', () async {
    final paths = <String>[];
    var relation = 0;
    final repository = KugouSocialRepository(
      _api((request) async {
        paths.add(request.url.path);
        return request.url.path.endsWith('get_ta_info')
            ? _ok({'relation': relation, 'userid': 54321, 'nickname': '听友'})
            : _ok({});
      }),
    );
    await expectLater(
      repository.setFollowing(_account, '54321', true),
      throwsA(isA<KugouOfficialException>()),
    );
    relation = 3;
    expect(
      (await repository.setFollowing(_account, '54321', true)).relation,
      3,
    );
    expect(paths, [
      '/relation.user/v2/follow',
      '/v5/get_ta_info',
      '/relation.user/v2/follow',
      '/v5/get_ta_info',
    ]);
  });

  test(
    'visitors merge both official lists and follow the explicit next flag',
    () async {
      final repository = KugouSocialRepository(
        _api(
          (request) async => _ok({
            'total': 2,
            'next': 1,
            'singer_list': [
              {'userid': 54321, 'nickname': '艺人访客'},
            ],
            'list': [
              {'userid': 54321, 'nickname': '艺人访客'},
              {'userid': 67890, 'nickname': '普通访客'},
            ],
          }),
        ),
      );
      final page = await repository.contacts(_account, KugouContacts.visitors);
      expect(page.contacts.map((user) => user.id), ['54321', '67890']);
      expect(page.hasMore, isTrue);
    },
  );

  test('offline message fetch preserves typed private destinations', () async {
    final repository = KugouSocialRepository(
      _api((request) async {
        expect(request.method, 'GET');
        expect(request.url.host, 'gateway.kugou.com');
        expect(request.url.path, '/msg.mobile/v3/sync/fetch');
        expect(request.url.queryParameters['machine'], 'Android');
        expect(request.url.queryParameters['token'], 'fixture-main');
        return http.Response(
          jsonEncode({
            'status': 1,
            'list': [
              {
                'msgid': 771,
                'uid': 54321,
                'tag': 'chat:12345_54321',
                'message': {'msgtype': 801, 'nickname': '听友', 'alert': '你好'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final messages = await repository.messageHistory(_account);
    expect(messages.single.target?.id, '54321');
    expect(messages.single.target?.tag, 'chat:12345_54321');
    expect(messages.single.body, '你好');
  });

  test(
    'fan-chat alias normalizes the exact sender to a private conversation',
    () {
      final feed = parseKugouNoticeFetch({
        'status': 1,
        'list': [
          {
            'msgid': 991,
            'uid': 999,
            'md': 'uikit',
            'tag': '___CHAT:FANS___',
            'message': {'msgtype': 801, 'alert': '你好'},
          },
        ],
      }, _account.userId);
      expect(feed.events.single.kind, MusicNoticeKind.privateMessage);
      expect(feed.events.single.target?.tag, 'chat:999_12345');
      expect(feed.events.single.target?.id, '999');
    },
  );

  test(
    'voice sends only after upload authorization and a valid receipt',
    () async {
      final requests = <http.Request>[];
      final api = _api((request) async {
        requests.add(request);
        return switch (request.url.path) {
          '/v1/upload/auth' => _ok({'authorization': 'upload-grant'}),
          '/v3/upload' => _ok({
            'x-bss-bucket': 'voicemsg',
            'x-bss-filename': 'fixture.m4a',
          }),
          '/relationuser/v3/get_rel' => _ok({
            'relation': 3,
            'ta_info': {'userid': 54321, 'nickname': '听友'},
          }),
          _ => _ok({'msgid': 900}),
        };
      });
      final bytes = Uint8List.fromList([0, 1, 2]);
      final voice = await KugouVoiceRepository(
        api,
      ).upload(_account, bytes, seconds: 2);
      expect(requests.first.url.queryParameters['token'], 'fixture-main');
      final upload = requests.last;
      expect(upload.url.queryParameters['authorization'], 'upload-grant');
      final query = upload.url.queryParameters;
      expect(query['token'], 'fixture-main');
      expect(query['userid'], '12345');
      expect(query['body_empty'], '1');
      expect(query['signature'], kugouNoticeSignature(_account, query, ''));
      expect(upload.bodyBytes, bytes);
      final id = await KugouSocialRepository(api).sendVoice(
        _account,
        const NoticeTarget(
          kind: NoticeTargetKind.conversation,
          id: '54321',
          tag: 'chat:12345_54321',
        ),
        voice,
      );
      expect(id, '900');
      expect(
        noticeMap(requests.last.body)['message'],
        containsPair('msgtype', 203),
      );
      expect(
        noticeMap(requests.last.body)['message'],
        containsPair('timelen', 2),
      );
      expect(requests.last.url.path, '/msg.mobile/v1/chat/send');
    },
  );

  test(
    'chat history decodes approved voice CDN only and retains text emoji',
    () {
      final rows = parseKugouNoticeHistory({
        'status': 1,
        'list': [
          {
            'msgid': 1,
            'uid': 12345,
            'addtime': 10,
            'message': jsonEncode({
              'msgtype': 803,
              'url': 'http://voicemsg.bssdlbig.kugou.com/a.m4a',
              'duration': 2,
            }),
          },
          {
            'msgid': 2,
            'uid': 12345,
            'addtime': 11,
            'message': {
              'msgtype': 803,
              'url': 'https://example.com/a.m4a',
              'duration': 2,
            },
          },
          {
            'msgid': 3,
            'uid': 12345,
            'addtime': 12,
            'message': {'msgtype': 801, 'alert': '你好 🎵'},
          },
        ],
      });
      expect(
        rows[0].voice?.uri.toString(),
        'https://voicemsgbssdlbig.kugou.com/a.m4a',
      );
      expect(rows[0].voice?.seconds, 2);
      expect(rows[1].voice, isNull);
      expect(rows[2].text, '你好 🎵');
    },
  );

  test(
    'official room invitation round-trips through the typed notification',
    () {
      final destination = kugouNoticeTarget(
        {'msgtype': 3011, 'tag': 'gentingsys'},
        {
          'live_mode': 1,
          'roomid': 600,
          'eid': 'room-600_a',
          'invitor': 54321,
          'invitor_name': '听友',
        },
        MusicNoticeKind.interaction,
      );
      final restored = NoticeTarget.fromJson(destination.toJson());
      final invitation = KugouFriendInvitation.fromTarget(restored);
      expect(invitation?.roomId, 600);
      expect(invitation?.eventId, 'room-600_a');
      expect(invitation?.inviter.id, '54321');
    },
  );

  test(
    'friend recommendations use the official legacy relation contract',
    () async {
      final requests = <http.Request>[];
      final api = _api((request) async {
        requests.add(request);
        return _ok({
          'list': [
            {'userid': 67890, 'nickname': '推荐听友', 'source_desc': '可能认识的人'},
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
    },
  );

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
              {'userid': 12345, 'nickname': '自己', 'status': 1},
              {'userid': 54321, 'nickname': '听友', 'status': 1},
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
        expect(controller.latestArrival?.id, '54321');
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
          if (request.url.path.endsWith('/v5/get_ta_info')) {
            final body = noticeMap(request.body);
            expect(body['t_userid'], 54321);
            expect(body['p'], isNotEmpty);
            expect(body.containsKey('params'), isFalse);
            return _ok({
              'relation': 3,
              'ta_info': {
                'userid': 54321,
                'nickname': '测试听友',
                'descri': '音乐里的普通一天',
                'follows': 4,
                'fans': 6,
                // These list-visibility flags must not hide profile counts.
                'follow_visible': 0,
                'fanslist_visible': 0,
                'followlist_visible': 0,
                'friends': 2,
                'hvisitors': 616,
                // Native optInt("dynamic_count", 0) also covers omission.
              },
            });
          }
          if (request.url.path.endsWith('/get_user_abstract')) {
            final body = noticeMap(request.body);
            expect(body['userid'], '12345');
            expect(body['t_userid'], 54321);
            return _ok({'userid': 54321});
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
              {
                'userid': 54321,
                'nickname': '测试听友',
                'signature': '音乐里的普通一天',
                'relation': 3,
              },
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
        expect(find.text('已关注'), findsOneWidget);
        expect(find.text('4 关注'), findsOneWidget);
        expect(find.text('6 粉丝'), findsOneWidget);
        expect(find.text('616 访客'), findsOneWidget);
        expect(find.text('暂无数据'), findsOneWidget);
        expect(find.text('一起听'), findsNothing);
        await captureUiFix(tester, '130-profile-${dark ? 'dark' : 'light'}');
        await tester.tap(find.text('动态'));
        await tester.pumpAndSettle();
        expect(find.text('暂无数据'), findsOneWidget);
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
          expect(body['progress_info'], containsPair('album_audio_id', '73'));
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
            {'userid': 54321, 'nickname': '互关好友', 'relation': 3},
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

  for (final route in [
    KugouSocialRoute.friends,
    KugouSocialRoute.following,
    KugouSocialRoute.fans,
  ]) {
    testWidgets(
      'Windows corrects one rejected clock for ${route.name}',
      (tester) async {
        await tester.runAsync(() async {
          final server = _now.add(const Duration(minutes: 2));
          final observed = <int>[];
          final api = _api((request) async {
            final query = request.url.queryParameters;
            observed.add(int.parse(query['clienttime']!));
            expect(request.url.path, route.path);
            expect(
              query['signature'],
              kugouNoticeSignature(_account, query, request.body),
            );
            expect(noticeMap(request.body)['userid'], 12345);
            if (observed.length == 1) {
              return http.Response(
                '{"status":0,"error_code":20006}',
                200,
                headers: {'date': HttpDate.format(server.toUtc())},
              );
            }
            return _ok({'total': 1});
          });
          expect(await api.relation(route, _account), {'total': 1});
          expect(observed, [
            _now.millisecondsSinceEpoch ~/ 1000,
            server.millisecondsSinceEpoch ~/ 1000,
          ]);
        });
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );
  }

  testWidgets(
    'Windows recovers the same relation read through the service gateway',
    (tester) async {
      await tester.runAsync(() async {
        final calls = <String>[];
        final api = _api((request) async {
          calls.add('${request.url.host}${request.url.path}');
          expect(request.url.scheme, 'https');
          expect(noticeMap(request.body)['userid'], 12345);
          if (calls.length == 1) throw const HandshakeException('fixture');
          return _ok({'total': 1});
        });
        expect(await api.relation(KugouSocialRoute.friends, _account), {
          'total': 1,
        });
        expect(calls, [
          'relationuser.kugou.com/v2/friends_list',
          'gateway.kugou.com/relation.user/v2/friends_list',
        ]);
      });
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows keeps persistent relation rejection as an error',
    (tester) async {
      await tester.runAsync(() async {
        var requests = 0;
        final date = HttpDate.format(
          _now.add(const Duration(minutes: 2)).toUtc(),
        );
        final api = _api((_) async {
          requests++;
          return http.Response(
            '{"status":0,"error_code":20006}',
            200,
            headers: {'date': date},
          );
        });
        await expectLater(
          api.relation(KugouSocialRoute.friends, _account),
          throwsA(
            isA<KugouOfficialException>()
                .having((error) => error.serviceCode, 'service code', 20006)
                .having(
                  (error) => error.loginRequired,
                  'offer reauthorization',
                  true,
                ),
          ),
        );
        expect(requests, 2);
      });
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('four invitation actions stay in one row on a narrow phone', (
    tester,
  ) async {
    KugouInviteShareTarget? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme152(true),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Center(
            child: RepaintBoundary(
              key: uiFixCaptureKey,
              child: SizedBox(
                width: 288,
                child: ColoredBox(
                  color: theme152(true).colorScheme.surface,
                  child: KugouFriendInviteActions(
                    active: null,
                    onSelect: (target) => selected = target,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final apps = find.descendant(
      of: find.byType(KugouFriendInviteActions),
      matching: find.byType(Image),
    );
    expect(apps, findsNWidgets(3));
    final top = tester.getTopLeft(apps.first).dy;
    expect(tester.getTopLeft(apps.last).dy, top);
    await captureUiFix(tester, '280-invite-actions');
    await tester.tap(find.text('微信朋友圈'));
    expect(selected, KugouInviteShareTarget.timeline);
    expect(tester.takeException(), isNull);
  });

  test('invitation recent-listening label follows the member flag', () async {
    final api = _api((request) async {
      expect(request.url.path, '/genting/v4/member/friends');
      expect(request.method, 'POST');
      return _ok({
        'total': 3,
        'members': [
          {'userid': 54321, 'nickname': '一起听过', 'userType': 1},
          {
            'userid': 54322,
            'nickname': '另一个好友',
            'userType': 2,
            'descri': '已有说明',
          },
          {'userid': 54323, 'nickname': '没有历史标记', 'relation': 3},
        ],
      });
    });
    final contacts = await KugouSocialRepository(
      api,
    ).contacts(_account, KugouContacts.invitations);
    expect(contacts.total, 3);
    expect(contacts.contacts.map((user) => user.id), [
      '54321',
      '54322',
      '54323',
    ]);
    expect(contacts.contacts.map((user) => user.subtitle), [
      '最近一起听过',
      '已有说明',
      '',
    ]);
  });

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

  test('history uses the server end marker for a short or full page', () async {
    final api = _api((request) async {
      final page = request.url.queryParameters['page'];
      final isLast = page == '3';
      return _ok({
        'isEnd': isLast,
        'list': [
          for (var i = 0; i < (isLast ? 20 : 1); i++)
            {'toUserId': 54321, 'roomId': 100 + i},
        ],
      });
    });
    final repository = KugouFriendListenRepository(api, _account);
    final short = await repository.history(2);
    expect(short.recent, hasLength(1));
    expect(short.nextPage, isTrue);
    final full = await repository.history(3);
    expect(full.recent, hasLength(20));
    expect(full.nextPage, isFalse);
  });
}
