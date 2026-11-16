import '../../shared/models/track.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/data/kugou_social_api.dart';
import '../music_platform/data/kugou_social_repository.dart';
import '../music_platform/domain/platform_session.dart';
import '../notifications/kugou_notice_history.dart';
import '../notifications/notification_models.dart';
import '../notifications/notification_sources.dart';
import '../notifications/notification_target.dart';
import 'together_models.dart';

class KugouFriendRoom {
  const KugouFriendRoom({
    required this.id,
    required this.eventId,
    required this.ownerId,
    required this.listVersion,
  });

  final int id;
  final String eventId, ownerId, listVersion;
}

class KugouFriendInvitation {
  const KugouFriendInvitation(
    this.inviter,
    this.roomId,
    this.eventId,
    this.song,
  );
  final KugouContact inviter;
  final int roomId;
  final String eventId, song;

  /// The Android client reads 3011 from the gentingsys tag. Other system
  /// messages must never be interpreted as an invitation or played.
  static KugouFriendInvitation? decode(Map<String, dynamic> row) {
    final message = noticeMap(row['message']);
    if ('${row['msgtype'] ?? message['msgtype']}' != '3011' ||
        '${message['live_mode']}' != '1') {
      return null;
    }
    final room = int.tryParse('${message['roomid']}');
    final eid = noticeText(message['eid']);
    final contact = KugouContact.fromJson({
      'userid': message['invitor'],
      'nickname': message['invitor_name'],
      'img': message['invitor_img'],
      'gender': message['invitor_gender'],
    });
    if (room == null || room <= 0 || contact == null || eid.isEmpty) {
      return null;
    }
    return KugouFriendInvitation(
      contact,
      room,
      eid,
      noticeText(message['songname']),
    );
  }
}

class KugouFriendListenRecord {
  const KugouFriendListenRecord({
    required this.peer,
    required this.roomId,
    required this.seconds,
    required this.songs,
    this.meetTime,
  });
  final KugouContact peer;
  final String roomId;
  final int seconds, songs;
  final DateTime? meetTime;

  static KugouFriendListenRecord? decode(Map<String, dynamic> row) {
    final peer = KugouContact.fromJson({
      'userid': row['toUserId'],
      'nickname': row['toNickName'],
      'pic': row['toUserLogo'],
      'gender': row['toUserGender'],
    });
    if (peer == null) return null;
    final at = int.tryParse('${row['meetTime']}');
    return KugouFriendListenRecord(
      peer: peer,
      roomId: NoticeTarget.identifier(row['roomId']),
      seconds: int.tryParse('${row['duration']}') ?? 0,
      songs: int.tryParse('${row['songCount']}') ?? 0,
      meetTime: at == null || at <= 0 || at > 4102444800
          ? null
          : DateTime.fromMillisecondsSinceEpoch(at * 1000),
    );
  }
}

class KugouFriendListenHistory {
  const KugouFriendListenHistory(this.recent, this.frequent, this.nextPage);
  final List<KugouFriendListenRecord> recent;
  final KugouFriendListenRecord? frequent;
  final bool nextPage;
}

/// Kugou's pair-listening transport uses the official genting/v4 contract.
/// It has no shared state with the existing public-room SDK endpoints.
class KugouFriendListenRepository {
  const KugouFriendListenRepository(this.api, this.owner);
  final KugouSocialApi api;
  final PlatformSession owner;

  static final historyUri = Uri.https(
    'activity.kugou.com',
    '/vite/v-8c800466/history.html',
    {'view_screen': 'almost', 'isHideTitleBar': '1'},
  );

  static Uri reportUri({required String peerId, String roomId = ''}) =>
      Uri.https('activity.kugou.com', '/vite/v-8c800466/singleReport.html', {
        'view_screen': 'almost',
        'isHideTitleBar': '1',
        'onlyType': roomId.isEmpty ? 'user' : 'one',
        'touserid': peerId,
        if (roomId.isNotEmpty) 'roomid': roomId,
      });

  Future<Map<String, dynamic>> _post(
    KugouSocialRoute route,
    Map<String, Object?> fields,
  ) async => noticeMap(await api.listen(route, owner, fields: fields));

  Future<KugouFriendRoom> create(
    TogetherSong song,
    Duration position,
    bool playing, {
    List<TogetherSong> following = const [],
  }) async {
    final mix = int.tryParse(song.mixId);
    if (mix == null || mix <= 0) {
      throw const KugouOfficialException('当前歌曲缺少酷狗录音编号');
    }
    final data = await _post(KugouSocialRoute.createRoom, {
      'sendall': 0,
      'subver': 0,
      'supports': 2,
      'name': '',
      'live_mode': 1,
      'room_type': 1,
      'source': 0,
      'source_details': const {},
      'progress_info': {
        'hash': song.hash,
        'album_audio_id': mix,
        'progress': position.inSeconds,
        'play_mode': 1,
        'pause': playing ? 1 : 2,
        'song_list_name': '播放队列',
      },
      'audios': [
        for (final track in [song, ...following])
          if (int.tryParse(track.mixId) case final id? when id > 0)
            {
              'hash': track.hash.toLowerCase(),
              'audio_id': id,
              'source': 0,
              'extend': const {},
            },
      ],
    });
    final id = int.tryParse('${data['roomid']}');
    final eid = noticeText(data['eid']);
    if (id == null || id <= 0 || eid.isEmpty) {
      throw const KugouOfficialException('酷狗未确认双人会话已创建');
    }
    return KugouFriendRoom(
      id: id,
      eventId: eid,
      ownerId: owner.userId,
      listVersion: noticeText(data['list_version']),
    );
  }

  Future<KugouFriendRoom> join(KugouFriendInvitation invitation) async {
    final id = invitation.roomId;
    final data = await _post(KugouSocialRoute.roomStatus, {
      'roomid': id,
      'req': 1,
    });
    final host = NoticeTarget.identifier(data['creator']);
    final eid = noticeText(data['eid']);
    if (host.isEmpty ||
        eid != invitation.eventId ||
        '${data['status']}' != '1' ||
        '${data['room_type'] ?? data['live_mode']}' != '1') {
      throw const KugouOfficialException('该邀请已失效或无法加入');
    }
    await _post(KugouSocialRoute.enterRoom, {
      'roomid': id,
      'creator': int.parse(host),
      'enter_frm': 1,
      'supports': 2,
    });
    return KugouFriendRoom(
      id: id,
      eventId: eid,
      ownerId: host,
      listVersion: '',
    );
  }

  Future<List<KugouFriendInvitation>> invitations() async {
    api.check(owner);
    final payload = await readKugouNoticeHistoryPayload(
      NoticeAccount(owner),
      const NoticeTarget(
        kind: NoticeTargetKind.conversation,
        tag: 'gentingsys',
      ),
    );
    api.check(owner);
    final seenRooms = <int>{};
    return [
      for (final row in noticeRows(payload['list']))
        if (KugouFriendInvitation.decode(row) case final invite?)
          if (invite.inviter.id != owner.userId && seenRooms.add(invite.roomId))
            invite,
    ];
  }

  Future<({bool? open, int? heartbeatSeconds})> status(
    KugouFriendRoom room,
  ) async {
    final data = await _post(KugouSocialRoute.roomStatus, {
      'roomid': room.id,
      'req': 1,
    });
    final state = int.tryParse('${data['status']}');
    final interval = int.tryParse('${data['hbt_intval']}');
    return (
      open: state == null ? null : state == 1,
      heartbeatSeconds: interval,
    );
  }

  Future<int?> heartbeat(KugouFriendRoom room) async {
    final data = await _post(KugouSocialRoute.roomHeartbeat, {
      'roomid': room.id,
      'eid': room.eventId,
      'event': 1,
    });
    return int.tryParse('${data['dress_id']}');
  }

  Future<bool> invite(KugouFriendRoom room, String to) async {
    final id = NoticeTarget.identifier(to);
    if (id.isEmpty || id == owner.userId) return false;
    final result = await _post(KugouSocialRoute.invite, {
      'roomid': room.id,
      'invite_ids': id,
    });
    return (int.tryParse('${result['cnt']}') ?? 0) > 0;
  }

  Future<List<KugouContact>> members(KugouFriendRoom room) async {
    final data = await _post(KugouSocialRoute.roomMembers, {
      'roomid': room.id,
      'req': 1,
    });
    if (data['members'] is! List) {
      throw const KugouOfficialException('酷狗未返回一起听成员名单');
    }
    return [
      for (final row in noticeRows(data['members']))
        ?KugouContact.fromJson(row),
    ];
  }

  Future<List<KugouNoticeChatMessage>> chat(KugouFriendRoom room) async {
    api.check(owner);
    final rows = await readKugouNoticeHistory(
      NoticeAccount(owner),
      NoticeTarget(
        kind: NoticeTargetKind.conversation,
        tag: 'genting:${room.id}',
      ),
    );
    api.check(owner);
    return rows.where((row) => row.type == 801).toList(growable: false);
  }

  Future<Uri> share(KugouFriendRoom room) async {
    final data = await _post(KugouSocialRoute.roomCode, {'roomid': room.id});
    // In the shipped share presenter, snapshot is the public invitation
    // webpage passed to WeChat/QQ. It isn't an artwork URL or a login token.
    final url = Uri.tryParse('${data['snapshot'] ?? ''}');
    if (url == null ||
        !const {'http', 'https'}.contains(url.scheme) ||
        (url.host != 'kugou.com' && !url.host.endsWith('.kugou.com')) ||
        url.userInfo.isNotEmpty ||
        url.queryParameters.keys.any(
          (key) => const {
            'token',
            'clienttoken',
            'vip_token',
            'authorization',
          }.contains(key.toLowerCase()),
        )) {
      throw const KugouOfficialException('酷狗未返回可分享的邀请链接');
    }
    return url;
  }

  Future<void> leave(KugouFriendRoom room) async {
    if (room.ownerId == owner.userId) {
      await _post(KugouSocialRoute.closeRoom, {
        'roomid': room.id,
        'eid': room.eventId,
      });
    } else {
      await _post(KugouSocialRoute.quitRoom, {'roomid': room.id});
    }
  }

  Future<void> dress(KugouFriendRoom room, int id) async {
    await _post(KugouSocialRoute.atmosphere, {
      'roomid': room.id,
      'dress_id': id,
    });
  }

  Future<KugouNoticeRoomText> send(KugouFriendRoom room, String text) async {
    final message = text.trim();
    if (message.isEmpty || message.runes.length > 500) {
      throw const KugouOfficialException('请检查要发送的消息');
    }
    final data = await _post(KugouSocialRoute.roomMessage, {
      'roomid': room.id,
      'eid': room.eventId,
      'message': {
        'msgtype': 801,
        'alert': message,
        'nickname': owner.nickname,
        'imgUrl': owner.avatarUrl,
        'sysMsg': false,
      },
    });
    final id = NoticeTarget.identifier(data['msgid']);
    if (id.isEmpty) {
      throw const KugouOfficialException('酷狗未返回消息回执');
    }
    return KugouNoticeRoomText(id, owner.userId, owner.nickname, message);
  }

  Future<Map<String, dynamic>> snapshot(KugouFriendRoom room) =>
      _post(KugouSocialRoute.playerSnapshot, {'roomid': room.id, 'frm': 2});

  Future<void> setPosition(KugouFriendRoom room, Duration position) async {
    await _post(KugouSocialRoute.playerAction, {
      'roomid': room.id,
      'action': 2,
      'progress': position.inSeconds,
    });
  }

  Future<void> setPlaying(KugouFriendRoom room, bool playing) async {
    await _post(KugouSocialRoute.playerAction, {
      'roomid': room.id,
      'action': 3,
      'pause': playing ? 1 : 2,
    });
  }

  Future<void> select(KugouFriendRoom room, Track track, String version) async {
    final song = TogetherSong.fromTrack(track);
    final mix = int.tryParse(song?.mixId ?? '');
    if (song == null || mix == null || mix <= 0) {
      throw const KugouOfficialException('当前歌曲缺少酷狗录音信息');
    }
    await _post(KugouSocialRoute.switchSong, {
      'roomid': room.id,
      'act_type': 1,
      'is_auto': 0,
      'list_version': version,
      'audio': {'hash': song.hash.toLowerCase(), 'audio_id': mix},
    });
  }

  Future<void> next(KugouFriendRoom room, String version) async {
    await _post(KugouSocialRoute.switchSong, {
      'roomid': room.id,
      'act_type': 1,
      'is_auto': 0,
      'list_version': version,
    });
  }

  Future<Map<String, dynamic>> report(String peerId, String roomId) async {
    if (NoticeTarget.identifier(peerId).isEmpty ||
        (roomId.isNotEmpty && NoticeTarget.identifier(roomId).isEmpty)) {
      throw const KugouOfficialException('无法读取这个一起听报告');
    }
    final data = noticeMap(
      await api.history(
        roomId.isEmpty
            ? KugouSocialRoute.partnerReport
            : KugouSocialRoute.sessionReport,
        owner,
        {
          'touserid': peerId,
          if (roomId.isNotEmpty) ...{'roomid': roomId, 'limit': '3'},
        },
      ),
    );
    if (data[roomId.isEmpty ? 'totalDuration' : 'duration'] == null) {
      throw const KugouOfficialException('酷狗尚未生成这份听歌报告');
    }
    return data;
  }

  Future<KugouFriendListenHistory> history(int page) async {
    // A secondary ranking failure doesn't hide the user's dated records.
    final raw = await Future.wait([
      api.history(KugouSocialRoute.history, owner, {
        'page': '$page',
        'pageSize': '20',
      }),
      if (page == 1)
        api
            .history(KugouSocialRoute.frequent, owner, {'top': '1'})
            .onError((_, _) => null),
    ]);
    api.check(owner);
    final recent = noticeMap(raw.first)['list'];
    if (recent is! List) {
      throw const KugouOfficialException('酷狗未返回历史记录');
    }
    final rows = noticeRows(recent);
    final popular = page == 1
        ? noticeRows(raw.last)
        : const <Map<String, dynamic>>[];
    return KugouFriendListenHistory(
      [for (final row in rows) ?KugouFriendListenRecord.decode(row)],
      popular.isEmpty ? null : KugouFriendListenRecord.decode(popular.first),
      rows.length >= 20,
    );
  }
}

class KugouNoticeRoomText {
  const KugouNoticeRoomText(this.id, this.userId, this.name, this.text);
  final String id, userId, name, text;
}
