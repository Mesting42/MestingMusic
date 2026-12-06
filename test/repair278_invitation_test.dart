import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/notification_sources.dart';
import 'package:mesting_music/features/notifications/notification_target.dart';

Map<String, dynamic> _invitation(String id) => {
  'tag': 'gentingsys',
  'msgid': id,
  'msgtype': 0,
  'addtime': 1700000000,
  // The transport and actual content types can be separate fields. JSON text
  // is the form read by the shipped FollowListen system-message receiver.
  'message': jsonEncode({
    'msgtype': 3011,
    'live_mode': 1,
    'roomid': 42,
    'eid': 'room-event',
    'invitor': 54321,
    'invitor_name': '测试听友',
    'invitor_img': 'https://imge.kugou.com/test-avatar.jpg',
    'songname': '测试邀请歌曲',
    'singername': '测试歌手',
    'sizable_cover': 'https://imge.kugou.com/{size}/test-cover.jpg',
  }),
};

void main() {
  test('nested invitation content survives an unrelated envelope type', () {
    final row = _invitation('10');
    final target = kugouInvitationTarget(row);
    expect(target?.kind, NoticeTargetKind.togetherInvitation);
    expect(target?.id, '54321');
    final invitation = KugouFriendInvitation.decode(row);
    expect(invitation?.roomId, 42);
    expect(invitation?.eventId, 'room-event');
    expect(
      invitation?.inviter.avatar,
      'https://imge.kugou.com/test-avatar.jpg',
    );
    expect(invitation?.song, '测试邀请歌曲');
    expect(invitation?.artist, '测试歌手');
    expect(invitation?.cover, 'https://imge.kugou.com/400/test-cover.jpg');
    final live = parseKugouNoticePoll(
      {
        'status': 1,
        's': 'next',
        'list': [row],
      },
      MusicPlatform.kugou,
      ownerId: '12345',
    );
    expect(live.events.single.target?.roomId, '42');
  });

  test(
    'history and live copies deduplicate while a later re-invite survives',
    () {
      final first = _invitation('10');
      final history = {...first}..remove('tag');
      final feed = parseKugouInvitationFeed({
        'list': [first, history, _invitation('11')],
      }, '12345');
      expect(feed.events.map((event) => event.id).toSet(), {
        'together:42:room-event:10',
        'together:42:room-event:11',
      });
    },
  );

  test('unrelated system/chat tags and non-pair messages cannot invite', () {
    final foreign = {..._invitation('10'), 'tag': 'chat:12345_54321'};
    expect(kugouInvitationTarget(foreign), isNull);
    expect(
      parseKugouInvitationFeed({
        'list': [foreign],
      }, '12345').events,
      isEmpty,
    );
    final otherMode = {
      ..._invitation('11'),
      'message': {
        'msgtype': 3011,
        'live_mode': 2,
        'roomid': 42,
        'eid': 'room-event',
        'invitor': 54321,
      },
    };
    expect(kugouInvitationTarget(otherMode), isNull);
    expect(
      parseKugouInvitationFeed({
        'list': [_invitation('12')],
      }, '54321').events,
      isEmpty,
    );
  });
}
