import 'dart:async';

import '../../core/network/kugou_playback_diagnostics.dart';
import '../../shared/models/track.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/data/kugou_social_api.dart';
import '../music_platform/data/kugou_social_repository.dart';
import '../music_platform/data/platform_catalog.dart';
import '../music_platform/domain/kugou_chat_content.dart';
import '../music_platform/domain/platform_session.dart';
import '../notifications/kugou_notice_history.dart';
import '../notifications/kugou_conversation_history.dart';
import '../notifications/notification_models.dart';
import '../notifications/notification_sources.dart';
import '../notifications/notification_target.dart';
import 'together_models.dart';
import 'kugou_friend_session_state.dart';
import 'kugou_room_wire_diagnostics.dart';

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

/// One complete service playlist. Player snapshots contain playback rights for
/// nearby songs, so they cannot be used as the room's ordered queue.
class KugouFriendPlaylist {
  const KugouFriendPlaylist(this.songs, this.version);
  final List<TogetherSong> songs;
  final String version;
}

/// Keep a confirmed room recoverable if a later playlist batch is rejected or
/// its receipt is lost. The caller must retain this room and report the failure.
class KugouFriendPlaylistFailure implements Exception {
  const KugouFriendPlaylistFailure(this.room, this.failure);
  final KugouFriendRoom room;
  final Object failure;
}

class KugouFriendInvitation {
  const KugouFriendInvitation(
    this.inviter,
    this.roomId,
    this.eventId,
    this.song, {
    this.artist = '',
    this.cover = '',
    this.time = 0,
    this.recordingId = '',
  });
  final KugouContact inviter;
  final int roomId;
  final String eventId, song, artist, cover;
  final int time;
  final String recordingId;

  KugouFriendInvitation withRecording(TogetherSong recording) =>
      KugouFriendInvitation(
        inviter,
        roomId,
        eventId,
        recording.title.isEmpty ? song : recording.title,
        artist: recording.artist.isEmpty ? artist : recording.artist,
        cover: recording.cover.isEmpty ? cover : recording.cover,
        time: time,
        recordingId: recording.mixId.isEmpty ? recordingId : recording.mixId,
      );

  /// Chat bubbles receive a parsed message, not its original wire envelope.
  /// Keep the verified tag so Concept invitations retain their transport.
  static KugouFriendInvitation? fromMessage(KugouNoticeChatMessage message) {
    final payload = message.togetherInvitation;
    if (payload == null) return null;
    return decode({
      'tag': message.tag.isEmpty ? 'gentingsys' : message.tag,
      'message': payload,
      'addtime': message.time,
    });
  }

  static KugouFriendInvitation? fromTarget(NoticeTarget target) {
    if (target.kind != NoticeTargetKind.togetherInvitation) return null;
    final room = int.tryParse(target.roomId);
    if (room == null ||
        room <= 0 ||
        target.id.isEmpty ||
        target.eventId.isEmpty) {
      return null;
    }
    return KugouFriendInvitation(
      KugouContact(id: target.id, name: target.name),
      room,
      target.eventId,
      '',
    );
  }

  /// The Android client reads 3011 from the gentingsys tag. Other system
  /// messages must never be interpreted as an invitation or played.
  static KugouFriendInvitation? decode(Map<String, dynamic> row) {
    final message = noticeMap(row['message']);
    final target = kugouInvitationTarget({
      ...row,
      'tag': row['tag'] ?? 'gentingsys',
    });
    if (target == null) return null;
    if (target.eventId.startsWith('concept1012:')) {
      final nested = noticeMap(message['data']);
      final content = nested.isEmpty ? message : nested;
      final jump = noticeMap(content['jump']);
      final contact = KugouContact.fromJson({
        'userid': target.id,
        'nickname': target.name,
        'pic': jump['user_pic'] ?? content['cover'],
      });
      final id = int.tryParse(target.roomId);
      if (contact == null || id == null || id <= 0) return null;
      final stamp =
          int.tryParse('${row['addtime'] ?? content['timestamp']}') ?? 0;
      final recording = TogetherSong.fromJson(
        noticeMap(content['song_info'] ?? jump['song_info']),
      );
      return KugouFriendInvitation(
        contact,
        id,
        target.eventId,
        recording.title.isEmpty
            ? noticeText(content['title'])
            : recording.title,
        recordingId: NoticeTarget.identifier(recording.mixId),
        artist: recording.artist,
        cover: recording.cover.isEmpty
            ? PlatformSession.picture(content['sizable_cover'])
            : recording.cover,
        time: stamp < 100000000000 ? stamp * 1000 : stamp,
      );
    }
    final room = int.tryParse(target.roomId);
    final eid = target.eventId;
    final contact = KugouContact.fromJson({
      'userid': message['invitor'],
      'nickname': message['invitor_name'],
      'img': message['invitor_img'],
      'gender': message['invitor_gender'],
    });
    if (room == null || room <= 0 || contact == null || eid.isEmpty) {
      return null;
    }
    final stamp =
        int.tryParse('${row['addtime'] ?? message['timestamp']}') ?? 0;
    return KugouFriendInvitation(
      contact,
      room,
      eid,
      noticeText(message['songname']),
      artist: noticeText(message['singername']),
      cover: PlatformSession.picture(message['sizable_cover']),
      time: stamp < 100000000000 ? stamp * 1000 : stamp,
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
  const KugouFriendListenRepository(
    this.api,
    this.owner, {
    this.roomHints,
    this.roomMessages,
  });
  final KugouSocialApi api;
  final PlatformSession owner;

  /// Supplemental display data never changes the trusted invitation identity.
  Future<KugouFriendInvitation> invitationPreview(
    KugouFriendInvitation invitation,
  ) async => invitation;

  /// Existing account history is a hint source, not an active-room registry.
  /// The callback reads only accepted local rows; all candidates are checked
  /// again against the official room and current membership below.
  final Future<List<Map<String, dynamic>>> Function()? roomHints;

  /// Accepted rows from the account's live/synchronised message store. Keep
  /// this exact-tag lookup separate from the bounded recovery hint search.
  final Future<List<Map<String, dynamic>>> Function(String tag)? roomMessages;

  /// Keep the proven initial batch size. Longer queues are finalized through
  /// the native versioned music/add contract instead of being discarded.
  static const maximumInitialSongs = 41;
  static const _historyPageSize = 20;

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
  ) async {
    if (kugouPlaybackDiagnosticsEnabled) {
      traceKugouRoomWire(route, fields, null, completed: false);
    }
    final response = noticeMap(await api.listen(route, owner, fields: fields));
    if (kugouPlaybackDiagnosticsEnabled) {
      traceKugouRoomWire(route, fields, response, completed: true);
    }
    return response;
  }

  Future<List<Track>> initialRecommendations(int limit) async {
    final canceled = Completer<void>();
    try {
      final response = await api
          .roomDiscovery(owner, limit: limit, abortTrigger: canceled.future)
          .timeout(const Duration(seconds: 3));
      return PlatformCatalog.tracks(noticeMap(response)['song_info_list']);
    } finally {
      canceled.complete();
    }
  }

  Future<KugouFriendRoom> create(
    TogetherSong song,
    Duration position,
    bool playing, {
    List<TogetherSong> preceding = const [],
    List<TogetherSong> following = const [],
  }) async {
    final audio = _initialAudio(song);
    if (audio == null) {
      throw const KugouOfficialException('当前歌曲缺少酷狗录音编号');
    }
    final allAudios = [
      for (final track in preceding) ?_initialAudio(track),
      audio,
      for (final track in following) ?_initialAudio(track),
    ];
    final seen = <String>{};
    final audios = allAudios
        .where((row) => seen.add('${row['hash']}:${row['audio_id']}'))
        .toList(growable: false);
    final initial = audios.take(maximumInitialSongs).toList(growable: false);
    final complete = initial.length == audios.length;
    final progress = {
      'hash': audio['hash'],
      'album_audio_id': audio['audio_id'],
      'progress': position.isNegative
          ? 0
          : (position.inMilliseconds / 1000).round(),
      'play_mode': 1,
      'pause': playing ? 1 : 2,
      'song_list_name': '播放队列',
    };
    final data = await _post(KugouSocialRoute.createRoom, {
      // el1.e.H omits progress until the final batch. el1.e.b then appends with
      // action=2 and chains each acknowledged list_version.
      'sendall': complete ? 1 : 0,
      'subver': 0,
      'supports': 2,
      'name': '',
      'live_mode': 1,
      'room_type': 1,
      'source': 0,
      'source_details': const {},
      if (complete) 'progress_info': progress,
      'audios': initial,
    });
    final id = int.tryParse('${data['roomid']}');
    final eid = noticeText(data['eid']);
    if (id == null || id <= 0 || eid.isEmpty) {
      throw const KugouOfficialException('酷狗未确认双人会话已创建');
    }
    var created = KugouFriendRoom(
      id: id,
      eventId: eid,
      ownerId: owner.userId,
      listVersion: noticeText(data['list_version']),
    );
    final reused = int.tryParse('${data['is_prev']}') == 1;
    try {
      // Honor an explicit service capacity. Never label an unfinished room as
      // ready when the selected queue exceeds that capacity.
      final capacity = int.tryParse('${data['max_s_cnt']}');
      if (capacity != null && capacity > 0 && audios.length > capacity) {
        throw const KugouOfficialException('当前播放队列超过酷狗房间可接收的歌曲数量');
      }
      final accepted = int.tryParse('${data['songscount']}');
      if (complete && !reused) {
        if (accepted != null && accepted != audios.length) {
          throw const KugouOfficialException('酷狗尚未完整确认初始房间歌单');
        }
        return created;
      }
      // Native init can return a pre-existing room. Replace that queue once
      // using action=3, then append the remaining batches using action=2.
      for (var offset = reused ? 0 : initial.length; offset < audios.length;) {
        final batch = audios
            .skip(offset)
            .take(maximumInitialSongs)
            .toList(growable: false);
        final last = offset + batch.length == audios.length;
        final version = await _appendAudios(
          created,
          batch,
          created.listVersion,
          complete: last,
          progress: last ? progress : null,
          action: reused && offset == 0 ? 3 : 2,
        );
        created = KugouFriendRoom(
          id: created.id,
          eventId: created.eventId,
          ownerId: created.ownerId,
          listVersion: version,
        );
        offset += batch.length;
      }
      return created;
    } on Object catch (failure, stack) {
      if (reused) throw KugouFriendPlaylistFailure(created, failure);
      // ed0.c.r0 closes a newly initialized room if its remaining queue cannot
      // be confirmed, before any invite is sent. A failed close keeps the room
      // hint recoverable instead of accidentally creating another room later.
      try {
        await leave(created);
      } on Object {
        throw KugouFriendPlaylistFailure(created, failure);
      }
      Error.throwWithStackTrace(failure, stack);
    }
  }

  /// Native yk1.t / yk1.z store recording identifiers as String.valueOf(long)
  /// before JSONObject serialization. Numeric JSON ids are a different wire
  /// contract, even when Dart can represent the same integer exactly.
  static Map<String, Object?>? _initialAudio(TogetherSong track) {
    final id = int.tryParse(track.mixId);
    if (id == null ||
        id <= 0 ||
        !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(track.hash)) {
      return null;
    }
    return {
      'hash': track.hash.toLowerCase(),
      'audio_id': '$id',
      'source': 0,
      'extend': const <String, Object?>{},
    };
  }

  Future<KugouFriendRoom> join(KugouFriendInvitation invitation) async {
    final id = invitation.roomId;
    final host = await invitationHost(invitation);
    if (host == null) {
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
      eventId: invitation.eventId,
      ownerId: host,
      listVersion: '',
    );
  }

  /// A read-only check used before presenting an invitation and repeated on
  /// explicit Join. A room id can be reused with a different event identity.
  Future<String?> invitationHost(KugouFriendInvitation invitation) async {
    final data = await _post(KugouSocialRoute.roomStatus, {
      'roomid': invitation.roomId,
      'req': 1,
    });
    final host = NoticeTarget.identifier(data['creator']);
    final eid = noticeText(data['eid']);
    if (host.isEmpty ||
        host != invitation.inviter.id ||
        eid != invitation.eventId ||
        '${data['status']}' != '1' ||
        '${data['room_type'] ?? data['live_mode']}' != '1') {
      return null;
    }
    return host;
  }

  Future<List<KugouFriendInvitation>> invitations({
    bool includeRemote = true,
  }) async {
    api.check(owner);
    // The official receiver is the ordinary message channel. Preserve its
    // accepted account-scoped rows even when tag history lags or is offline.
    final rows = <Map<String, dynamic>>[...?await roomHints?.call()];
    try {
      var before = '';
      for (var page = 0; includeRemote && page < 4; page++) {
        final payload = await readKugouNoticeHistoryPayload(
          NoticeAccount(owner),
          const NoticeTarget(
            kind: NoticeTargetKind.conversation,
            tag: 'gentingsys',
          ),
          before: before,
        );
        api.check(owner);
        final batch = noticeRows(payload['list']);
        rows.addAll(batch);
        if (batch.length < 30) break;
        final ids =
            batch
                .map((row) => BigInt.tryParse('${row['msgid']}'))
                .nonNulls
                .toList()
              ..sort();
        if (ids.isEmpty || ids.first.toString() == before) break;
        before = ids.first.toString();
      }
    } on Object {
      api.check(owner);
      // A cached room message is not necessarily an invitation. Only use the
      // fallback when it can actually populate this page.
      final cached = rows.map(KugouFriendInvitation.decode).nonNulls;
      if (!cached.any((invite) => invite.inviter.id != owner.userId)) {
        rethrow;
      }
    }
    api.check(owner);
    rows.sort((left, right) {
      final a = BigInt.tryParse('${left['msgid']}') ?? BigInt.zero;
      final b = BigInt.tryParse('${right['msgid']}') ?? BigInt.zero;
      return b.compareTo(a);
    });
    final seen = <String>{};
    return [
      for (final row in rows)
        if (KugouFriendInvitation.decode(row) case final invite?)
          if (invite.inviter.id != owner.userId &&
              seen.add(
                NoticeTarget.identifier(row['msgid']).isNotEmpty
                    ? '${row['msgid']}'
                    : '${invite.roomId}:${invite.eventId}:${invite.time}',
              ))
            invite,
    ];
  }

  /// Native startup (el1.e.J) validates its persisted LAST_ROOM_INFO with
  /// get_status and me_online. The service has no verified account-wide
  /// current-room discovery endpoint. On an upgrade without our own hint,
  /// bounded account histories offer an additional read-only recovery path.
  /// None of these reads creates a room or accepts an invitation.
  Future<KugouFriendRoom?> recover(KugouFriendRoom? remembered) async {
    api.check(owner);
    const maximumCandidates = 12;
    const maximumPages = 2;
    final checked = <int>{};
    var incomplete = false;
    var rememberedEnded = false;
    Object? unknown;

    Future<KugouFriendRoom?> inspect(int id) async {
      try {
        return await _recoverCandidate(id);
      } on Object catch (failure) {
        // One stale or unavailable candidate cannot hide a different valid
        // room. If none succeeds, retain uncertainty instead of clearing it.
        unknown ??= failure;
        return null;
      }
    }

    Future<KugouFriendRoom?> inspectRows(
      Iterable<Map<String, dynamic>> rows,
    ) async {
      final ids = <int>{};
      for (final row in rows) {
        final tag = _roomTag.firstMatch('${row['tag'] ?? ''}');
        final invitation = KugouFriendInvitation.decode(row);
        final id = int.tryParse(
          tag?.group(1) ??
              '${invitation?.roomId ?? row['roomId'] ?? row['roomid'] ?? ''}',
        );
        if (id != null && id > 0 && !checked.contains(id)) ids.add(id);
      }
      // Bound each batch so checking old rooms doesn't serialize one timeout
      // per entry or exhaust the entire budget on a single source.
      final limit = (maximumCandidates - checked.length).clamp(0, 4);
      if (ids.length > limit) incomplete = true;
      final candidates = ids.take(limit).toList();
      checked.addAll(candidates);
      final verified = await Future.wait(candidates.map(inspect));
      return verified.nonNulls.firstOrNull;
    }

    if (remembered != null) {
      checked.add(remembered.id);
      try {
        final found = await _recoverCandidate(remembered.id);
        if (found != null) return found;
        rememberedEnded = true;
      } on Object catch (failure) {
        unknown = failure;
      }
    }
    final hints = roomHints;
    if (hints != null) {
      try {
        final rows = await hints();
        api.check(owner);
        final found = await inspectRows(rows);
        if (found != null) return found;
      } on Object catch (failure) {
        unknown ??= failure;
      }
    }

    // A new account-wide pull can start with older records. Check recent
    // invitations on their dedicated tag before searching the full history.
    try {
      final data = noticeMap(await api.chatHistory(owner, 'gentingsys'));
      final raw = data['list'];
      if (raw is List) {
        final found = await inspectRows(_newestMessageRows(noticeRows(raw)));
        if (found != null) return found;
      }
    } on Object catch (failure) {
      unknown ??= failure;
    }

    // The full synchronizer retains genting tags as well as received system
    // invitations. It also covers a previous host who never received an invite.
    final messages = KugouConversationHistoryRepository(api.official);
    var cursor = '';
    var messagesComplete = false;
    for (var page = 0; page < maximumPages; page++) {
      try {
        final result = await messages.pull(owner, cursor: cursor);
        final rows = _newestMessageRows(result.messages);
        final found = await inspectRows(rows);
        if (found != null) return found;
        if (result.isEnd) {
          messagesComplete = true;
          break;
        }
        cursor = result.cursor;
      } on Object catch (failure) {
        unknown ??= failure;
        break;
      }
    }

    // Dated listening history can supply a room id even when its chat has no
    // service-retained rows. Older records still require current membership.
    var listeningComplete = false;
    for (var page = 1; page <= maximumPages; page++) {
      try {
        final result = await _historyPage(page);
        final found = await inspectRows(result.rows);
        if (found != null) return found;
        if (result.isEnd) {
          listeningComplete = true;
          break;
        }
      } on Object catch (failure) {
        unknown ??= failure;
        break;
      }
    }
    api.check(owner);
    if (unknown != null ||
        incomplete ||
        !messagesComplete ||
        !listeningComplete) {
      // A closed saved room remains closed even if later history reads fail.
      if (rememberedEnded) return null;
      final failure = unknown;
      if (failure is KugouOfficialException && failure.loginRequired) {
        throw failure;
      }
      throw const KugouOfficialException('暂时无法确认是否仍在一起听房间，请稍后重试');
    }
    return null;
  }

  static final _roomTag = RegExp(r'^genting:([1-9]\d{0,19})$');

  static List<Map<String, dynamic>> _newestMessageRows(
    Iterable<Map<String, dynamic>> rows,
  ) => rows.toList()
    ..sort((a, b) {
      final left = BigInt.tryParse('${a['msgid']}') ?? BigInt.zero;
      final right = BigInt.tryParse('${b['msgid']}') ?? BigInt.zero;
      return right.compareTo(left);
    });

  /// Revalidate one exact membership before switching rooms. A closed room or
  /// an explicit me_online=0 is stale local state; a failed read stays unknown
  /// and must not authorize leaving a different confirmed room.
  Future<KugouFriendRoom?> verifyMembership(KugouFriendRoom candidate) =>
      _recoverCandidate(candidate.id);

  Future<KugouFriendRoom?> _recoverCandidate(int id) async {
    final data =
        await _post(KugouSocialRoute.roomStatus, {
          'roomid': id,
          'req': 1,
        }).onError((Object failure, StackTrace stack) {
          if (failure is KugouOfficialException &&
              const {20004, 39007}.contains(failure.serviceCode)) {
            return <String, dynamic>{'status': 0};
          }
          Error.throwWithStackTrace(failure, stack);
        });
    final state = int.tryParse('${data['status']}');
    if (state != null && state != 1) return null;
    final type = int.tryParse('${data['room_type'] ?? data['live_mode']}');
    final online = int.tryParse('${data['me_online']}');
    if (type != null && type != 1 || online != null && online != 1) {
      return null;
    }
    final creator = NoticeTarget.identifier(data['creator']);
    final event = noticeText(data['eid']);
    if (state != 1 ||
        type == null ||
        online == null ||
        creator.isEmpty ||
        event.isEmpty ||
        data['roomid'] != null && '${data['roomid']}' != '$id') {
      throw const KugouOfficialException('酷狗暂未确认一起听房间状态');
    }
    final found = KugouFriendRoom(
      id: id,
      eventId: event,
      ownerId: creator,
      listVersion: noticeText(data['list_version']),
    );
    final users = await members(found);
    final current = users.where((user) => user.id == owner.userId).firstOrNull;
    if (current == null || current.roomStatus != 1) {
      throw const KugouOfficialException('酷狗暂未确认当前账号的房间成员状态');
    }
    final host = users.where((user) => user.id == creator).firstOrNull;
    if (host == null || host.roomStatus != 1) {
      throw const KugouOfficialException('酷狗暂未确认一起听房主状态');
    }
    return found;
  }

  Future<({bool? open, int? heartbeatSeconds, String? eventId})> status(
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
      eventId: noticeText(data['eid']).isEmpty ? null : noticeText(data['eid']),
    );
  }

  Future<KugouFriendHeartbeat> heartbeat(KugouFriendRoom room) async {
    final data = await _post(KugouSocialRoute.roomHeartbeat, {
      'roomid': room.id,
      'eid': room.eventId,
      'event': 1,
    });
    return KugouFriendHeartbeat.decode(data);
  }

  Future<bool> invite(KugouFriendRoom room, String to) async {
    final id = NoticeTarget.identifier(to);
    if (id.isEmpty || id == owner.userId) return false;
    final result = await _post(KugouSocialRoute.invite, {
      'roomid': room.id,
      'invite_ids': id,
    });
    // The gateway already validated the operation envelope. Some successful
    // responses omit cnt; an explicit zero still leaves delivery unconfirmed.
    final count = result['cnt'];
    return count == null || (int.tryParse('$count') ?? 0) > 0;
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
        ?KugouContact.fromJson({...row, 'room_status': row['status']}),
    ];
  }

  Future<List<KugouNoticeChatMessage>> chat(KugouFriendRoom room) async {
    api.check(owner);
    final tag = 'genting:${room.id}';
    final cached = roomMessages == null
        ? const <Map<String, dynamic>>[]
        : await roomMessages!(tag);
    api.check(owner);
    final rows = <String, Map<String, dynamic>>{};
    void merge(Iterable<Map<String, dynamic>> accepted, {bool cache = false}) {
      for (final row in accepted) {
        // A cache can contain many rooms. A tag-history response can omit its
        // tag because the request already selected it, but may not name another.
        if (row['tag'] != tag && (cache || row['tag'] != null)) continue;
        final payload = noticeMap(row['message']);
        final type = int.tryParse('${payload['msgtype'] ?? row['msgtype']}');
        final id = NoticeTarget.identifier(row['msgid']);
        if (type != 801 || id.isEmpty) continue;
        rows[id] = {...?rows[id], ...row};
      }
    }

    merge(cached, cache: true);
    try {
      final history = noticeMap(await api.chatHistory(owner, tag));
      api.check(owner);
      if (history['list'] is! List) {
        throw const KugouOfficialException('酷狗暂未返回有效的房间聊天记录');
      }
      merge(noticeRows(history['list']));
    } on Object {
      api.check(owner);
      // Live room chat can be absent from retained tag history. A read failure
      // must preserve genuine rows already accepted by this account's store.
      if (rows.isEmpty) rethrow;
    }
    final messages = parseKugouNoticeHistory({
      'status': 1,
      'list': rows.values.toList(),
    });
    return [
      for (final message in messages)
        ..._roomChatMessage(message, noticeMap(rows[message.id]?['message'])),
    ];
  }

  Iterable<KugouNoticeChatMessage> _roomChatMessage(
    KugouNoticeChatMessage message,
    Map<String, dynamic> payload,
  ) sync* {
    final systemType = int.tryParse('${payload['sysMsg']}') ?? 0;
    final alert = noticeText(payload['alert']);
    final nickname = noticeText(payload['nickname'], 80);
    final avatar = PlatformSession.picture(payload['imgUrl']);
    if (systemType == 0) {
      yield KugouFriendChatMessage(
        message,
        text: message.text,
        nickname: nickname,
        avatar: avatar,
      );
      return;
    }
    // The app's text-backed system events use the alert carried by the
    // server. Other codes describe room state shown elsewhere in this page.
    if (const {12, 13, 14, 15, 17, 18}.contains(systemType) &&
        alert.isNotEmpty) {
      yield KugouFriendChatMessage(
        message,
        text: alert,
        nickname: nickname,
        avatar: avatar,
        system: true,
      );
    }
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
        // ChatMessageReqEntity emits these fields even when the profile has
        // no corresponding decoration. Keep the full ordinary room-message
        // shape instead of sending only the fields displayed by Mesting.
        'gender': 0,
        // Native yk1.b$a.e is an integer, serialized through JSONObject.put.
        // An ordinary user message uses numeric zero, including in v4 rooms.
        'sysMsg': 0,
        'vip_type': 0,
        'package_type': 0,
        'y_type': 0,
        'vip_user_type': 0,
        'vip_user_y_type': 0,
        's_vip_level': 0,
      },
    });
    final id = NoticeTarget.identifier(data['msgid']);
    if (id.isEmpty) {
      throw const KugouOfficialException('酷狗未返回消息回执');
    }
    return KugouNoticeRoomText(id, owner.userId, owner.nickname, message);
  }

  /// Ask Kugou to resolve only the current shared recording. Media playback
  /// still uses this client's authenticated Concept music resolver.
  Future<Map<String, dynamic>> snapshot(KugouFriendRoom room) =>
      _post(KugouSocialRoute.playerSnapshot, {'roomid': room.id, 'frm': 2});

  /// Transport-specific room authorization runs inside the normal guarded
  /// audio resolver. Main-app v4 keeps its existing account-owned resolution.
  Future<Track?> resolveRoomTrack(KugouFriendRoom room, Track track) async =>
      null;

  /// Native el1.e.I pages by the last recording. A live room may return more
  /// ordered rows than its quantity counter. Keep the full page and use that
  /// counter only to detect an unexpectedly short result.
  Future<KugouFriendPlaylist> playlist(KugouFriendRoom room) async {
    const pageSize = 500;
    final songs = <TogetherSong>[];
    final seen = <String>{};
    final cursors = <String>{};
    TogetherSong? cursor;
    String? version;
    int? quantity;
    do {
      final data = await _post(KugouSocialRoute.roomPlaylist, {
        'roomid': room.id,
        'pagesize': pageSize,
        if (cursor != null)
          'audio': {
            // The cursor addresses the recording as stored in the room.
            'hash':
                (cursor.originalHash.isEmpty
                        ? cursor.hash
                        : cursor.originalHash)
                    .toLowerCase(),
            'audio_id': cursor.mixId,
          },
      });
      final nextVersion = noticeText(data['list_version']);
      final total = int.tryParse('${data['quantity']}');
      final raw = data['songs_info'];
      if (nextVersion.isEmpty ||
          total == null ||
          total < 0 ||
          raw is! List ||
          raw.any((row) => row is! Map) ||
          version != null && nextVersion != version ||
          quantity != null && total != quantity) {
        throw const KugouOfficialException('酷狗房间歌单正在变化，请稍后刷新');
      }
      version = nextVersion;
      quantity = total;
      final before = songs.length;
      for (final row in noticeRows(raw)) {
        final song = TogetherSong.fromJson({
          ...row,
          if (row['album_audio_id'] == null && row['audio_id'] != null)
            'album_audio_id': row['audio_id'],
        });
        if (_initialAudio(song) == null) {
          throw const KugouOfficialException('酷狗未返回完整的房间歌曲信息');
        }
        if (seen.add('${song.hash.toLowerCase()}:${song.mixId}')) {
          songs.add(song);
        }
        cursor = song;
      }
      if (raw.length < pageSize && songs.length >= quantity) break;
      final last = cursor;
      if (songs.length == before ||
          last == null ||
          !cursors.add('${last.hash.toLowerCase()}:${last.mixId}')) {
        throw const KugouOfficialException('酷狗房间歌单尚未完整返回，请稍后刷新');
      }
    } while (true);
    return KugouFriendPlaylist(List.unmodifiable(songs), version);
  }

  Future<String> _appendAudios(
    KugouFriendRoom room,
    List<Map<String, Object?>> audios,
    String version, {
    required bool complete,
    Map<String, Object?>? progress,
    int action = 2,
  }) async {
    if (version.isEmpty) {
      throw const KugouOfficialException('酷狗尚未确认房间歌单版本');
    }
    final data = await _post(KugouSocialRoute.addRoomSongs, {
      'roomid': room.id,
      'action': action,
      'sendall': complete ? 1 : 0,
      'list_version': version,
      'source': 0,
      'source_details': const <String, Object?>{},
      'progress_info': ?progress,
      'audios': audios,
    });
    final updated = noticeText(data['list_version']);
    final handled = int.tryParse('${data['handled_cnt']}');
    if (updated.isEmpty || handled != null && handled != audios.length) {
      throw const KugouOfficialException('酷狗尚未完整确认新增的房间歌曲');
    }
    return updated;
  }

  /// A newly selected song can be appended to the active room without
  /// replacing another participant's queue. Each acknowledged batch supplies
  /// the next concurrency token, and an uncertain write is never repeated.
  Future<String> addSongs(
    KugouFriendRoom room,
    List<TogetherSong> songs,
    String version, {
    required Map<String, dynamic> snapshot,
    bool initializeIfEmpty = false,
  }) async {
    final audios = [for (final song in songs) ?_initialAudio(song)];
    if (audios.length != songs.length) {
      throw const KugouOfficialException('当前歌曲缺少酷狗录音信息');
    }
    final position = noticeMap(snapshot['progress_info']);
    // A fresh user selection can populate a confirmed empty list. Use that
    // exact recording as the new paused origin, then confirm the later switch.
    final first = initializeIfEmpty ? songs.firstOrNull : null;
    final hash = first?.hash ?? NoticeTarget.audioHash(position['cur_song']);
    final mix =
        first?.mixId ?? NoticeTarget.identifier(position['album_audio_id']);
    final seconds = first == null ? int.tryParse('${position['progress']}') : 0;
    final pause = first == null ? int.tryParse('${snapshot['pause']}') : 2;
    if (hash.isEmpty ||
        mix.isEmpty ||
        seconds == null ||
        seconds < 0 ||
        pause == null ||
        (pause != 1 && pause != 2)) {
      throw const KugouOfficialException('酷狗尚未确认新增歌曲时的播放状态');
    }
    return _writeAudios(
      room,
      audios,
      version,
      progress: _queueProgress(
        hash,
        mix,
        seconds: seconds,
        mode: int.tryParse('${snapshot['play_mode']}') ?? 1,
        pause: pause,
      ),
    );
  }

  /// Append recommendations under the confirmed shared list version.
  Future<String> appendRecommendedSongs(
    KugouFriendRoom room,
    List<TogetherSong> songs,
    String version, {
    required Map<String, dynamic> snapshot,
  }) => addSongs(room, songs, version, snapshot: snapshot);

  /// Replace the first batch, then append remaining songs against the returned
  /// versions. The last batch publishes the playback origin for the new queue.
  Future<String> replaceSongs(
    KugouFriendRoom room,
    List<TogetherSong> songs,
    String version, {
    required TogetherSong start,
    required Duration position,
    required bool playing,
    required int mode,
  }) {
    final audios = [for (final song in songs) ?_initialAudio(song)];
    if (audios.isEmpty ||
        audios.length != songs.length ||
        !songs.any((song) => song.matches(start.hash, start.mixId))) {
      throw const KugouOfficialException('歌单中有歌曲缺少酷狗录音信息');
    }
    return _writeAudios(
      room,
      audios,
      version,
      replace: true,
      progress: _queueProgress(
        start.hash,
        start.mixId,
        seconds: position.isNegative ? 0 : position.inSeconds,
        mode: mode,
        pause: playing ? 1 : 2,
      ),
    );
  }

  static Map<String, Object?> _queueProgress(
    String hash,
    String mix, {
    required int seconds,
    required int mode,
    required int pause,
  }) => {
    'hash': hash,
    'album_audio_id': mix,
    'progress': seconds,
    'play_mode': mode,
    'pause': pause,
    'song_list_name': '播放队列',
  };

  Future<String> _writeAudios(
    KugouFriendRoom room,
    List<Map<String, Object?>> audios,
    String version, {
    required Map<String, Object?> progress,
    bool replace = false,
  }) async {
    var updated = version;
    for (var offset = 0; offset < audios.length;) {
      final batch = audios
          .skip(offset)
          .take(maximumInitialSongs)
          .toList(growable: false);
      final last = offset + batch.length == audios.length;
      updated = await _appendAudios(
        room,
        batch,
        updated,
        action: replace && offset == 0 ? 3 : 2,
        complete: last,
        progress: last ? progress : null,
      );
      offset += batch.length;
    }
    return updated;
  }

  Future<Map<String, dynamic>> voiceConfiguration(KugouFriendRoom room) async {
    final fields = {'roomid': '${room.id}', 'need_token': '0'};
    final permission = noticeMap(
      await api.listenGet(
        KugouSocialRoute.voicePermission,
        owner,
        fields: fields,
      ),
    );
    // CanMicRespEntity reads a boolean result. A successful HTTP envelope
    // alone does not grant microphone access for the current pair room.
    if (permission['result'] != true && permission['result'] != 'true') {
      throw const KugouOfficialException('酷狗暂未允许当前房间开启语音对讲');
    }
    return noticeMap(
      await api.listenGet(KugouSocialRoute.voiceConfig, owner, fields: fields),
    );
  }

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

  /// wk1.c uses the list version and the exact recording identity. An omitted
  /// destination is a deletion; a destination moves the source after it.
  Future<void> editPlaylist(
    KugouFriendRoom room,
    String version,
    TogetherSong source, {
    TogetherSong? after,
  }) async {
    Map<String, String> recording(TogetherSong song) => {
      'hash': song.hash.toLowerCase(),
      'audio_id': song.mixId,
    };
    await _post(KugouSocialRoute.editRoomSongs, {
      'roomid': room.id,
      'list_version': version,
      'actions': [
        {
          'act_type': after == null ? 1 : 2,
          'src': recording(source),
          if (after != null) 'dst': recording(after),
        },
      ],
    });
  }

  Future<void> setRoomPlaybackMode(KugouFriendRoom room, int mode) async {
    await _post(KugouSocialRoute.playerAction, {
      'roomid': room.id,
      'action': 1,
      'play_mode': mode,
    });
  }

  Future<Map<String, dynamic>> select(
    KugouFriendRoom room,
    Track track,
    String version, {
    required String previousMixId,
    bool automatic = false,
  }) async {
    final song = TogetherSong.fromTrack(track);
    final mix = int.tryParse(song?.mixId ?? '');
    if (song == null || mix == null || mix <= 0) {
      throw const KugouOfficialException('当前歌曲缺少酷狗录音信息');
    }
    if (version.isEmpty) {
      throw const KugouOfficialException('酷狗尚未确认房间歌单版本');
    }
    final previous = int.tryParse(previousMixId);
    if (previous == null || previous <= 0) {
      throw const KugouOfficialException('酷狗尚未确认上一首录音信息');
    }
    return _post(KugouSocialRoute.switchSong, {
      'roomid': room.id,
      'act_type': 1,
      'is_auto': automatic ? 1 : 0,
      'list_version': version,
      'prev_song': previous,
      // yk1.t stores the target recording as a decimal string. prev_song is
      // separately serialized from KGMusicWrapper.getMixId(), a numeric long.
      'audio': {'hash': song.hash.toLowerCase(), 'audio_id': '$mix'},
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
    final rank = page == 1
        ? api
              .history(KugouSocialRoute.frequent, owner, {'top': '1'})
              .onError((_, _) => null)
        : null;
    final recent = await _historyPage(page);
    final popular = rank == null ? null : noticeRows(await rank).firstOrNull;
    api.check(owner);
    return KugouFriendListenHistory(
      [for (final row in recent.rows) ?KugouFriendListenRecord.decode(row)],
      popular == null ? null : KugouFriendListenRecord.decode(popular),
      !recent.isEnd,
    );
  }

  Future<({List<Map<String, dynamic>> rows, bool isEnd})> _historyPage(
    int page,
  ) async {
    final data = noticeMap(
      await api.history(KugouSocialRoute.history, owner, {
        'page': '$page',
        'pageSize': '$_historyPageSize',
      }),
    );
    final raw = data['list'];
    if (raw is! List || raw.any((row) => row is! Map)) {
      throw const KugouOfficialException('酷狗未返回有效的一起听历史');
    }
    // The official history page uses isEnd even if a page is full or short.
    // Keep the size rule for older responses that omit the marker.
    final isEnd = switch (data['isEnd']) {
      true || 1 || '1' => true,
      false || 0 || '0' => false,
      _ => raw.length < _historyPageSize,
    };
    return (rows: noticeRows(raw), isEnd: isEnd);
  }
}

enum KugouRoomTextState { sending, accepted, failed }

class KugouFriendChatMessage extends KugouNoticeChatMessage {
  KugouFriendChatMessage(
    KugouNoticeChatMessage message, {
    required String text,
    required this.nickname,
    required this.avatar,
    this.system = false,
  }) : super(
         id: message.id,
         sender: message.sender,
         text: text,
         time: message.time,
         type: message.type,
         image: message.image,
       );

  final String nickname, avatar;
  final bool system;
}

class KugouNoticeRoomText {
  const KugouNoticeRoomText(
    this.id,
    this.userId,
    this.name,
    this.text, {
    this.image,
    this.avatar = '',
    this.system = false,
    this.state = KugouRoomTextState.accepted,
  });
  final String id, userId, name, text;
  final KugouChatImage? image;
  final String avatar;
  final bool system;
  final KugouRoomTextState state;
}
