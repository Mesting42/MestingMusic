import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/network/music_http_client.dart';
import '../music_platform/data/embedded_music_server.dart';
import '../music_platform/data/kugou_account_store.dart';
import '../music_platform/data/music_platform_api.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/netease/netease_api.dart';
import '../music_platform/netease/netease_session.dart';
import '../music_platform/netease/netease_music_repository.dart';
import '../music_platform/netease/messages/netease_messages_repository.dart';
import 'kugou_notice_history.dart';
import 'notification_models.dart';
import 'notification_target.dart';

class NoticeAccount {
  NoticeAccount(this.identity, {this.netease})
    : scope = sha256
          .convert(
            utf8.encode(
              '${identity.ownerId}\n${identity.token}\n${identity.kugouStandardToken}',
            ),
          )
          .toString();
  final PlatformSession identity;
  final NeteaseSession? netease;
  final String scope;
  MusicPlatform get platform => identity.platform;
}

/// A transport view of the same account, never a stored login or account
/// selection. Concept rooms receive messages on app 3116 even when the user
/// also authorized the main client. The main client remains independently live.
PlatformSession kugouConceptMessageIdentity(PlatformSession owner) =>
    PlatformSession(
      userId: owner.userId,
      token: owner.token,
      vipToken: owner.vipToken,
      nickname: owner.nickname,
      avatarUrl: owner.avatarUrl,
    );

/// Never selects a visible platform or migrates/writes the secure store. Each
/// call reopens durable storage, including the final check before publication.
Future<NoticeAccount?> readNoticeAccount(MusicPlatform platform) async {
  if (platform == MusicPlatform.kugou) {
    final session = await SecureKugouAccountStore().readRetained();
    return session == null ? null : NoticeAccount(session);
  }
  if (platform != MusicPlatform.netease) return null;
  final session = await const SecureNeteaseSessionStore().readRetained();
  return session == null
      ? null
      : NoticeAccount(session.identity, netease: session);
}

class NoticeSource {
  const NoticeSource(this.key, this.load, {this.kind});
  final String key;
  final MusicNoticeKind? kind;
  final Future<NoticeFeed> Function(String cursor) load;
}

/// Polling transports are short-lived and account-owned. Existing embedded
/// protocols supply music recommendations; message polling has no read receipt,
/// subscription write, device registration, or background playback side effect.
abstract interface class NoticeSourceBundle {
  List<NoticeSource> build();
  void close();
}

class NoticeSources implements NoticeSourceBundle {
  NoticeSources(
    this.account, {
    required this.machine,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final NoticeAccount account;
  final String machine;
  final DateTime Function() clock;
  final client = MusicHttpClient();
  @override
  void close() => client.close();

  @override
  List<NoticeSource> build() =>
      account.platform == MusicPlatform.netease ? _netease() : _kugou();

  List<NoticeSource> _netease() {
    final api = NeteaseApi(client)..configure(account.netease);
    final music = NeteaseMusicRepository(api);
    final messages = NeteaseMessagesRepository(music);
    return [
      NoticeSource('private', (_) async {
        final rows = await messages.conversations();
        return NoticeFeed('private', [
          for (final row in rows)
            if (row.unread > 0 && row.last.from.id != account.identity.userId)
              MusicNotice(
                id: 'private:${row.peer.id}:${row.last.id}:${row.last.time.millisecondsSinceEpoch}',
                platform: account.platform,
                kind: MusicNoticeKind.privateMessage,
                title: noticeText(row.peer.name, 60),
                body: noticeText(row.last.text),
                time: row.last.time.millisecondsSinceEpoch,
                peer: row.peer.id,
                target: NoticeTarget(
                  kind: NoticeTargetKind.conversation,
                  id: row.peer.id,
                  name: row.peer.name,
                  category: 'privateMessage',
                ),
              ),
        ]);
      }, kind: MusicNoticeKind.privateMessage),
      for (final kind in NeteaseNoticeKind.values)
        NoticeSource(
          'interaction:${kind.name}',
          (_) async => NoticeFeed('interaction:${kind.name}', [
            for (final row in await messages.notices(kind))
              MusicNotice(
                id: 'interaction:${kind.name}:${row.id}:${row.time.millisecondsSinceEpoch}',
                platform: account.platform,
                kind: MusicNoticeKind.interaction,
                title: kind == NeteaseNoticeKind.fans ? '有新的关注' : '有新的互动',
                body: noticeText('${row.person.name} ${row.text}'),
                time: row.time.millisecondsSinceEpoch,
                target: neteaseNoticeTarget(
                  category: kind.name,
                  userId: row.person.id,
                  userName: row.person.name,
                  commentId: row.commentId,
                  threadId: row.threadId,
                  resourceKind: row.resourceType,
                  resourceId: row.resourceId,
                  eventId: row.eventId,
                ),
              ),
          ]),
          kind: MusicNoticeKind.interaction,
        ),
      NoticeSource('artist', (_) async {
        final response = await api.call(
          '/artist/new/song',
          query: {'limit': 30},
        );
        final data = noticeMap(response['data']);
        final rows = sourceRows(data['newWorks'] ?? response['data']);
        final songs = [
          for (final row in rows)
            if (row['songLists'] is List)
              ...noticeRows(row['songLists'])
            else
              row,
        ];
        return NoticeFeed('artist', [
          for (final row in songs)
            if ('${row['id'] ?? ''}'.isNotEmpty)
              MusicNotice(
                id: 'artist:${row['id']}',
                platform: account.platform,
                kind: MusicNoticeKind.artist,
                title: '关注歌手有新作品',
                body: noticeText('${_artists(row)} · ${row['name'] ?? '新作品'}'),
                time: _milliseconds(row['publishTime']),
                target: NoticeTarget(
                  kind: NoticeTargetKind.song,
                  id: '${row['id']}',
                  name: noticeText(row['name']),
                  category: 'artist',
                ),
              ),
        ]);
      }, kind: MusicNoticeKind.artist),
      NoticeSource('daily', (_) async {
        final songs = await music.daily();
        return _daily(
          'daily',
          songs.map((s) => '${s.artist} · ${s.title}').toList(),
        );
      }, kind: MusicNoticeKind.recommendation),
    ];
  }

  List<NoticeSource> _kugou() {
    final api = MusicPlatformApi(server: EmbeddedMusicServer(), client: client)
      ..session = account.identity;
    return [
      // Official 20.8.8 MsgPullProtocol uses sync/poll + opaque `s`, separate
      // from MsgReadProtocol. Messages stay unread on the upstream platform.
      NoticeSource('messages', (cursor) async {
        final device = await readKugouNoticeDevice();
        final query = kugouNoticeParameters(
          account.identity,
          device,
          machine,
          clock(),
        )..remove('token');
        final body = jsonEncode({'s': cursor});
        query['signature'] = kugouNoticeSignature(
          account.identity,
          query,
          body,
        );
        final response = await client
            .post(
              // The legacy host's current HTTPS certificate does not match it.
              // Use the official gateway host-routing path with normal TLS checks.
              Uri.https('gateway.kugou.com', '/msg.mobile/v3/sync/poll', query),
              headers: {
                'Content-Type': 'application/json;charset=utf-8',
                'Accept': 'application/json',
              },
              body: body,
            )
            .timeout(const Duration(seconds: 18));
        if (response.statusCode != 200) {
          throw const FormatException('Message transport unavailable');
        }
        return parseKugouNoticePoll(
          noticeMap(jsonDecode(utf8.decode(response.bodyBytes))),
          account.platform,
          ownerId: account.identity.userId,
        );
      }),
      NoticeSource(
        'together-invitations',
        (_) => readKugouInvitationFeed(account),
        kind: MusicNoticeKind.interaction,
      ),
      NoticeSource('artist', (_) async {
        final response = await api.get(
          '/artist/follow/newsongs',
          query: {'pagesize': '30'},
        );
        final rows = sourceRows(response['data']);
        return NoticeFeed('artist', [
          for (final row in rows)
            if ('${row['album_id'] ?? row['albumid'] ?? row['id'] ?? ''}'
                .isNotEmpty)
              MusicNotice(
                id: 'artist:${row['album_id'] ?? row['albumid'] ?? row['id']}',
                platform: account.platform,
                kind: MusicNoticeKind.artist,
                title: '关注歌手有新作品',
                body: noticeText(
                  '${row['singername'] ?? row['singer_name'] ?? ''} · ${row['album_name'] ?? row['albumname'] ?? row['name'] ?? '新作品'}',
                ),
                time: _milliseconds(row['publish_time'] ?? row['addtime']),
                target: NoticeTarget(
                  kind: NoticeTargetKind.album,
                  id: '${row['album_id'] ?? row['albumid'] ?? row['id']}',
                  name: noticeText(
                    row['album_name'] ?? row['albumname'] ?? row['name'],
                  ),
                  category: 'artist',
                ),
              ),
        ]);
      }, kind: MusicNoticeKind.artist),
      NoticeSource('daily', (_) async {
        final response = await api.get('/recommend/songs');
        final rows = sourceRows(response['data']);
        return _daily(
          'daily',
          [
            for (final row in rows)
              noticeText(row['filename'] ?? row['songname'] ?? row['name']),
          ].where((s) => s.isNotEmpty).toList(),
        );
      }, kind: MusicNoticeKind.recommendation),
    ];
  }

  NoticeFeed _daily(String key, List<String> titles) {
    final now = clock();
    final date = '${now.year}-${now.month}-${now.day}';
    return NoticeFeed(
      key,
      titles.isEmpty
          ? const []
          : [
              MusicNotice(
                id: 'daily:$date',
                platform: account.platform,
                kind: MusicNoticeKind.recommendation,
                title: '今天的音乐推荐已更新',
                body: noticeText(titles.take(4).join('、')),
                time: now.millisecondsSinceEpoch,
                target: const NoticeTarget(
                  kind: NoticeTargetKind.daily,
                  category: 'recommendation',
                ),
              ),
            ],
    );
  }
}

List<Map<String, dynamic>> sourceRows(Object? value) {
  if (value is List) return noticeRows(value);
  final map = noticeMap(value);
  for (final key in [
    'list',
    'lists',
    'songs',
    'song_list',
    'songlist',
    'info',
    'data',
  ]) {
    if (map[key] is List) return noticeRows(map[key]);
    if (map[key] is Map && key == 'data') return sourceRows(map[key]);
  }
  throw const FormatException('Unknown notification feed shape');
}

String _artists(Map<String, dynamic> row) => noticeRows(
  row['ar'] ?? row['artists'],
).map((a) => noticeText(a['name'], 50)).join(' / ');

int _milliseconds(Object? raw) {
  final value = int.tryParse('$raw') ?? 0;
  return value > 0 && value < 100000000000 ? value * 1000 : value;
}

/// Match the actual retained authorization. A Lite login is never relabelled
/// as a standard-client login. The public protocol salts match the embedded
/// md3Music helpers; upstream acceptance still needs account/device validation.
Map<String, String> kugouNoticeParameters(
  PlatformSession owner,
  Map<String, dynamic> device,
  String machine,
  DateTime now,
) {
  final values = {
    for (final key in ['mid', 'uuid', 'dfid']) key: '${device[key] ?? ''}',
  };
  if (values.values.any((s) => s.isEmpty || s == '-')) {
    throw const FormatException('Incomplete registered device');
  }
  return {
    ...values,
    'userid': owner.userId,
    'token': owner.kugouBiCredential?.longToken ?? owner.kugouOfficialToken,
    'appid': '${owner.kugouAppId}',
    'clientver': '${owner.kugouClientVersion}',
    'clienttime': '${now.millisecondsSinceEpoch ~/ 1000}',
    'utype': '0',
    'machine': machine,
  };
}

String kugouNoticeSignature(
  PlatformSession owner,
  Map<String, String> query,
  String body,
) {
  final salt = owner.kugouAppId == 1005
      ? 'OIlwieks28dk2k092lksi2UIkp'
      : 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
  final keys = query.keys.where((k) => k != 'signature').toList()..sort();
  return md5
      .convert(
        utf8.encode(
          '$salt${keys.map((k) => '$k=${query[k]}').join()}$body$salt',
        ),
      )
      .toString();
}

NoticeFeed parseKugouNoticePoll(
  Map<String, dynamic> response,
  MusicPlatform platform, {
  String ownerId = '',
}) {
  if ('${response['status']}' != '1' || response['list'] is! List) {
    throw const FormatException('Message response not confirmed');
  }
  final rows = noticeRows(response['list']);
  return NoticeFeed(
    'messages',
    [for (final row in rows) ?_kugouEvent(row, platform, ownerId)],
    cursor: kugouMessageCursor(response['s']),
    kugouRows: rows,
  );
}

/// Offline fetch uses the message-history envelope without a poll cursor.
NoticeFeed parseKugouNoticeFetch(
  Map<String, dynamic> response,
  String ownerId,
) {
  return parseKugouNoticePoll(
    {...response, 's': ''},
    MusicPlatform.kugou,
    ownerId: ownerId,
  );
}

MusicNotice? _kugouEvent(
  Map<String, dynamic> row,
  MusicPlatform platform,
  String ownerId,
) {
  if ([6, 7].contains(row['type'])) return null;
  final messageTag = NoticeTarget.canonicalKugouMessageTag(
    row['tag'],
    ownerId,
    sender: row['uid'],
  );
  final private = NoticeTarget.kugouPeerFromTag(messageTag, ownerId).isNotEmpty;
  if (!private &&
      row['platform'] != null &&
      row['platform'] != '' &&
      row['platform'] != 'android') {
    return null;
  }
  final md = '${row['md'] ?? ''}';
  if (row['tag'] == '___CHAT:FANS___') {
    final peer = NoticeTarget.identifier(row['uid']);
    final tag = NoticeTarget.kugouConversationTag(ownerId, peer);
    if (tag.isNotEmpty && peer != ownerId) row = {...row, 'tag': tag};
  }
  // The official inbox uses the same poll for chat, social interactions and
  // system cards. Older code kept only md=listen, which silently discarded
  // upgrade reminders, official reports and historical social notices.
  final tagUpper = '${row['tag'] ?? ''}'.toUpperCase();
  final knownMessage =
      md.isEmpty ||
      md == 'listen' ||
      tagUpper.startsWith('CHAT:') ||
      tagUpper == 'GENTINGSYS' ||
      tagUpper.startsWith('___CHAT:') ||
      tagUpper.startsWith('___SYS:');
  if (!knownMessage) return null;
  final message = noticeMap(row['message']);
  if ((int.tryParse('${message['msgtype']}') ?? 0) < 0) return null;
  final id = '${row['msgid'] ?? ''}';
  if (id.isEmpty || id == '0' || message.isEmpty) return null;
  final tag = '${row['tag'] ?? ''}';
  // The server's explicit category is preferred. Chat tags are independently
  // identifiable; unknown music notices remain visible as general interaction.
  final upperTag = tag.toUpperCase();
  final kind = switch ('${message['category'] ?? row['category'] ?? ''}') {
    'artist' || 'artist_dynamic' => MusicNoticeKind.artist,
    'recommend' || 'new_song' => MusicNoticeKind.recommendation,
    _
        when upperTag.startsWith('CHAT:') ||
            (upperTag.startsWith('___CHAT:') &&
                upperTag != '___CHAT:FANS___') =>
      MusicNoticeKind.privateMessage,
    _ => MusicNoticeKind.interaction,
  };
  final content = noticeMap(message['content']);
  // The server also echoes the owner's sends into sync/poll. They belong in
  // conversation history, but must never alert the owner as incoming mail.
  if (kind == MusicNoticeKind.privateMessage &&
      ownerId.isNotEmpty &&
      NoticeTarget.identifier(row['uid']) == ownerId) {
    return null;
  }
  final title = noticeText(
    row['title'] ??
        message['title'] ??
        content['title'] ??
        message['nickname'] ??
        kind.label,
    60,
  );
  final body = _messageBody(message);
  return MusicNotice(
    id: 'message:$id',
    platform: platform,
    kind: kind,
    title: title,
    body: body.isEmpty ? '收到一条新消息' : body,
    time: _milliseconds(row['addtime']),
    peer: '${row['uid'] ?? ''}',
    target: kugouNoticeTarget(row, message, kind, ownerId: ownerId),
  );
}

Future<Map<String, dynamic>> readKugouNoticeDevice() async {
  final directory = await getApplicationSupportDirectory();
  final file = File(
    '${directory.path}/music_platform/runtime/device_info.json',
  );
  if (!await file.exists() || await file.length() > 16384) {
    throw const FormatException('Registered device unavailable');
  }
  return noticeMap(jsonDecode(await file.readAsString()));
}

/// Public schema boundaries only: typed resource fields can route a notice;
/// text, marketing links and arbitrary jump URLs cannot drive navigation.
Future<NoticeFeed> readKugouInvitationFeed(NoticeAccount account) async {
  final rows = <Map<String, dynamic>>[];
  var completed = false;
  Future<void> read(Future<Map<String, dynamic>> request) async {
    try {
      final payload = await request;
      completed = true;
      rows.addAll(noticeRows(payload['list']));
    } on Object {
      // Each service has its own availability. A failed legacy history cannot
      // hide a confirmed Concept invitation, and vice versa.
    }
  }

  await Future.wait([
    read(
      readKugouNoticeHistoryPayload(
        account,
        const NoticeTarget(
          kind: NoticeTargetKind.conversation,
          tag: 'gentingsys',
        ),
      ),
    ),
    read(readKugouConceptOfflinePayload(account)),
  ]);
  if (!completed) {
    throw const FormatException('Invitation channels unavailable');
  }
  return parseKugouInvitationFeed({'list': rows}, account.identity.userId);
}

/// Foreground invitations arrive on the ordinary message channel. The separate
/// tag-history endpoint is a recovery source and may lag behind a live push.
/// Keep this reader independent of Android notification permission/settings.
Future<NoticeFeed> readKugouForegroundMessages(
  NoticeAccount account,
  String cursor,
) async {
  final sources = NoticeSources(account, machine: 'Android');
  try {
    return await sources
        .build()
        .firstWhere((source) => source.key == 'messages')
        .load(cursor);
  } finally {
    sources.close();
  }
}

/// Main-app pair invitations are 3011 on gentingsys. Concept 5.2.9 uses
/// private-message type 273 with a structured jump payload (yd.l).
/// Prefer the actual message's type over transport-envelope metadata, just as
/// the history codec does for private messages.
NoticeTarget? kugouInvitationTarget(Map<String, dynamic> row) {
  final message = noticeMap(row['message']);
  if ('${row['tag']}'.startsWith('chat:') &&
      '${message['msgtype'] ?? row['msgtype']}' == '273') {
    final content = noticeMap(message['data']);
    final jump = noticeMap((content.isEmpty ? message : content)['jump']);
    final room = NoticeTarget.identifier(jump['room_id']);
    final inviter = NoticeTarget.identifier(jump['uid']);
    if (room.isEmpty || inviter.isEmpty) return null;
    return NoticeTarget.fromJson({
      'kind': 'togetherInvitation',
      'id': inviter,
      'name': jump['nick_name'],
      'roomId': room,
      'eventId': 'concept1012:$room',
      'category': 'interaction',
    });
  }
  if ('${row['tag']}'.toLowerCase() != 'gentingsys' ||
      '${message['msgtype'] ?? row['msgtype']}' != '3011' ||
      '${message['live_mode']}' != '1') {
    return null;
  }
  final target = NoticeTarget.fromJson({
    'kind': 'togetherInvitation',
    'id': message['invitor'],
    'name': message['invitor_name'],
    'roomId': message['roomid'],
    'eventId': message['eid'],
    'category': 'interaction',
  });
  return target.kind == NoticeTargetKind.togetherInvitation ? target : null;
}

NoticeFeed parseKugouInvitationFeed(
  Map<String, dynamic> payload,
  String ownerId,
) {
  const tag = 'gentingsys';
  final events = <String, MusicNotice>{};
  final accepted = <Map<String, dynamic>>[];
  for (final row in noticeRows(payload['list'])) {
    final message = noticeMap(row['message']);
    // A dedicated tag-history response may omit its repeated tag. Live and
    // cached rows retain their explicit tag and are never relabelled here.
    final target = kugouInvitationTarget({...row, 'tag': row['tag'] ?? tag});
    if (target == null || target.id == ownerId) {
      continue;
    }
    accepted.add({...row, 'tag': row['tag'] ?? tag, 'message': message});
    // The same message can arrive through pull, poll and history. A later
    // invitation to the same still-open room has a new message ID and must be
    // eligible to alert again after an earlier invitation was dismissed.
    final messageId = NoticeTarget.identifier(row['msgid']);
    final id =
        'together:${target.roomId}:${target.eventId}'
        '${messageId.isEmpty ? '' : ':$messageId'}';
    events.putIfAbsent(
      id,
      () => MusicNotice(
        id: id,
        platform: MusicPlatform.kugou,
        kind: MusicNoticeKind.interaction,
        title: '${target.name.isEmpty ? '好友' : target.name}邀请你一起听',
        body: noticeText(message['songname']).isEmpty
            ? '打开邀请查看房间'
            : noticeText(message['songname']),
        time: _milliseconds(row['addtime'] ?? message['timestamp']),
        target: target,
      ),
    );
  }
  final ordered = events.values.toList()
    ..sort((a, b) => b.time.compareTo(a.time));
  return NoticeFeed('together-invitations', ordered, kugouRows: accepted);
}

NoticeTarget kugouNoticeTarget(
  Map<String, dynamic> row,
  Map<String, dynamic> message,
  MusicNoticeKind kind, {
  String ownerId = '',
}) {
  // Official FollowListen invitations are 3011 on gentingsys with live_mode=1.
  // Persist only the typed room identity. Reading/opening this notice does not
  // accept an invitation: the user still explicitly taps Join after status is
  // checked against the server's current creator and event id.
  final invitation = kugouInvitationTarget({...row, 'message': message});
  if (invitation != null) return invitation;
  if (kind == MusicNoticeKind.privateMessage) {
    final tag = NoticeTarget.messageTag(row['tag']);
    var peer = NoticeTarget.identifier(row['uid']);
    final ownLast = ownerId.isNotEmpty && peer == ownerId;
    if (ownLast || (peer.isEmpty && ownerId.isNotEmpty)) {
      final pair = RegExp(
        r'^chat:(\d+)_(\d+)$',
        caseSensitive: false,
      ).firstMatch(tag);
      if (pair != null && pair.group(1) == ownerId) {
        peer = NoticeTarget.identifier(pair.group(2));
      } else if (pair != null && pair.group(2) == ownerId) {
        peer = NoticeTarget.identifier(pair.group(1));
      } else {
        peer = '';
      }
    }
    return NoticeTarget.fromJson({
      'kind': 'conversation',
      'id': peer,
      'tag': tag,
      if (!ownLast) 'name': ?(message['title'] ?? message['nickname']),
      'category': kind.name,
    });
  }
  final content = noticeMap(message['content']);
  final resource = noticeMap(message['resource'] ?? content['resource']);
  final rawKind =
      '${resource['type'] ?? message['resource_type'] ?? content['resource_type'] ?? ''}';
  final id = NoticeTarget.identifier(
    resource['id'] ?? message['resource_id'] ?? content['resource_id'],
  );
  final comment = NoticeTarget.identifier(
    message['comment_id'] ?? content['comment_id'],
  );
  final section = kugouMessageSection(row);
  if (comment.isNotEmpty &&
      NoticeTarget.resourceKinds.contains(rawKind) &&
      id.isNotEmpty) {
    return NoticeTarget(
      kind: NoticeTargetKind.comment,
      id: comment,
      resourceId: id,
      resourceKind: rawKind,
      category: kind.name,
      section: section,
    );
  }
  final destination = switch (rawKind) {
    'song' => NoticeTargetKind.song,
    'album' => NoticeTargetKind.album,
    'playlist' => NoticeTargetKind.playlist,
    'artist' => NoticeTargetKind.artist,
    'user' => NoticeTargetKind.user,
    _ => NoticeTargetKind.category,
  };
  return NoticeTarget.fromJson({
    'kind': destination.name,
    'id': id,
    'hash': resource['hash'] ?? message['hash'] ?? content['hash'],
    'name': resource['name'] ?? message['title'],
    'category': kind.name,
    'section': section,
  });
}

/// Official MsgCommentEntity uses 504 for both replies and likes. Its
/// comment_id identifies the target, so its presence cannot classify a like
/// as a reply. Keep this decoder shared by notification routing and the inbox.
String kugouMessageSection(Map<String, dynamic> row) {
  final message = noticeMap(row['message']);
  final explicit = switch ('${message['category'] ?? row['category'] ?? ''}') {
    'like' || 'likes' => 'likes',
    'comment' || 'comments' => 'comments',
    'mention' || 'mentions' => 'mentions',
    _ => '',
  };
  if (explicit.isNotEmpty) return explicit;
  if ('${message['msgtype'] ?? row['msgtype']}' == '504') {
    return switch ('${message['opt_type']}') {
      '1' => 'comments',
      '2' => 'likes',
      _ => '',
    };
  }
  final content = noticeMap(message['content']);
  return NoticeTarget.identifier(
        message['comment_id'] ?? content['comment_id'],
      ).isEmpty
      ? ''
      : 'comments';
}

String kugouNoticeMessageBody(Object? value) => _messageBody(value);

/// Display message content, never a raw JSON envelope or its metadata fields.
String _messageBody(Object? value, [int depth = 0]) {
  if (depth > 4 || value == null) return '';
  if (value is String) {
    final decoded = noticeMap(value);
    if (decoded.isNotEmpty) return _messageBody(decoded, depth + 1);
    return noticeText(value);
  }
  final map = noticeMap(value);
  for (final key in [
    'text',
    'msg',
    'content',
    'message',
    'description',
    'alert',
    'summary',
    'sub_title',
    'preview',
    'msg_content',
  ]) {
    final body = _messageBody(map[key], depth + 1);
    if (body.isNotEmpty) return body;
  }
  return '';
}
