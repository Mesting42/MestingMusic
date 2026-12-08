import 'netease_conversation_visibility.dart';
import '../../../../shared/models/track.dart';
import '../netease_song_metadata.dart';
import 'netease_message_reads.dart';
import 'netease_message_counts.dart';
import 'netease_message_card.dart';
import 'netease_message_diagnostics.dart';
import '../../../../core/diagnostics/local_music_diagnostics.dart';
import '../../../../core/persistence/app_preferences.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../netease_music_repository.dart';
import '../together/together_invitation.dart';
import '../full/netease_upload_workflows.dart';
import '../../data/music_platform_api.dart';
import '../../platform_backend_providers.dart';

Map<String, dynamic> _map(Object? value) {
  if (value is String) {
    try {
      value = jsonDecode(value);
    } on FormatException {
      return {};
    }
  }
  return NeteaseMusicRepository.object(value);
}

class NeteasePerson {
  const NeteasePerson(
    this.id,
    this.name, [
    this.avatar = '',
    this.subtitle = '',
  ]);
  final String id, name, avatar, subtitle;
  factory NeteasePerson.parse(Object? value) {
    final row = _map(value);
    return NeteasePerson(
      '${row['userId'] ?? row['id'] ?? ''}',
      '${row['remarkName'] ?? row['nickname'] ?? row['name'] ?? '网易云用户'}',
      '${row['avatarUrl'] ?? row['avatar'] ?? ''}',
      NeteaseMusicRepository.clean(row['signature'] ?? row['description']),
    );
  }
}

/// Typed message parsing deliberately stops at the message boundary. A peer's
/// province, birthday and other account fields are never rendered as messages.
class NeteaseChatMessage {
  const NeteaseChatMessage({
    required this.id,
    required this.from,
    required this.to,
    required this.text,
    required this.time,
    this.image = '',
    this.link = '',
    this.resource = const {},
    this.card,
    this.diagnostics,
    this.sharedSong,
    this.sharedPlaylist,
    this.shareNote = '',
  });
  final String id, text, image, link;
  final NeteasePerson from, to;
  final DateTime time;
  final Map<String, dynamic> resource;
  final NeteaseMessageCard? card;
  final Track? sharedSong;
  final ({String id, String title, String cover})? sharedPlaylist;
  final String shareNote;
  final NeteaseMessageDiagnostics? diagnostics;

  String? get togetherInvitationText {
    if (NeteaseTogetherInvitation.parse(link) != null) return link;
    return NeteaseTogetherInvitation.parse(text) == null ? null : text;
  }

  bool isOutgoingTogetherInvitation(String self) =>
      self.isNotEmpty &&
      NeteaseTogetherInvitation.parse(togetherInvitationText ?? '')?.inviter ==
          self;

  String get togetherSongTitle =>
      RegExp(r'《([^》]+)》').firstMatch(text)?.group(1) ?? '';

  factory NeteaseChatMessage.parse(
    Map<String, dynamic> row, {
    NeteaseChatShare? sentShare,
  }) {
    final legacy = _map(row['msg'] ?? row['lastMsg']);
    final modern = _map(row['msgBody'] ?? row['body']);
    final modernContent = {
      ...modern,
      ..._map(modern['body'] ?? modern['msgBody']),
    };
    // A legacy compatibility sentence must not hide a modern text/image body.
    // Cards inspect both envelopes instead of discarding one at this boundary.
    final content =
        modernContent.isNotEmpty &&
            (legacy.isEmpty ||
                NeteaseMessageCard.isCompatibilityText(
                  '${legacy['msg'] ?? ''}',
                ))
        ? modernContent
        : legacy;
    final card = NeteaseMessageCard.parse(
      NeteaseMessageCard.messageEnvelope(row),
    );
    final pic = _map(
      content['picInfo'] ?? content['picinfo'] ?? content['pic'],
    );
    final image =
        '${pic['picUrl'] ?? pic['url'] ?? content['picUrl'] ?? content['imageUrl'] ?? ''}';
    // Distinguish the song resource from its optional message text. Only
    // an actual row returned by the send endpoint can inherit submitted data.
    final combined = <String, dynamic>{...legacy, ...modernContent};
    final resource = _map(combined['resource']);
    final kind = '${content['type'] ?? resource['type'] ?? row['type'] ?? ''}';
    var songRow = _map(combined['song'] ?? resource['song']);
    if (songRow.isEmpty && kind == 'song') {
      songRow = {
        ...resource,
        'id': resource['id'] ?? combined['id'] ?? combined['resourceId'],
        'name': resource['name'] ?? combined['title'],
      };
    }
    final fallback = sentShare?.kind == 'song' ? sentShare : null;
    final wireTrack = NeteaseMusicRepository.track(songRow);
    final submittedSong =
        fallback?.track ??
        (fallback == null
            ? null
            : NeteaseMusicRepository.track({
                'id': fallback.id,
                'name': fallback.name,
              }));
    final sharedSong = wireTrack?.title.isNotEmpty == true
        ? wireTrack
        : submittedSong ?? wireTrack;
    final playlist = _map(combined['playlist'] ?? resource['playlist']);
    final playlistShare = sentShare?.kind == 'playlist' ? sentShare : null;
    final playlistId =
        '${playlist['id'] ?? (kind == 'playlist' ? resource['id'] ?? combined['id'] ?? combined['resourceId'] : null) ?? playlistShare?.id ?? ''}';
    final sharedPlaylist = RegExp(r'^\d+$').hasMatch(playlistId)
        ? (
            id: playlistId,
            title:
                '${playlist['name'] ?? resource['name'] ?? combined['title'] ?? playlistShare?.name ?? '查看分享歌单'}',
            cover: [
              neteaseArtwork(playlist),
              neteaseArtwork(resource),
              neteaseArtwork(combined),
              playlistShare?.cover ?? '',
            ].firstWhere((uri) => uri.isNotEmpty, orElse: () => ''),
          )
        : null;
    final res = songRow.isNotEmpty
        ? songRow
        : _map(content['playlist'] ?? content['album'] ?? content['mv']);
    final raw = row['msg'];
    final note = '${content['msg'] ?? content['message'] ?? ''}'.trim();
    final text = [
      note,
      '${content['title'] ?? res['name'] ?? ''}'.trim(),
      if (content.isEmpty && raw is String) raw.trim(),
      image.isNotEmpty ? '[图片]' : '[分享内容]',
    ].firstWhere((value) => value.isNotEmpty);
    return NeteaseChatMessage(
      id: '${row['id'] ?? row['msgId'] ?? row['time'] ?? ''}',
      from: NeteasePerson.parse(row['fromUser']),
      to: NeteasePerson.parse(row['toUser']),
      text: sharedSong != null
          ? '[歌曲] ${sharedSong.title.isEmpty ? '查看分享歌曲' : sharedSong.title}'
          : sharedPlaylist != null
          ? '[歌单] ${sharedPlaylist.title}'
          : card?.summary ?? text,
      sharedSong: sharedSong,
      sharedPlaylist: sharedPlaylist,
      shareNote: sharedSong == null && sharedPlaylist == null ? '' : note,
      image: image,
      link: '${content['url'] ?? content['linkUrl'] ?? ''}',
      resource: res,
      card: card,
      diagnostics:
          card == null &&
              (NeteaseMessageCard.isCompatibilityText(text) || text == '[分享内容]')
          ? NeteaseMessageDiagnostics.fromRow(row)
          : null,
      time: DateTime.fromMillisecondsSinceEpoch(
        int.tryParse('${row['time'] ?? row['lastMsgTime']}') ?? 0,
      ),
    );
  }
}

class NeteaseConversation {
  const NeteaseConversation(this.peer, this.last, this.unread);
  final NeteasePerson peer;
  final NeteaseChatMessage last;
  final int unread;
  factory NeteaseConversation.parse(Map<String, dynamic> row, String self) {
    final content = _map(row['lastMsg'] ?? row['msg']);
    final last = NeteaseChatMessage.parse({
      ...row,
      'msg': row['lastMsg'] ?? row['msg'],
      'time': row['lastMsgTime'] ?? row['time'],
      // If the message supplies a sender, prefer it to the summary envelope.
      if (NeteasePerson.parse(content['fromUser']).id.isNotEmpty)
        'fromUser': content['fromUser'],
      if (NeteasePerson.parse(content['toUser']).id.isNotEmpty)
        'toUser': content['toUser'],
    });
    final peer = last.from.id == self ? last.to : last.from;
    return NeteaseConversation(
      peer,
      last,
      int.tryParse('${row['newMsgCount'] ?? row['unreadCount'] ?? 0}') ?? 0,
    );
  }
}

enum NeteaseNoticeKind { fans, comments, mentions, notices }

class NeteaseChatShare {
  const NeteaseChatShare(
    this.kind,
    this.id,
    this.name, {
    this.track,
    this.cover = '',
  });
  final String kind, id, name, cover;
  final Track? track;
}

class NeteaseMessageNotice {
  const NeteaseMessageNotice(
    this.id,
    this.person,
    this.text,
    this.time, {
    this.resourceId = '',
    this.resourceType = '',
    this.threadId = '',
    this.commentId = '',
    this.eventId = '',
  });
  final String id, text, resourceId, resourceType, threadId, commentId, eventId;
  final NeteasePerson person;
  final DateTime time;
  factory NeteaseMessageNotice.parse(
    Map<String, dynamic> row,
    NeteaseNoticeKind kind,
  ) {
    final notice = _map(row['notice'] ?? row['json']);
    final comment = _map(row['comment'] ?? notice['comment']);
    final resource = _map(row['resource'] ?? notice['resource']);
    final event = _map(row['event'] ?? notice['event']);
    final person = NeteasePerson.parse(
      row['user'] ?? notice['user'] ?? comment['user'] ?? row,
    );
    final text =
        '${row['content'] ?? comment['content'] ?? notice['content'] ?? notice['msg'] ?? event['msg'] ?? row['title'] ?? notice['title'] ?? (kind == NeteaseNoticeKind.fans ? '${person.name}关注了你' : '查看消息详情')}';
    return NeteaseMessageNotice(
      '${row['id'] ?? row['commentId'] ?? person.id}',
      person,
      text,
      DateTime.fromMillisecondsSinceEpoch(
        int.tryParse('${row['time'] ?? notice['time']}') ?? 0,
      ),
      resourceId: '${resource['id'] ?? row['resourceId'] ?? ''}',
      resourceType: '${resource['type'] ?? row['resourceType'] ?? ''}',
      threadId:
          '${row['threadId'] ?? comment['threadId'] ?? notice['threadId'] ?? resource['threadId'] ?? ''}',
      commentId: '${row['commentId'] ?? comment['commentId'] ?? ''}',
      eventId: '${event['id'] ?? row['eventId'] ?? ''}',
    );
  }
}

final neteaseMessagesRepositoryProvider = Provider<NeteaseMessagesRepository>((
  ref,
) {
  final music = ref.watch(neteaseMusicRepositoryProvider);
  final prefs = ref.watch(sharedPreferencesProvider);
  final key = 'netease_message_read_v1:${music.api.session?.userId ?? "guest"}';
  Map<String, int> seen = {};
  try {
    seen = Map<String, int>.from(
      jsonDecode(prefs.getString(key) ?? '{}') as Map,
    );
  } catch (_) {
    /* Bad cursors never hide messages. */
  }
  final reads = NeteaseMessageReads(
    restored: seen,
    persist: (value) async {
      await prefs.setString(key, jsonEncode(value));
    },
  );
  final hiddenKey =
      'netease_message_hidden_v1:${music.api.session?.userId ?? "guest"}';
  Map<String, int> hidden = {};
  try {
    hidden = Map<String, int>.from(
      jsonDecode(prefs.getString(hiddenKey) ?? '{}') as Map,
    );
  } catch (_) {
    /* Invalid removal data cannot hide any inbox row. */
  }
  final visibility = NeteaseConversationVisibility(
    restored: hidden,
    persist: (value) async {
      if (!await prefs.setString(hiddenKey, jsonEncode(value))) {
        throw StateError('无法保存会话列表，请重试');
      }
    },
  );
  final repository = NeteaseMessagesRepository(
    music,
    reads: reads,
    visibility: visibility,
  );
  ref.onDispose(repository.dispose);
  return repository;
});

final neteaseMessageReadRevisionProvider = StreamProvider<int>((ref) {
  final repository = ref.watch(neteaseMessagesRepositoryProvider);
  return Stream<int>.multi((sink) {
    var revision = 0;
    sink.add(revision);
    final a = repository.reads.changes.listen((_) => sink.add(++revision));
    final b = repository.changes.listen((_) => sink.add(++revision));
    sink.onCancel = () async {
      await a.cancel();
      await b.cancel();
    };
  });
});

/// Every operation uses the account snapshot retained by the music repository.
/// Sends are explicit, single attempts; failed requests are reconciled by
/// reading history before the UI permits a deliberate resend.
class NeteaseMessagesRepository {
  NeteaseMessagesRepository(
    this.music, {
    NeteaseMessageReads? reads,
    NeteaseConversationVisibility? visibility,
  }) : reads = reads ?? NeteaseMessageReads(),
       visibility = visibility ?? NeteaseConversationVisibility();
  final NeteaseMusicRepository music;
  final NeteaseMessageReads reads;
  final NeteaseConversationVisibility visibility;
  final _rawConversations = <String, NeteaseConversation>{};
  final _ignoredInviteUnread = <String, int>{};
  final _recentChats = <String, List<NeteaseChatMessage>>{};
  final _invitationTracks = <String, Future<Track?>>{};
  List<NeteaseConversation>? _cachedInbox;
  Map<String, int> _cachedCounts = const {};

  // The provider owns this bounded memory cache for the current credential.
  // A different login gets a fresh repository and no previous account data.
  List<NeteaseConversation>? get cachedInbox => _cachedInbox;
  Map<String, int> get cachedCounts => _cachedCounts;

  List<NeteaseChatMessage>? cachedChat(String peer) {
    final rows = _recentChats.remove(peer);
    if (rows != null) _recentChats[peer] = rows;
    return rows;
  }

  void rememberChat(String peer, Iterable<NeteaseChatMessage> rows) {
    _recentChats.remove(peer);
    _recentChats[peer] = List.unmodifiable(rows.take(30));
    if (_recentChats.length > 24) _recentChats.remove(_recentChats.keys.first);
  }

  void rememberCounts(Map<String, int> counts) {
    _cachedCounts = Map.unmodifiable(counts);
  }

  final _updates = StreamController<void>.broadcast();
  Stream<void> get changes => _updates.stream;
  int get knownRawPrivateUnread => _rawConversations.values.fold(
    0,
    (sum, c) => sum + c.unread.clamp(0, 2147483647),
  );
  void dispose() {
    _cachedInbox = null;
    _cachedCounts = const {};
    _recentChats.clear();
    _invitationTracks.clear();
    _ignoredInviteUnread.clear();
    reads.close();
    unawaited(_updates.close());
  }

  bool isConversationHidden(NeteaseConversation conversation) =>
      visibility.hides(conversation.peer.id, conversation.last.time);

  /// Snapshot timestamps protect messages arriving during a bulk operation.
  void markConversationsRead(Iterable<NeteaseConversation> conversations) {
    check();
    for (final conversation in conversations) {
      reads.displayed(conversation.peer.id, conversation.last.time);
    }
    _updates.add(null);
  }

  Future<void> removeConversations(
    Iterable<NeteaseConversation> conversations,
  ) async {
    check();
    final selected = conversations.toList(growable: false);
    await visibility.remove({
      for (final row in selected)
        row.peer.id: row.last.time.millisecondsSinceEpoch,
    });
    check();
    markConversationsRead(selected);
  }

  NeteaseConversation visibleConversation(NeteaseConversation value) =>
      NeteaseConversation(
        value.peer,
        value.last,
        reads.includes(value.peer.id, value.last.time)
            ? 0
            : (value.unread -
                      (value.last.isOutgoingTogetherInvitation(self)
                          ? _ignoredInviteUnread[value.peer.id] ?? 0
                          : 0))
                  .clamp(0, 2147483647),
      );
  Map<String, int> visibleCounts(Map<String, int> raw) {
    var suppressed = 0;
    var knownVisible = 0;
    for (final raw in _rawConversations.values) {
      final visible = isConversationHidden(raw)
          ? 0
          : visibleConversation(raw).unread;
      suppressed += raw.unread.clamp(0, 2147483647) - visible;
      knownVisible += visible;
    }
    final serverVisible = ((raw['privateMsgCount'] ?? 0) - suppressed).clamp(
      0,
      2147483647,
    );
    return {
      ...raw,
      // The entry and message list must agree. A missing/failed total endpoint
      // cannot erase unread messages that the same account just returned.
      'privateMsgCount': knownVisible > serverVisible
          ? knownVisible
          : serverVisible,
    };
  }

  String get self => music.api.session?.userId ?? '';
  void check() {
    if (music.credential == null ||
        music.api.session?.credentialId != music.credential) {
      throw const MusicPlatformException('账号已变化，请重新打开我的消息');
    }
  }

  Future<Map<String, dynamic>> _request(
    String path,
    Map<String, Object?> data, {
    bool weapi = true,
    bool mobileMessages = false,
  }) {
    check();
    return music.api.request(
      path,
      data,
      weapi: weapi,
      expectedCredential: music.credential,
      mobileMessages: mobileMessages,
    );
  }

  /// Reads the inbox without changing its display or read state.
  Future<List<NeteaseConversation>> peekConversations([int offset = 0]) async {
    final r = await _request(
      '/api/msg/private/users',
      {'offset': offset, 'limit': 30, 'total': 'true'},
      weapi: false,
      mobileMessages: true,
    );
    check();
    return NeteaseMusicRepository.rows(r['msgs'] ?? _map(r['data'])['msgs'])
        .map((row) => NeteaseConversation.parse(row, self))
        .where((c) => c.peer.id.isNotEmpty)
        .toList();
  }

  Future<Track?> invitationTrack(String id) {
    final songId = int.tryParse(id);
    if (songId == null || songId <= 0 || '$songId' != id) {
      return Future.value();
    }
    final cached = _invitationTracks[id];
    if (cached != null) return cached;
    if (_invitationTracks.length >= 48) {
      _invitationTracks.remove(_invitationTracks.keys.first);
    }
    late final Future<Track?> request;
    request = Future<Track?>(() async {
      try {
        check();
        final result = await music.call('/song/detail', {
          // The catalogue adapter serializes the ID list into the wire format.
          'ids': [songId],
        });
        check();
        final row = NeteaseMusicRepository.rows(
          result['songs'] ?? _map(result['data'])['songs'],
        ).where((row) => row['id'].toString() == id).firstOrNull;
        if (row != null) return NeteaseMusicRepository.track(row);
      } on Exception {
        // A cover lookup must never hide the underlying invitation.
      }
      if (identical(_invitationTracks[id], request)) {
        _invitationTracks.remove(id);
      }
      return null;
    });
    _invitationTracks[id] = request;
    return request;
  }

  Future<List<NeteaseConversation>> conversations([int offset = 0]) async {
    final rows = await peekConversations(offset);
    // A sent invitation can be counted in the last-message summary. Discount
    // only that outgoing entry and any already reconciled count. Keep earlier
    // incoming unread messages and never advance the conversation's read cursor.
    final ignored = <String, int>{};
    for (final value in rows) {
      if (value.unread <= 0 || !value.last.isOutgoingTogetherInvitation(self)) {
        continue;
      }
      final previous = _rawConversations[value.peer.id];
      final retained = previous == null
          ? 0
          : visibleConversation(previous).unread;
      final previousIgnored = previous == null ? 0 : previous.unread - retained;
      final sameMessage =
          previous?.last.time == value.last.time &&
          previous?.last.id == value.last.id &&
          previous?.last.text == value.last.text;
      final excess = (value.unread - retained).clamp(0, value.unread);
      var count = (previousIgnored + (sameMessage ? 0 : 1)).clamp(0, excess);
      if (count < excess) {
        try {
          final messages = await history(
            value.peer.id,
          ).timeout(const Duration(seconds: 2));
          final sorted =
              messages
                  .where((row) => !row.time.isAfter(value.last.time))
                  .toList()
                ..sort((a, b) => b.time.compareTo(a.time));
          // Only the consecutive outgoing invitations alongside this summary
          // explain extra counts. An incoming message ends that sequence.
          final sent = sorted
              .takeWhile((row) => row.isOutgoingTogetherInvitation(self))
              .map(
                (row) => row.id.isNotEmpty
                    ? row.id
                    : '${row.time.millisecondsSinceEpoch}:${row.togetherInvitationText}',
              )
              .toSet()
              .length;
          count = sent.clamp(count, excess);
        } on Exception {
          // Retain counts whose sender could not be verified.
        }
      }
      ignored[value.peer.id] = count;
    }
    check();
    if (offset == 0) {
      _rawConversations.clear();
      _ignoredInviteUnread.clear();
      _cachedInbox = List.unmodifiable(rows);
    }
    for (final value in rows) {
      _rawConversations[value.peer.id] = value;
      _ignoredInviteUnread.remove(value.peer.id);
    }
    _ignoredInviteUnread.addAll(ignored);
    if (!_updates.isClosed) _updates.add(null);
    LocalMusicDiagnostics.record('messages.conversations', {
      'rows': rows.length,
      'knownUnread': knownRawPrivateUnread,
    });
    return rows;
  }

  Future<List<NeteaseChatMessage>> history(
    String peer, [
    int before = 0,
  ]) async {
    final r = await _request(
      '/api/msg/private/history',
      {'userId': peer, 'limit': 30, 'time': before, 'total': 'true'},
      weapi: false,
      mobileMessages: true,
    );
    return NeteaseMusicRepository.rows(
      r['msgs'] ?? _map(r['data'])['msgs'],
    ).map(NeteaseChatMessage.parse).toList();
  }

  Future<Map<String, int>> counts() async {
    final r = await _request('/api/pl/count', {});
    LocalMusicDiagnostics.record('messages.count_schema', {
      'fields': {
        for (final e in r.entries) e.key: e.value?.runtimeType.toString(),
      },
      'dataFields': {
        for (final e in _map(r['data']).entries)
          e.key: e.value?.runtimeType.toString(),
      },
    });
    final parsed = parseNeteaseMessageCounts(r);
    LocalMusicDiagnostics.record('messages.count_values', parsed);
    return parsed;
  }

  Future<List<NeteasePerson>> friends([int offset = 0]) async {
    final r = await music.call('/user/follows', {
      'uid': self,
      'offset': offset,
      'limit': 50,
    });
    return NeteaseMusicRepository.rows(
      r['follow'],
    ).map(NeteasePerson.parse).toList();
  }

  Future<List<NeteaseMessageNotice>> notices(
    NeteaseNoticeKind kind, [
    int before = -1,
    int offset = 0,
  ]) async {
    final path = switch (kind) {
      NeteaseNoticeKind.fans => '/api/user/getfolloweds/$self',
      NeteaseNoticeKind.comments => '/api/v1/user/comments/$self',
      NeteaseNoticeKind.mentions => '/api/forwards/get',
      NeteaseNoticeKind.notices => '/api/msg/notices',
    };
    final data = switch (kind) {
      NeteaseNoticeKind.fans => <String, Object?>{
        'userId': self,
        'limit': 30,
        'offset': offset,
        'time': '0',
        'getcounts': 'true',
      },
      NeteaseNoticeKind.comments => <String, Object?>{
        'uid': self,
        'limit': 30,
        'beforeTime': before,
        'total': 'true',
      },
      NeteaseNoticeKind.mentions => <String, Object?>{
        'limit': 30,
        'offset': offset,
        'total': 'true',
      },
      NeteaseNoticeKind.notices => <String, Object?>{
        'limit': 30,
        'time': before,
      },
    };
    final r = await _request(path, data, weapi: kind != NeteaseNoticeKind.fans);
    final rows =
        r['comments'] ?? r['forwards'] ?? r['notices'] ?? r['followeds'];
    return NeteaseMusicRepository.rows(
      rows,
    ).map((r) => NeteaseMessageNotice.parse(r, kind)).toList();
  }

  Future<List<NeteaseChatMessage>> sendText(String peer, String text) =>
      _send(peer, {'type': 'text', 'msg': text});
  Future<List<NeteaseChatMessage>> sendResource(
    String peer,
    NeteaseChatShare share,
    String text,
  ) {
    if (!{'song', 'album', 'playlist'}.contains(share.kind) ||
        !RegExp(r'^\d+$').hasMatch(share.id)) {
      throw const MusicPlatformException('请选择要分享的歌曲、专辑或歌单');
    }
    return _send(peer, {
      'type': share.kind,
      'id': share.id,
      'msg': text,
    }, sentShare: share);
  }

  Future<List<NeteaseChatMessage>> sendPicture(
    String peer,
    Uint8List bytes,
    int width,
    int height,
  ) async {
    check();
    final uploaded = await NeteaseUploadWorkflows(
      music.api,
      music.credential!,
    ).chatPicture(bytes);
    check();
    return _send(peer, {
      'type': 'pic',
      'picinfo': jsonEncode({
        'picIdStr': uploaded.id,
        'width': width,
        'height': height,
        'format': uploaded.format,
        'type': 0,
      }),
    });
  }

  Future<List<NeteaseChatMessage>> _send(
    String peer,
    Map<String, Object?> body, {
    NeteaseChatShare? sentShare,
  }) async {
    if (!RegExp(r'^\d+$').hasMatch(peer) || peer == self) {
      throw const MusicPlatformException('请选择有效的收件人');
    }
    final r = await _request('/api/msg/private/send', {
      ...body,
      'userIds': jsonEncode([int.parse(peer)]),
    }, weapi: false);
    if ((r['sendblacklist'] as List? ?? const []).isNotEmpty ||
        (r['blacklist'] as List? ?? const []).isNotEmpty) {
      throw const MusicPlatformException('对方暂时无法接收此消息，请核对好友关系');
    }
    return NeteaseMusicRepository.rows(r['newMsgs'])
        .map((row) => NeteaseChatMessage.parse(row, sentShare: sentShare))
        .toList();
  }
}
