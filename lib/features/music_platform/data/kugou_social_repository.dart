import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../notifications/kugou_notice_history.dart';
import '../../notifications/kugou_conversation_history.dart';
import '../../notifications/notification_models.dart';
import '../../notifications/notification_sources.dart';
import '../../notifications/notification_target.dart';
import '../../notifications/notification_bridge.dart';
import '../domain/platform_session.dart';
import '../domain/kugou_profile_background.dart';
import '../domain/kugou_voice_message.dart';
import '../domain/kugou_private_message.dart';
import '../domain/kugou_chat_content.dart';
import '../domain/kugou_chat_song.dart';
import '../../../shared/models/track.dart';
import '../kugou_listening_profile_providers.dart';
import '../music_platform_providers.dart';
import 'kugou_official_api.dart';
import 'kugou_social_api.dart';

final kugouSocialRepositoryProvider = Provider<KugouSocialRepository>(
  (ref) => KugouSocialRepository(
    KugouSocialApi(ref.watch(kugouListeningProfileRepositoryProvider).official),
    onProfile: (profile) => ref
        .read(kugouSocialRelationsProvider.notifier)
        .confirm(profile.contact.id, profile.relation),
  ),
);

/// A server-confirmed relation is shared by retained search, lists and profile
/// routes. Replacing any authorization starts a new cache epoch.
final kugouSocialRelationsProvider =
    NotifierProvider<KugouSocialRelations, Map<String, int>>(
      KugouSocialRelations.new,
    );

class KugouSocialRelations extends Notifier<Map<String, int>> {
  @override
  Map<String, int> build() {
    ref.watch(
      platformAccountProvider.select(
        (account) => (
          account.value?.ownerId,
          account.value?.token,
          account.value?.kugouStandardToken,
          account.value?.kugouBiCredential,
        ),
      ),
    );
    return const {};
  }

  void confirm(String id, int? relation) {
    if (relation != null &&
        relation >= 0 &&
        relation <= 3 &&
        state[id] != relation) {
      state = {...state, id: relation};
    }
  }
}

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
    this.roomStatus,
    this.badges = const [],
  });

  final String id, name, avatar, subtitle;
  final int? gender, type, relation;
  final DateTime? visitTime;
  final int? grade, vipType;
  // Only a room userlist supplies this field. Being listed as invited does
  // not establish that the user has entered the room.
  final int? roomStatus;
  final List<String> badges;
  String get displayName => name.isEmpty ? '酷狗用户 $id' : name;

  /// Preserve list metadata when a separate canonical relation read confirms
  /// friendship. Recommendations and unilateral follows never become friends.
  KugouContact withRelation(int value) => KugouContact(
    id: id,
    name: name,
    avatar: avatar,
    subtitle: subtitle,
    gender: gender,
    type: type,
    relation: value,
    visitTime: visitTime,
    grade: grade,
    vipType: vipType,
    roomStatus: roomStatus,
    badges: badges,
  );

  static KugouContact? fromJson(Map<String, dynamic> row, {String? subtitle}) {
    final id = NoticeTarget.identifier(row['userid']);
    if (id.isEmpty) return null;
    final time = int.tryParse('${row['visit_time']}');
    return KugouContact(
      id: id,
      name: noticeText(row['nickname'] ?? row['name'], 80),
      avatar: PlatformSession.picture(
        row['pic'] ?? row['img'] ?? row['avatar'],
      ),
      subtitle:
          subtitle ??
          noticeText(
            row['descri'] ??
                row['signature'] ??
                row['intro'] ??
                row['source_desc'],
          ),
      gender: int.tryParse('${row['gender']}'),
      type: int.tryParse('${row['iden_type']}'),
      relation: int.tryParse('${row['relation']}'),
      visitTime: time != null && time > 0 && time < 4102444800
          ? DateTime.fromMillisecondsSinceEpoch(time * 1000)
          : null,
      grade: int.tryParse('${row['grade'] ?? row['p_grade']}'),
      vipType: int.tryParse('${row['vip_type'] ?? row['vipType']}'),
      roomStatus: int.tryParse('${row['room_status']}'),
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
  const KugouSocialRepository(this.api, {this.onProfile});
  final KugouSocialApi api;
  final void Function(KugouSocialProfile profile)? onProfile;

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
    if (group == KugouContacts.visitors &&
        ((data['list'] != null && data['list'] is! List) ||
            (data['singer_list'] != null && data['singer_list'] is! List) ||
            data['list'] == null &&
                data['singer_list'] == null &&
                '${data['total']}' != '0')) {
      throw const KugouOfficialException('酷狗返回的访客格式有变化，请重试');
    }
    // Treat a changed response format as an error, so it can't wipe an
    // existing list or make an account with real friends appear empty.
    final list = switch (group) {
      KugouContacts.invitations => data['members'],
      KugouContacts.visitors => [
        ...noticeRows(data['singer_list']),
        ...noticeRows(data['list']),
      ],
      _ => data['lists'],
    };
    final total = int.tryParse('${data['total']}');
    // Native FriendListV2Protocol uses optJSONArray: a zero-contact response
    // can carry an omitted, null, empty-object or empty-string list. Accept
    // only those semantically empty encodings with an explicit zero count;
    // a nonempty malformed payload must still preserve the prior list/error.
    final emptyListEncoding =
        list == null ||
        list is Map && list.isEmpty ||
        list is String && list.trim().isEmpty;
    if (total == 0 && emptyListEncoding) {
      return const KugouContactsPage([], 0, false);
    }
    if (list is! List) {
      throw const KugouOfficialException('酷狗返回的列表格式有变化，请重试');
    }
    final users = {
      for (final row in noticeRows(list))
        // The native invitation adapter labels a member only when the service
        // marks it with userType == 1. Do not infer this from friend status,
        // cached invitations or an incomplete history search.
        if (KugouContact.fromJson(
              row,
              subtitle:
                  group == KugouContacts.invitations &&
                      '${row['userType']}' == '1'
                  ? '最近一起听过'
                  : null,
            )
            case final user?)
          user.id: user,
    };
    if (group == KugouContacts.friends) {
      if (list.isNotEmpty && users.isEmpty) {
        throw const KugouOfficialException('酷狗返回的好友身份未能确认，请重试');
      }
      final mutual = await _confirmedFriends(owner, users.values.toList());
      return KugouContactsPage(mutual, mutual.length, false);
    }
    final pageSize = group == KugouContacts.invitations ? 100 : 30;
    final more = group == KugouContacts.visitors
        ? '${data['next']}' == '1'
        : group != KugouContacts.friends &&
              list.isNotEmpty &&
              data['is_end'] != true &&
              (total != null
                  ? total > pageSize * page
                  : list.length >= pageSize);
    return KugouContactsPage(users.values.toList(growable: false), total, more);
  }

  /// Guest profile entries use target-specific protocols. Reusing an account's
  /// own fans/follow list here would silently show the wrong person's contacts.
  Future<KugouContactsPage> profileContacts(
    PlatformSession owner,
    String target,
    KugouContacts group, {
    int page = 1,
  }) async {
    if (target == owner.userId) return contacts(owner, group, page: page);
    final id = int.tryParse(NoticeTarget.identifier(target));
    if (id == null ||
        (group != KugouContacts.fans && group != KugouContacts.following)) {
      throw const KugouOfficialException('无法读取该用户的列表');
    }
    final device = await api.registeredDevice();
    final data = noticeMap(
      await api.relation(
        group == KugouContacts.fans
            ? KugouSocialRoute.profileFans
            : KugouSocialRoute.profileFollowing,
        owner,
        singleEnvelope: true,
        fields: {
          't_userid': id,
          'page': page,
          'pagesize': 30,
          'plat': 1,
          'type': 0,
          'id_type': 0,
          'nickimg': 1,
          if (group == KugouContacts.fans) 'dfid': device['dfid'],
        },
        sealedFields: {'t_userid': id},
      ),
    );
    final total = int.tryParse('${data['total']}');
    final rows = data['lists'];
    if (total == 0 && (rows == null || rows is Map && rows.isEmpty)) {
      return const KugouContactsPage([], 0, false);
    }
    if (rows is! List) {
      throw const KugouOfficialException('酷狗返回的列表格式有变化，请重试');
    }
    final users = noticeRows(
      rows,
    ).map(KugouContact.fromJson).nonNulls.toList(growable: false);
    final more = total == null ? rows.length >= 30 : page * 30 < total;
    return KugouContactsPage(users, total, more);
  }

  /// Some friend-list versions omit relation; other versions include accounts
  /// which are only followed. Resolve missing states instead of assuming that
  /// every row is mutual, or converting an unreadable relation into an empty list.
  Future<List<KugouContact>> _confirmedFriends(
    PlatformSession owner,
    List<KugouContact> contacts,
  ) async {
    final friends = <KugouContact>[];
    for (var start = 0; start < contacts.length; start += 4) {
      final batch = contacts.skip(start).take(4);
      final verified = await Future.wait(
        batch.map((contact) async {
          if (contact.id == owner.userId) return null;
          var relation = contact.relation;
          if (relation == null) {
            final data = noticeMap(
              await api.relation(
                KugouSocialRoute.chatRelation,
                owner,
                fields: {'t_userid': int.parse(contact.id), 'nickimg': 1},
              ),
            );
            final peer = KugouContact.fromJson(noticeMap(data['ta_info']));
            relation = int.tryParse('${data['relation']}');
            if (peer?.id != contact.id) {
              throw const KugouOfficialException('酷狗未确认好友关系，请刷新后重试');
            }
          }
          if (relation == null || relation < 0 || relation > 3) {
            throw const KugouOfficialException('酷狗未确认好友关系，请刷新后重试');
          }
          onProfile?.call(KugouSocialProfile(contact, {'relation': relation}));
          return relation == 3 ? contact.withRelation(3) : null;
        }),
      );
      api.check(owner);
      friends.addAll(verified.nonNulls);
    }
    return friends;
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
    final id = int.tryParse(NoticeTarget.identifier(target));
    if (id == null) throw const KugouOfficialException('无法打开这个用户主页');
    final own = target == owner.userId;
    final result = noticeMap(
      await api.relation(
        own ? KugouSocialRoute.ownProfile : KugouSocialRoute.profile,
        owner,
        singleEnvelope: true,
        fields: own
            ? {'visit_time': 0, 'usertype': 1}
            : {
                'visittype': 0,
                't_userid': id,
                'source': 0,
                'v_source': 0,
                's_userid': 0,
                'relinfo': 1,
                'addrStatus': 0,
              },
        sealedFields: own ? const {} : {'t_userid': id},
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
    final profile = KugouSocialProfile(contact, fields);
    onProfile?.call(profile);
    return profile;
  }

  Future<KugouSocialProfile> setFollowing(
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
    final confirmed = await profile(owner, target);
    final relation = confirmed.relation;
    if (relation == null ||
        relation < 0 ||
        relation > 3 ||
        relation.isOdd != follow) {
      throw const KugouOfficialException('酷狗暂未确认关注状态，请刷新查看');
    }
    return confirmed;
  }

  /// The native cloud-list response uses int fields with zero defaults. A
  /// successful empty object therefore describes an empty public library.
  /// Explicit malformed values still remain unreadable and can be retried.
  Future<int?> publicPlaylistCount(PlatformSession owner, String target) async {
    final id = int.tryParse(NoticeTarget.identifier(target));
    if (id == null) return null;
    final result = noticeMap(
      await api.listen(
        KugouSocialRoute.profilePlaylistCount,
        owner,
        fields: {'t_userid': id, 'support_pub': 1, 'support_set': 1},
      ),
    );
    final returnedId = NoticeTarget.identifier(result['userid']);
    final created = int.tryParse('${result['listCount'] ?? 0}');
    final collected = int.tryParse('${result['collectCount'] ?? 0}');
    if ((returnedId.isNotEmpty && returnedId != target) ||
        created == null ||
        created < 0 ||
        collected == null ||
        collected < 0) {
      return null;
    }
    return created + collected;
  }

  /// Guest profiles keep multi-image and video backgrounds outside get_ta_info.
  /// This is a read-only public media request using the same single RSA token
  /// envelope as the official UcenterMulBgModel.b protocol.
  Future<KugouProfileBackground> profileBackground(
    PlatformSession owner,
    String target,
  ) async {
    final id = int.tryParse(NoticeTarget.identifier(target));
    if (id == null) return const KugouProfileBackground();
    final data = noticeMap(
      await api.relation(
        KugouSocialRoute.profileMultiBackground,
        owner,
        singleEnvelope: true,
        fields: {'t_userid': id},
      ),
    );
    api.check(owner);
    return KugouProfileBackground.fromJson(data);
  }

  Future<String> avatarPendant(PlatformSession owner, String target) async {
    if (NoticeTarget.identifier(target).isEmpty) return '';
    final data = noticeMap(
      await api.listenGet(
        KugouSocialRoute.profileAvatarPendant,
        owner,
        fields: {
          'kugouid': target,
          'super_type': '1',
          'vip_level_version': '1',
        },
      ),
    );
    if ((int.tryParse('${data['pendant_id']}') ?? 0) <= 0) return '';
    // Use the service's static artwork. The dynamic field can contain a
    // format that needs Kugou's own vector animation renderer.
    return PlatformSession.picture(data['url']);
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
    final tag = NoticeTarget.kugouConversationTag(owner.userId, peer.id);
    if (existing?.id == peer.id &&
        existing?.kind == NoticeTargetKind.conversation &&
        existing?.tag == tag) {
      return existing!;
    }
    final user = await conversationIdentity(owner, peer.id);
    return NoticeTarget(
      kind: NoticeTargetKind.conversation,
      id: peer.id,
      name: user.displayName,
      tag: tag,
      category: 'privateMessage',
    );
  }

  /// Resolve inbox sender identity through the native get_rel contract used
  /// by private chat. Keep it separate from opening a conversation,
  /// so an official sender never gains a private-message composer by accident.
  Future<KugouContact> conversationIdentity(
    PlatformSession owner,
    String userId,
  ) async {
    api.check(owner);
    if (NoticeTarget.identifier(userId).isEmpty || userId == owner.userId) {
      throw const KugouOfficialException('无法确认这个消息发送方');
    }
    final confirmed = noticeMap(
      await api.relation(
        KugouSocialRoute.chatRelation,
        owner,
        fields: {'t_userid': int.parse(userId), 'nickimg': 1},
      ),
    );
    final user = KugouContact.fromJson(noticeMap(confirmed['ta_info']));
    if (user == null || user.id != userId) {
      throw const KugouOfficialException('酷狗未返回该用户的会话资料');
    }
    final relation = int.tryParse('${confirmed['relation']}');
    return relation != null && relation >= 0 && relation <= 3
        ? user.withRelation(relation)
        : user;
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

  Future<List<MusicNotice>> messageHistory(PlatformSession owner) async {
    return (await offlineMessageFeed(owner)).events;
  }

  Future<NoticeFeed> offlineMessageFeed(PlatformSession owner) async {
    final response = noticeMap(await api.offlineMessages(owner));
    api.check(owner);
    return parseKugouNoticeFetch(response, owner.userId);
  }

  /// Seed the page from the same account-scoped native inbox that opens system
  /// notifications. Network failures must keep this durable conversation list.
  Future<List<MusicNotice>> savedMessages(PlatformSession owner) async {
    api.check(owner);
    final state = noticeMap(
      (await const MusicNotificationBridge().state())['json'],
    );
    api.check(owner);
    final scope = NoticeAccount(owner).scope;
    return [
      for (final row in noticeRows(state['inbox']))
        if (row['platform'] == 'kugou' && row['scope'] == scope)
          MusicNotice(
            id: noticeText(row['id']),
            platform: MusicPlatform.kugou,
            kind:
                MusicNoticeKind.values
                    .where((k) => k.name == row['kind'])
                    .firstOrNull ??
                MusicNoticeKind.interaction,
            title: noticeText(row['title']),
            body: noticeText(row['body']),
            time: int.tryParse('${row['time']}') ?? 0,
            target: NoticeTarget.forNotice(row),
          ),
    ];
  }

  Future<List<KugouNoticeChatMessage>> chat(
    PlatformSession owner,
    NoticeTarget target, {
    String before = '',
  }) async {
    api.check(owner);
    try {
      final rows = await conversationHistory(owner, target.tag, before: before);
      api.check(owner);
      return parseKugouNoticeHistory({'status': 1, 'list': rows});
    } on KugouOfficialException {
      rethrow;
    } on Object {
      api.check(owner);
      throw const KugouOfficialException('暂时无法读取会话，请重试');
    }
  }

  /// Read the original server tag for both ordinary and system conversations.
  /// A failed read leaves the caller's accepted/cached rows intact.
  Future<List<Map<String, dynamic>>> conversationHistory(
    PlatformSession owner,
    String tag, {
    String before = '',
  }) async {
    if (NoticeTarget.messageTag(tag).isEmpty ||
        before.isNotEmpty && NoticeTarget.identifier(before).isEmpty) {
      throw const KugouOfficialException('无法确认这个消息会话');
    }
    final payload = noticeMap(
      await api.chatHistory(owner, tag, before: before),
    );
    api.check(owner);
    if (payload['list'] is! List) {
      throw const KugouOfficialException('酷狗未确认会话历史内容，请重试');
    }
    final rows = [
      for (final row in noticeRows(payload['list']))
        if (row['tag'] == null || row['tag'] == '' || row['tag'] == tag)
          {...row, 'tag': tag},
    ];
    return KugouConversationHistoryRepository.parsePage({
      'status': 1,
      'is_end': 1,
      'list': rows,
    }, owner.userId).messages;
  }

  Future<String> send(
    PlatformSession owner,
    NoticeTarget target,
    String text,
  ) async {
    if (text.trim().isEmpty || text.runes.length > 500) {
      throw const KugouOfficialException('请检查要发送的消息');
    }
    return _sendMessage(
      owner,
      target,
      KugouPrivateMessage.text(text, nickname: owner.nickname),
    );
  }

  Future<String> sendVoice(
    PlatformSession owner,
    NoticeTarget target,
    KugouVoiceMessage voice,
  ) async {
    await ensureVoiceAllowed(owner, target);
    return _sendMessage(
      owner,
      target,
      KugouPrivateMessage.voice(voice, nickname: owner.nickname),
    );
  }

  Future<String> sendImage(
    PlatformSession owner,
    NoticeTarget target,
    KugouChatImage image,
  ) {
    if (image.type != 202 || image.width <= 0 || image.height <= 0) {
      throw const KugouOfficialException('请重新选择要发送的图片');
    }
    return _sendMessage(
      owner,
      target,
      KugouPrivateMessage.image(image, nickname: owner.nickname),
    );
  }

  Future<String> sendSong(
    PlatformSession owner,
    NoticeTarget target,
    Track track,
  ) {
    if (KugouChatSong.fromTrack(track) == null) {
      throw const KugouOfficialException('请选择有效的酷狗歌曲');
    }
    return _sendMessage(
      owner,
      target,
      KugouPrivateMessage.song(track, nickname: owner.nickname),
    );
  }

  /// Voice has a stricter relationship rule than ordinary text. Re-read the
  /// canonical chat relation before recording/uploading; a cached search row
  /// is not sufficient authorization and text remains independently available.
  Future<void> ensureVoiceAllowed(
    PlatformSession owner,
    NoticeTarget target,
  ) async {
    if (target.kind != NoticeTargetKind.conversation ||
        target.id == owner.userId ||
        target.tag !=
            NoticeTarget.kugouConversationTag(owner.userId, target.id) ||
        target.tag.isEmpty) {
      throw const KugouOfficialException('无法确认这个私信会话');
    }
    final data = noticeMap(
      await api.relation(
        KugouSocialRoute.chatRelation,
        owner,
        fields: {'t_userid': int.parse(target.id), 'nickimg': 1},
      ),
    );
    final contact = KugouContact.fromJson(noticeMap(data['ta_info']));
    final relation = int.tryParse('${data['relation']}');
    if (contact?.id != target.id ||
        relation == null ||
        relation < 0 ||
        relation > 3) {
      throw const KugouOfficialException('酷狗未确认语音私信权限，请刷新后重试');
    }
    onProfile?.call(KugouSocialProfile(contact!, {'relation': relation}));
    if (relation != 3) {
      throw const KugouOfficialException('互相关注后才能发送语音消息');
    }
  }

  Future<String> _sendMessage(
    PlatformSession owner,
    NoticeTarget target,
    Map<String, Object?> payload,
  ) async {
    if (target.kind != NoticeTargetKind.conversation ||
        target.id == owner.userId ||
        target.tag !=
            NoticeTarget.kugouConversationTag(owner.userId, target.id) ||
        target.tag.isEmpty) {
      throw const KugouOfficialException('无法确认这个私信会话');
    }
    final result = noticeMap(
      await api.sendChat(owner, {
        // Ordinary ChatSendProtocol selects the recipient with tuid. The
        // service returns the canonical tag; Uikit's mtag belongs elsewhere.
        'tuid': int.parse(target.id),
        'message': payload,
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
    final confirmedTag = result['tag'] ?? noticeMap(result['data'])['tag'];
    if (confirmedTag != null && confirmedTag != target.tag) {
      throw const KugouOfficialException('酷狗返回的私信回执不属于这个会话，请刷新查看');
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
