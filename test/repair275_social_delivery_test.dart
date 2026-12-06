import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_social_pages.dart';
import 'package:mesting_music/features/notifications/notification_target.dart';

import 'support/release_152_qa.dart';
import 'support/ui_fix_capture.dart';

const owner = PlatformSession(userId: '12345', token: 'fixture-only');

http.Response response(Map<String, Object?> data) => http.Response(
  jsonEncode({'status': 1, 'data': data}),
  200,
  headers: {'content-type': 'application/json;charset=utf-8'},
);

KugouSocialApi api(Future<http.Response> Function(http.Request) handler) =>
    KugouSocialApi(
      KugouOfficialApi(
        client: MockClient(handler),
        currentIdentity: () => owner,
        device: () async => {
          'mid': 'fixture',
          'uuid': 'fixture',
          'dfid': 'fixture',
        },
      ),
    );

class EmptyFriends extends KugouSocialRepository {
  EmptyFriends() : super(api((_) async => throw StateError('Unexpected HTTP')));
  int recommendationReads = 0;

  @override
  Future<KugouContactsPage> contacts(
    PlatformSession owner,
    KugouContacts group, {
    int page = 1,
  }) async => const KugouContactsPage([], 0, false);

  @override
  Future<KugouContactsPage> recommendations(
    PlatformSession owner, {
    String afterUserId = '',
  }) async {
    recommendationReads++;
    return const KugouContactsPage(
      [KugouContact(id: '90001', name: '推荐听友')],
      1,
      false,
    );
  }
}

void main() {
  setUpAll(initialize151QA);
  setUpAll(initializeUiFixCapture);

  test(
    'ordinary private text uses the real ChatFragment 201 contract',
    () async {
      var writes = 0;
      final repository = KugouSocialRepository(
        api((request) async {
          writes++;
          expect(request.url.path, '/msg.mobile/v1/chat/send');
          // Independent fixture from ChatFragment -> t00.a0 -> ChatSendProtocol.
          // The general-purpose Uikit 801/mtag envelope is a different sender.
          expect(jsonDecode(request.body), {
            'tuid': 50001,
            'message': {
              'msgtype': 201,
              'alert': '你好 🎵',
              'nickname': '',
              'source': 0,
              'follow_source': 0,
            },
          });
          return response({
            'msgid': '910001',
            'tag': 'chat:12345_50001',
            'addtime': 1794844800,
          });
        }),
      );
      final id = await repository.send(
        owner,
        const NoticeTarget(
          kind: NoticeTargetKind.conversation,
          id: '50001',
          tag: 'chat:12345_50001',
        ),
        '你好 🎵',
      );
      expect(id, '910001');
      expect(
        writes,
        1,
      ); // Text never receives a mutual-follow gate or auto-retry.
    },
  );

  test(
    'a foreign conversation receipt is not a confirmed send or retried',
    () async {
      var writes = 0;
      final repository = KugouSocialRepository(
        api((request) async {
          writes++;
          return response({'msgid': '910001', 'tag': 'chat:12345_90001'});
        }),
      );
      await expectLater(
        repository.send(
          owner,
          const NoticeTarget(
            kind: NoticeTargetKind.conversation,
            id: '50001',
            tag: 'chat:12345_50001',
          ),
          '测试',
        ),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(writes, 1);
    },
  );

  test(
    'friends require confirmed mutual follows, not unilateral rows',
    () async {
      var relationReads = 0;
      final repository = KugouSocialRepository(
        api((request) async {
          if (request.url.path.endsWith('friends_list')) {
            return response({
              'total': 3,
              'lists': [
                {'userid': 50001, 'nickname': '单向关注', 'relation': 1},
                {'userid': 50002, 'nickname': '互关听友', 'relation': 3},
                {'userid': 50003, 'nickname': '需要确认'},
              ],
            });
          }
          expect(request.url.path, '/relationuser/v3/get_rel');
          expect(jsonDecode(request.body)['t_userid'], 50003);
          relationReads++;
          return response({
            'relation': 0,
            'ta_info': {'userid': 50003},
          });
        }),
      );
      final page = await repository.contacts(owner, KugouContacts.friends);
      expect(page.contacts.map((row) => row.id), ['50002']);
      expect(page.total, 1);
      expect(relationReads, 1);
    },
  );

  test(
    'unknown friendship cannot silently become a confirmed empty list',
    () async {
      final repository = KugouSocialRepository(
        api((request) async {
          if (request.url.path.endsWith('friends_list')) {
            return response({
              'total': 1,
              'lists': [
                {'userid': 50003},
              ],
            });
          }
          return response({
            'relation': 3,
            'ta_info': {'userid': 99999},
          });
        }),
      );
      await expectLater(
        repository.contacts(owner, KugouContacts.friends),
        throwsA(isA<KugouOfficialException>()),
      );
    },
  );

  testWidgets(
    'empty friends show the centered illustration without recommendations',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final social = EmptyFriends();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAccountProvider.overrideWithBuild((_, _) => owner),
            kugouSocialRepositoryProvider.overrideWithValue(social),
          ],
        child: MaterialApp(
          theme: theme152(true),
          builder: (_, child) => RepaintBoundary(key: uiFixCaptureKey, child: child!),
          home: const Scaffold(
              body: KugouContactList(
                owner: owner,
                group: KugouContacts.friends,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('互相关注即可成为好友'), findsOneWidget);
      expect(find.text('为你推荐更多好友'), findsNothing);
      expect(find.text('推荐听友'), findsNothing);
      expect(social.recommendationReads, 0);
      final illustration = find.byType(Image);
      final caption = find.text('互相关注即可成为好友');
      final contentCenter = tester
          .getRect(illustration)
          .expandToInclude(tester.getRect(caption))
          .center;
      expect(contentCenter.dx, closeTo(195, 1));
      expect(contentCenter.dy, closeTo(422, 1));
    await captureUiFix(tester, '138-friends-empty');
      await tester.pumpWidget(const SizedBox());
    },
  );
}
