import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/together_controller.dart';
import 'package:mesting_music/features/music_platform/data/kugou_message_center_store.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_chat_content.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_composer.dart';
import 'package:mesting_music/features/notifications/kugou_conversation_history.dart';
import 'package:mesting_music/features/notifications/kugou_notice_history.dart';
import 'support/release_152_qa.dart';

const owner = PlatformSession(userId: '100', token: 'synthetic-only');
const room = KugouFriendRoom(
  id: 42,
  eventId: 'fixture',
  ownerId: '100',
  listVersion: '',
);
Map<String, dynamic> row(String id, {String sender = '200'}) => {
  'msgid': id,
  'uid': sender,
  'tag': 'chat:100_200',
  'addtime': 1794900000,
  'message': {'msgtype': 201, 'alert': '测试消息'},
};

class RoomRepository extends KugouFriendListenRepository {
  RoomRepository()
    : super(
        KugouSocialApi(
          KugouOfficialApi(
            client: MockClient(
              (_) async => throw StateError('Unexpected network'),
            ),
            currentIdentity: () => owner,
            device: () async => const {
              'mid': 'fixture',
              'uuid': 'fixture',
              'dfid': 'fixture',
            },
          ),
        ),
        owner,
      );
  List<KugouNoticeChatMessage> rows = [];
  @override
  Future<List<KugouNoticeChatMessage>> chat(KugouFriendRoom room) async => rows;
}

class Playback implements TogetherPlayback {
  @override
  Stream<String> get commands => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initialize151QA);

  test(
    'a realtime row remains unread when startup sync inserted it first',
    () async {
      final message = row('10');
      final store = KugouMessageCenterStore(
        owner: owner,
        isCurrent: () => true,
        cacheFile: () async => null,
        pull: (_) async => KugouConversationHistoryPage(
          cursor: 'cursor',
          syncToken: '',
          isEnd: true,
          messages: [message],
        ),
      );
      addTearDown(store.dispose);
      await store.synchronize();
      expect(store.unreadTotal, 0);
      await store.mergeReceived([message]);
      expect(store.unreadTotal, 1);
      await store.mergeReceived([message]);
      expect(store.unreadTotal, 1);
      await store.markViewed('chat:100_200', '10');
      await store.mergeReceived([message]);
      expect(store.unreadTotal, 0);
      await store.mergeReceived([row('11', sender: '100')]);
      expect(store.unreadTotal, 0);
      await store.mergeReceived([row('12')]);
      expect(store.unreadTotal, 1);
    },
  );

  test(
    'room unread counts incoming content while the chat sheet is closed',
    () async {
      final repository = RoomRepository();
      final controller = KugouFriendListenController(
        repository,
        Playback(),
        hasPublicRoom: () => false,
      )..room = room;
      addTearDown(controller.dispose);
      repository.rows = [
        const KugouNoticeChatMessage(
          id: '1',
          sender: '200',
          text: '你好',
          time: 1,
        ),
        const KugouNoticeChatMessage(
          id: '2',
          sender: '100',
          text: '自己',
          time: 2,
        ),
        KugouFriendChatMessage(
          const KugouNoticeChatMessage(
            id: '3',
            sender: '200',
            text: '系统提示',
            time: 3,
          ),
          text: '系统提示',
          nickname: '',
          avatar: '',
          system: true,
        ),
      ];
      await controller.refreshChat();
      await controller.refreshChat();
      expect(controller.unreadChatCount, 1);
      controller.setChatVisible(true);
      expect(controller.unreadChatCount, 0);
      await Future<void>.delayed(Duration.zero);
      repository.rows.add(
        const KugouNoticeChatMessage(
          id: '4',
          sender: '200',
          text: '正在阅读',
          time: 4,
        ),
      );
      await controller.refreshChat();
      expect(controller.unreadChatCount, 0);
      controller.setChatVisible(false);
      repository.rows.add(
        const KugouNoticeChatMessage(
          id: '5',
          sender: '200',
          text: '新消息',
          time: 5,
        ),
      );
      await controller.refreshChat();
      expect(controller.unreadChatCount, 1);
    },
  );

  testWidgets(
    'all shipped expressions are paged and insert official text tokens',
    (tester) async {
      final input = TextEditingController(text: '前后')
        ..selection = const TextSelection.collapsed(offset: 1);
      addTearDown(input.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: KugouChatComposer(
                controller: input,
                sending: false,
                onSend: () {},
                hintText: '私信',
                keyboardVisible: false,
                onImage: () {},
                onSong: () {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('表情'));
      await tester.pumpAndSettle();
      expect(KugouChatContent.emojiNames, hasLength(97));
      expect(find.text('1 / 4'), findsNothing);
      expect(find.byKey(const ValueKey('kugou-emoji-page-0')), findsOneWidget);
      final name = KugouChatContent.emojiNames.first;
      await tester.tap(find.byTooltip(name).first);
      await tester.pump();
      expect(input.text, '前[/$name]后');
      final pages = find.byType(PageView);
      for (var i = 0; i < 4; i++) {
        await tester.drag(pages, const Offset(-700, 0));
        await tester.pumpAndSettle();
      }
      expect(find.byTooltip(KugouChatContent.emojiNames.last), findsWidgets);
      await tester.tap(find.byTooltip('更多消息'));
      await tester.pumpAndSettle();
      expect(find.text('图片'), findsOneWidget);
      expect(find.text('分享歌曲'), findsOneWidget);
      expect(find.text('K歌作品'), findsNothing);
      await tester.tap(find.byTooltip('表情'));
      await tester.pumpAndSettle();
      final last = KugouChatContent.emojiNames.last;
      for (
        var page = 0;
        page < 5 && find.byTooltip(last).hitTestable().evaluate().isEmpty;
        page++
      ) {
        await tester.drag(find.byType(PageView), const Offset(-700, 0));
        await tester.pumpAndSettle();
      }
      expect(find.byTooltip(last).hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip(last).hitTestable());
      expect(input.text, contains('[/$last]'));
    },
  );
}
