import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/data/kugou_message_center_store.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_social_pages.dart';
import 'package:mesting_music/features/notifications/kugou_conversation_history.dart';
import 'package:mesting_music/features/notifications/notification_models.dart';

import 'support/release_152_qa.dart';
import 'support/ui_fix_capture.dart';

const _owner = PlatformSession(userId: '12345', token: 'local-fixture-only');
const _tag = 'chat:12345_50001';
const _system = '___SYS:LEVEL___';

Map<String, dynamic> _message(int id, String tag, String name, String body) => {
  'msgid': '$id',
  'tag': tag,
  'uid': tag == _tag ? '50001' : '1',
  'addtime': DateTime(2026, 11, 16, 16, id % 60).millisecondsSinceEpoch ~/ 1000,
  'message': {'msgtype': 201, 'nickname': name, 'alert': body},
};

KugouConversationHistoryPage _page(String cursor, {bool end = true}) =>
    KugouConversationHistoryPage(
      cursor: cursor,
      syncToken: '',
      isEnd: end,
      messages: [
        _message(100, _system, '升级提醒', '解锁新的听歌等级'),
        _message(120, _system, '升级提醒', '新的等级已经点亮'),
        {..._message(160, _tag, '测试听友', '晚上一起听歌'), 'unread_count': 2},
      ],
    );

class _Social extends KugouSocialRepository {
  _Social()
    : super(
        KugouSocialApi(
          KugouOfficialApi(
            client: MockClient(
              (_) async => throw StateError('Unexpected network'),
            ),
            currentIdentity: () => _owner,
            device: () async => const {
              'mid': 'mid',
              'uuid': 'uuid',
              'dfid': 'dfid',
            },
          ),
        ),
      );

  @override
  Future<List<MusicNotice>> savedMessages(PlatformSession owner) async => [];
  @override
  Future<NoticeFeed> offlineMessageFeed(PlatformSession owner) async =>
      const NoticeFeed('messages', []);
  @override
  Future<NoticeFeed> messages(PlatformSession owner, String cursor) async =>
      const NoticeFeed('messages', [], cursor: 'live');
  @override
  Future<List<Map<String, dynamic>>> conversationHistory(
    PlatformSession owner,
    String tag, {
    String before = '',
  }) async {
    expect(tag, _system);
    return [];
  }
}

void main() {
  test(
    'version-one history replays once without losing saved rows or reads',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'kugou-history-migration-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/history.json');
      await file.writeAsString(
        jsonEncode({
          'version': 1,
          'owner': _owner.ownerId,
          'cursor': 'already-advanced',
          'hasMore': false,
          'read': {_tag: '160'},
          'messages': [
            _message(100, _system, '系统消息', '旧通知'),
            'malformed historical row',
            _message(160, _tag, '测试听友', '最近的消息'),
          ],
        }),
      );
      final store = KugouMessageCenterStore(
        owner: _owner,
        isCurrent: () => true,
        cacheFile: () async => file,
        pull: (cursor) async {
          expect(cursor, isEmpty);
          return KugouConversationHistoryRepository.parsePage({
            'status': 1,
            's': 'restored',
            'is_end': 1,
            'list': [
              {
                ..._message(140, _tag, '测试听友', '恢复的旧消息'),
                'platform': 'windows',
                'tag': 'CHAT:50001_12345',
              },
              {
                ..._message(141, _tag, '测试听友', '本机发出的消息'),
                'platform': 'ios',
                'tag': '___CHAT:FANS___',
                'uid': _owner.userId,
                'to_uid': '50001',
              },
              {
                ..._message(140, _system, '系统消息', '独立的消息 ID'),
                'platform': 'android',
              },
            ],
          }, _owner.userId);
        },
      );
      addTearDown(store.dispose);
      await store.synchronize();
      final peer = store.conversations.where((row) => row.isPrivate).single;
      expect(peer.preview, '最近的消息');
      expect(
        store.messages(_tag).map((row) => row['msgid']),
        unorderedEquals(['140', '141', '160']),
      );
      expect(store.messages(_system), hasLength(2));
      expect(store.unread(peer), 0);
      final persisted = jsonDecode(await file.readAsString()) as Map;
      expect(persisted['version'], 2);
      expect(persisted['cursor'], 'restored');
    },
  );

  test(
    'new inbound messages update the summary and local unread watermark',
    () async {
      final store = KugouMessageCenterStore(
        owner: _owner,
        isCurrent: () => true,
        cacheFile: () async => null,
        pull: (_) async => _page('first'),
      );
      addTearDown(store.dispose);
      await store.synchronize();
      final initial = store.conversations.firstWhere((row) => row.tag == _tag);
      expect(store.unreadTotal, 2);
      await store.markOpened(initial);
      expect(store.unreadTotal, 0);

      final inbound = _message(161, _tag, '测试听友', '刚收到的消息');
      await store.mergeReceived([inbound]);
      await store.mergeReceived([inbound]);
      final latest = store.conversations.firstWhere((row) => row.tag == _tag);
      expect(latest.preview, '刚收到的消息');
      expect(store.unread(latest), 1);
      expect(store.unreadTotal, 1);
      await store.markOpened(latest);
      expect(store.unread(latest), 0);
      expect(store.unreadTotal, 0);
    },
  );
  test(
    'verified sender metadata preserves its tag and read watermark',
    () async {
      final store = KugouMessageCenterStore(
        owner: _owner,
        isCurrent: () => true,
        cacheFile: () async => null,
        pull: (_) async => _page('first'),
      );
      addTearDown(store.dispose);
      await store.synchronize();
      final row = store.conversations.firstWhere((row) => row.tag == _tag);
      await store.confirmSender(
        row,
        const KugouContact(id: '999', name: '其他人'),
      );
      expect(
        store.conversations.firstWhere((e) => e.tag == _tag).title,
        '测试听友',
      );
      await store.confirmSender(
        row,
        const KugouContact(id: '50001', name: '真实发送方'),
      );
      expect(
        store.conversations.firstWhere((e) => e.tag == _tag).title,
        '真实发送方',
      );
      expect(store.unreadTotal, 2);
      await store.markOpened(row);
      expect(store.unreadTotal, 0);
    },
  );
  setUpAll(initialize151QA);
  setUpAll(initializeUiFixCapture);

  test(
    'persisted cursor and message receipts survive restart and a failed page',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'mesting-history-test-',
      );
      final file = File('${temp.path}/history.json');
      addTearDown(() async {
        if (await file.exists()) await file.delete();
        await temp.delete();
      });
      final first = KugouMessageCenterStore(
        owner: _owner,
        isCurrent: () => true,
        cacheFile: () async => file,
        pull: (cursor) async {
          if (cursor.isEmpty) return _page('committed-page', end: false);
          throw const KugouOfficialException('测试分页读取错误');
        },
      );
      await first.synchronize();
      expect(first.error, '测试分页读取错误');
      expect(first.cursor, 'committed-page');
      expect(first.conversations.length, 2);
      expect(first.unread(first.conversations.first), 2);
      await first.markOpened(first.conversations.first);
      await first.recordConfirmed(
        tag: _tag,
        id: '161',
        payload: {'msgtype': 201, 'alert': '这条有真实回执', 'nickname': '自己'},
        peerName: '测试听友',
        time: DateTime(2026, 11, 16, 16, 41),
      );
      first.dispose();

      final second = KugouMessageCenterStore(
        owner: _owner,
        isCurrent: () => true,
        cacheFile: () async => file,
        pull: (cursor) async {
          expect(cursor, 'committed-page');
          return _page('resumed-page');
        },
      );
      addTearDown(second.dispose);
      await second.synchronize();
      expect(second.cursor, 'resumed-page');
      expect(second.messages(_tag).length, 2);
      expect(second.conversations.first.title, '测试听友');
      expect(second.conversations.first.preview, '这条有真实回执');
      expect(second.unread(second.conversations.first), 0);
      expect(await file.readAsString(), isNot(contains(_owner.token)));
    },
  );

  testWidgets(
    'message center shows both private and system history and opens the thread',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = KugouMessageCenterStore(
        owner: _owner,
        isCurrent: () => true,
        // File recovery runs in the separate restart test above.
        cacheFile: () async => null,
        pull: (cursor) async => _page('initial-page'),
      );
      addTearDown(store.dispose);
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            platformAccountProvider.overrideWithBuild((_, _) => _owner),
            kugouSocialRepositoryProvider.overrideWithValue(_Social()),
            kugouMessageCenterStoreProvider(
              _owner.ownerId,
            ).overrideWithValue(store),
          ],
          child: MaterialApp(
            theme: theme152(true),
            builder: (context, child) =>
                RepaintBoundary(key: uiFixCaptureKey, child: child!),
            home: const KugouMessageCenter(_owner),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('测试听友'), findsOneWidget);
      expect(find.text('晚上一起听歌'), findsOneWidget);
      expect(find.text('升级提醒'), findsOneWidget);
      expect(find.text('新的等级已经点亮'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      await captureUiFix(tester, '137-message-history');
      await tester.tap(find.text('升级提醒'));
      await tester.pumpAndSettle();
      expect(find.text('解锁新的听歌等级'), findsOneWidget);
      expect(find.text('新的等级已经点亮'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
