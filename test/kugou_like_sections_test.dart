import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/data/kugou_message_center_store.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/notification_sources.dart';

const owner = PlatformSession(userId: '12345', token: 'fixture');

Map<String, dynamic> socialMessage(String id, Object operation) => {
  'tag': 'star',
  'msgid': id,
  'uid': '67890',
  'addtime': 1796560000,
  'message': {
    'msgtype': 504,
    'opt_type': operation,
    'bztype': 'music',
    'comment_id': '9988',
    'alert': '本地合成通知',
  },
};

void main() {
  test(
    'system messages and invitations have independent unread entries',
    () async {
      final store = KugouMessageCenterStore(
        owner: owner,
        isCurrent: () => true,
        cacheFile: () async => null,
        pull: (_) async => throw StateError('No network'),
      );
      addTearDown(store.dispose);
      final system = <String, dynamic>{
        'tag': 'youth_official',
        'msgid': '12',
        'message': {'msgtype': 11, 'title': '酷狗听歌报告'},
      };
      final chat = <String, dynamic>{
        'tag': 'chat:12345_67890',
        'msgid': '13',
        'uid': '67890',
        'message': {'msgtype': 1, 'content': '私信'},
      };
      final invitation = <String, dynamic>{
        ...chat,
        'msgid': '14',
        'message': {
          'msgtype': 273,
          'title': '一起听邀请',
          'jump': {'room_id': '42', 'uid': '67890'},
        },
      };
      await store.mergeReceived([system, chat, invitation]);
      expect(store.sectionMessages('system').single['msgid'], '12');
      expect(store.sectionMessages('private').single['msgid'], '13');
      expect(store.sectionMessages('invites').single['msgid'], '14');
      expect(store.sectionUnread('system'), 1);
      expect(store.sectionUnread('invites'), 1);
      final conversation = store.conversations.singleWhere(
        (row) => row.tag.startsWith('chat:'),
      );
      expect(store.unread(conversation), 2);
      await store.markSectionOpened('invites');
      expect(store.sectionUnread('invites'), 0);
      expect(store.unread(conversation), 2);
      expect(store.sectionUnread('system'), 1);
      await store.markSectionOpened('system');
      expect(store.sectionUnread('system'), 0);
      expect(store.sectionMessages('system'), hasLength(1));
    },
  );

  test('504 likes remain likes when a target comment_id is present', () {
    final row = socialMessage('11', 2);
    expect(kugouMessageSection(row), 'likes');
    final event = parseKugouNoticePoll(
      {
        'status': 1,
        'list': [row],
      },
      MusicPlatform.kugou,
      ownerId: owner.userId,
    ).events.single;
    expect(event.target?.section, 'likes');
    expect(kugouMessageSection(socialMessage('12', '1')), 'comments');
    expect(kugouMessageSection(socialMessage('13', '99')), isEmpty);
  });

  test(
    'likes leave the root feed, retain unread, and survive opening their section',
    () async {
      final store = KugouMessageCenterStore(
        owner: owner,
        isCurrent: () => true,
        cacheFile: () async => null,
        pull: (_) async => throw StateError('No network'),
      );
      addTearDown(store.dispose);
      final like = socialMessage('11', 2);
      final system = <String, dynamic>{
        'tag': 'youth_official',
        'msgid': '12',
        'uid': '99999',
        'message': {'msgtype': 11, 'title': '平台消息', 'content': '测试'},
      };
      await store.mergeReceived([like, system]);
      await store.mergeReceived([like]);
      expect(store.conversationsOutside('likes').single.tag, 'youth_official');
      expect(store.sectionMessages('likes').single['msgid'], '11');
      expect(store.sectionUnread('likes'), 1);
      await store.markSectionOpened('likes');
      expect(store.sectionUnread('likes'), 0);
      expect(store.sectionMessages('likes'), hasLength(1));
      expect(store.conversationsOutside('likes'), hasLength(1));
    },
  );
}
