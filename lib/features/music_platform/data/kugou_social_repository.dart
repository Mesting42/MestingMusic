import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../notifications/kugou_notice_history.dart';
import '../../notifications/notification_models.dart';
import '../../notifications/notification_sources.dart';
import '../../notifications/notification_target.dart';
import '../domain/platform_session.dart';
import '../kugou_listening_profile_providers.dart';
import 'kugou_official_api.dart';
import 'kugou_social_api.dart';

final kugouSocialRepositoryProvider = Provider<KugouSocialRepository>(
  (ref) => KugouSocialRepository(
    KugouSocialApi(ref.watch(kugouListeningProfileRepositoryProvider).official),
  ),
);

enum KugouContacts {
  friends('好友', '互相关注即可成为好友'),
  following('关注', '还没有关注'),
  fans('粉丝', '还没有粉丝'),
  visitors('访客', '还没有访客'),
  invitations('邀请跟听', '暂时没有可邀请的人');

  const KugouContacts(this.label, this.empty);
  final String label, empty;
}

/// FollowListDetailsAdapter partitions the returned `iden_type` locally.
/// Keep unknown identities in All rather than guessing a user's category.
enum KugouFollowingKind {
  all('全部', null),
  singer('歌手', 1),
  anchor('主播', 2),
  expert('达人', 3),
  user('用户', 0),
  other('其他', 4);

  const KugouFollowingKind(this.label, this.identity);
  final String label;
  final int? identity;

  bool includes(KugouContact user) => identity == null || user.type == identity;
}

class KugouContact {
  const KugouContact({
    required this.id,
    required this.name,
    this.avatar = '',
    this.subtitle = '',
    this.gender,
    this.type,
    this.relation,
    this.visitTime,
    this.grade,
    this.vipType,
    this.badges = const [],
  });

  final String id, name, avatar, subtitle;
  final int? gender, type, relation;
  final DateTime? visitTime;
  final int? grade, vipType;
  final List<String> badges;
  String get displayName => name.isEmpty ? '酷狗用户 $id' : name;

  static KugouContact? fromJson(Map<String, dynamic> row) {
    final id = NoticeTarget.identifier(row['userid']);
    if (id.isEmpty) return null;
    final time = int.tryParse('${row['visit_time']}');
    return KugouContact(
      id: id,
      name: noticeText(row['nickname'] ?? row['name'], 80),
      avatar: PlatformSession.picture(
        row['pic'] ?? row['img'] ?? row['avatar'],
      ),
      subtitle: noticeText(
        row['descri'] ?? row['signature'] ?? row['intro'] ?? row['source_desc'],
      ),
      gender: int.tryParse('${row['gender']}'),
      type: int.tryParse('${row['iden_type']}'),
      relation: int.tryParse('${row['relation']}'),
      visitTime: time != null && time > 0 && time < 4102444800
          ? DateTime.fromMillisecondsSinceEpoch(time * 1000)
          : null,
      grade: int.tryParse('${row['grade'] ?? row['p_grade']}'),
      vipType: int.tryParse('${row['vip_type'] ?? row['vipType']}'),
      badges: [
        for (final value in [
          row['vip_name'],
          row['vip_text'],
          row['badge_name'],
          row['label'],
        ])
          if (noticeText(value, 30).isNotEmpty) noticeText(value, 30),
      ],
    );
  }
}

class KugouContactsPage {
  const KugouContactsPage(this.contacts, this.total, this.hasMore);
  final List<KugouContact> contacts;
  final int? total;
  final bool hasMore;
}

class KugouSocialProfile {
  const KugouSocialProfile(this.contact, this.fields);
  final KugouContact contact;
  final Map<String, dynamic> fields;

  int? get relation =>
      int.tryParse('${fields['relation']}') ?? contact.relation;
}

class KugouSocialRepository {
  const KugouSocialRepository(this.api);
  final KugouSocialApi api;

  Future<KugouContactsPage> contacts(
    PlatformSession owner,
    KugouContacts group, {
    int page = 1,
  }) async {
    final raw = switch (group) {
      KugouContacts.friends => await api.relation(
        KugouSocialRoute.friends,
        owner,
        fields: {'need_iden_type': 1, 'ext_params': 'jumptype', 'nickimg': 1},
      ),
      KugouContacts.following => await api.relation(
        KugouSocialRoute.following,
        owner,
        singleEnvelope: true,
        fields: {
          'merge': 2,
          'need_iden_type': 1,
          'ext_params': 'k_pic,jumptype,singerid,score',
          'type': 0,
          'page': page,
          'pagesize': 30,
          'nickimg': 1,
        },
      ),
      KugouContacts.fans => await api.relation(
        KugouSocialRoute.fans,
        owner,
        fields: {
          'page': page,
          'pagesize': 30,
          // A list read doesn't require access to the phone contacts.
          'addrStatus': 0,
          'ext_params': 'show,jumptype',
          'nickimg': 1,
        },
      ),
      KugouContacts.visitors => await api.relation(
        KugouSocialRoute.visitors,
        owner,
        headers: {'KG-TID': '42', 'userid': owner.userId},
        fields: {
          't_userid': int.parse(owner.userId),
          'visit_time': 0,
          'page': page,
          'usertype': 1,
        },
      ),
      KugouContacts.invitations => await api.listen(
        KugouSocialRoute.invitations,
        owner,
        fields: {'page': page, 'pagesize': 100},
      ),
    };
    final data = noticeMap(raw);
    // Treat a changed response format as an error, so it can't wipe an
    // existing list or make an account with real friends appear empty.
    final list = switch (group) {
      KugouContacts.invitations => data['members'],
      KugouContacts.visitors =>
        data['list'] ?? data['lists'] ?? data['visitors'],
      _ => data['lists'],
    };
    if (list is! List) {
      throw const KugouOfficialException('酷狗返回的列表格式有变化，请重试');
    }
    final users = {
      for (final user in noticeRows(list).map(KugouContact.fromJson).nonNulls)
        user.id: user,
    };
    final total = int.tryParse('${data['total']}');
    final pageSize = group == KugouContacts.invitations ? 100 : 30;
    final more =
        group != KugouContacts.friends &&
        list.isNotEmpty &&
        data['is_end'] != true &&
        (total != null ? total > pageSize * page : list.length >= pageSize);
    return KugouContactsPage(users.values.toList(growable: false), total, more);
  }

  /// The official recommendation service is separate from the three relation
  /// lists. Keep its rows independent so an unavailable recommendation feed
  /// never turns a real friends/fans response into an empty state.
  Future<KugouContactsPage> recommendations(
    PlatformSession owner, {
    String afterUserId = '',
  }) async {
    final data = noticeMap(
      await api.friendRecommendations(owner, afterUserId: afterUserId),
    );
    final list = _firstRecommendationList(data);
    if (list == null) {
      throw const KugouOfficialException('酷狗返回的推荐格式有变化，请重试');
    }
    final users = {
      for (final user in noticeRows(list).map(KugouContact.fromJson).nonNulls)
        user.id: user,
    };
    final total = int.tryParse('${data['total'] ?? users.length}');
    return KugouContactsPage(
      users.values.toList(growable: false),
      total,
      false,
    );
  }

  Future<KugouSocialProfile> profile(
    PlatformSession owner,
    String target,
  ) async {
    final id = int.parse(NoticeTarget.identifier(target));
    final result = noticeMap(
      await api.relation(
        KugouSocialRoute.profile,
        owner,
        fields: {
          't_userid': id,
          'nickimg': 1,
          'visittype': 0,
          'source': 0,
          'v_source': 0,
          's_userid': 0,
          'relinfo': 1,
          'addrStatus': 0,
        },
        sealedFields: {'t_userid': id},
      ),
    );
    final taInfo = noticeMap(result['ta_info']);
    final fields = <String, dynamic>{
      ...result,
      ...taInfo,
      'relation': result['relation'] ?? taInfo['relation'],
    };
    // The official parser binds the flat profile payload to the requested UID.
    // Some responses omit that UID, but a mismatched explicit ID is rejected.
    final contact = (fields['nickname'] is String || fields['pic'] is String)
        ? KugouContact.fromJson({'userid': target, ...fields})
        : null;
    if (contact == null || contact.id != target) {
      throw const KugouOfficialException('酷狗未返回该用户的主页资料');
    }
    return KugouSocialProfile(contact, fields);
  }

  Future<void> setFollowing(
    PlatformSession owner,
    String target,
    bool follow,
  ) async {
    final id = int.tryParse(NoticeTarget.identifier(target));
    if (id == null || target == owner.userId) {
      throw const KugouOfficialException('无法修改这个用户的关注状态');
    }
    await api.relation(
      follow ? KugouSocialRoute.follow : KugouSocialRoute.unfollow,
      owner,
      singleEnvelope: true,
      fields: {'source': 0},
      sealedFields: {'t_userid': id},
    );
  }

  Future<NoticeTarget> conversation(
    PlatformSession owner,
    KugouContact peer, {
    NoticeTarget? existing,
  }) async {
    api.check(owner);
    if (NoticeTarget.identifier(peer.id).isEmpty || peer.id == owner.userId) {
      throw const KugouOfficialException('无法打开这个会话');
    }
    if (existing?.id == peer.id && existing!.tag.isNotEmpty) return existing;
    final relation = noticeMap(
      await api.relation(
        KugouSocialRoute.chatRelation,
        owner,
        fields: {'t_userid': int.parse(peer.id), 'nickimg': 1},
      ),
    );
    final confirmed = noticeMap(relation['ta_info']);
    if (NoticeTarget.identifier(confirmed['userid']) != peer.id) {
      throw const KugouOfficialException('酷狗未返回该用户的会话资料');
    }
    return NoticeTarget(
      kind: NoticeTargetKind.conversation,
      id: peer.id,
      name: noticeText(confirmed['nickname']),
      tag: 'chat:${owner.userId}_${peer.id}',
      category: 'privateMessage',
    );
  }

  Future<NoticeFeed> messages(PlatformSession owner, String cursor) async {
    api.check(owner);
    final sources = NoticeSources(NoticeAccount(owner), machine: 'Android');
    try {
      final source = sources.build().firstWhere(
        (entry) => entry.key == 'messages',
      );
      final result = await source.load(cursor);
      api.check(owner);
      return result;
    } on Object {
      api.check(owner);
      throw const KugouOfficialException('暂时无法获取酷狗消息，请重试');
    } finally {
      sources.close();
    }
  }

  Future<List<KugouNoticeChatMessage>> chat(
    PlatformSession owner,
    NoticeTarget target, {
    String before = '',
  }) async {
    api.check(owner);
    try {
      final messages = await readKugouNoticeHistory(
        NoticeAccount(owner),
        target,
        before: before,
      );
      api.check(owner);
      return messages;
    } on Object {
      api.check(owner);
      throw const KugouOfficialException('暂时无法读取会话，请重试');
    }
  }

  Future<String> send(
    PlatformSession owner,
    NoticeTarget target,
    String text,
  ) async {
    if (target.kind != NoticeTargetKind.conversation ||
        NoticeTarget.identifier(target.id).isEmpty ||
        target.id == owner.userId ||
        NoticeTarget.messageTag(target.tag).isEmpty ||
        text.trim().isEmpty ||
        text.runes.length > 500) {
      throw const KugouOfficialException('请检查要发送的消息');
    }
    final result = noticeMap(
      await api.sendChat(owner, {
        'mtag': target.tag,
        'tuid': int.parse(target.id),
        'message': {
          // UikitMsg.MSGType.text is shared with the official room composer.
          'msgtype': 801,
          'duration': 0,
          'alert': text.trim(),
          'nickname': owner.nickname,
        },
      }),
    );
    // A status=1 response without a message id is not a confirmed send. The
    // official client keeps the local message pending until this receipt is
    // available, so surface a precise retry state to the composer.
    final messageId = NoticeTarget.identifier(
      result['msgid'] ??
          result['message_id'] ??
          result['id'] ??
          noticeMap(result['data'])['msgid'],
    );
    if (messageId.isEmpty) {
      throw const KugouOfficialException('酷狗未返回私信发送回执，请稍后重试');
    }
    return messageId;
  }
}

List<dynamic>? _firstRecommendationList(Map<String, dynamic> data) {
  for (final key in [
    'list',
    'lists',
    'users',
    'user_list',
    'recommend_list',
    'recommend_users',
  ]) {
    if (data[key] is List) return data[key] as List;
  }
  final nested = data['data'];
  if (nested is Map) {
    return _firstRecommendationList(Map<String, dynamic>.from(nested));
  }
  return null;
}
