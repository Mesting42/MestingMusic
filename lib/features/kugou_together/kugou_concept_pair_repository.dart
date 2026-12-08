import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/models/track.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/data/kugou_social_repository.dart';
import '../music_platform/data/platform_track_duration.dart';
import '../notifications/kugou_notice_history.dart';
import '../notifications/notification_models.dart';
import '../notifications/notification_target.dart';
import '../notifications/notification_sources.dart';
import 'kugou_concept_pair_api.dart';
import 'kugou_friend_listen_repository.dart';
import 'kugou_friend_session_state.dart';
import 'together_audio_candidates.dart';
import 'together_models.dart';

/// Adapts Concept's official pair room to the existing synchronized player.
/// Legacy main-app rooms retain their original transport until they are left;
/// a numeric room id is never silently sent to another room service.
class KugouConceptPairRepository extends KugouFriendListenRepository {
  KugouConceptPairRepository(
    super.api,
    super.owner, {
    super.roomHints,
    super.roomMessages,
    this.recordingArt,
    this.invitationArtworkPreferences,
  }) : concept = KugouConceptPairApi(api);

  final KugouConceptPairApi concept;
  final SharedPreferences? invitationArtworkPreferences;
  String get _artKey => 'mesting_kugou_invitation_art_v1:${owner.ownerId}';

  String _artEntry(KugouFriendInvitation item) =>
      '${item.roomId}:${item.inviter.id}:${item.time}';

  Map<String, dynamic> _knownArtwork() {
    final encoded = invitationArtworkPreferences?.get(_artKey);
    if (encoded is! String) return {};
    try {
      return noticeMap(jsonDecode(encoded));
    } on FormatException {
      return {};
    }
  }

  Future<KugouFriendInvitation> _rememberArtwork(
    KugouFriendInvitation item,
    TogetherSong song,
  ) async {
    if (song.cover.isEmpty) return item;
    final enriched = item.withRecording(song);
    if (item.time > 0 && invitationArtworkPreferences != null) {
      // Key by the original message timestamp, never the room's latest song.
      // Read after all network awaits so other completed cards are retained.
      final key = _artEntry(item);
      final entries = _knownArtwork()..remove(key);
      entries[key] = {
        'title': enriched.song,
        'artist': enriched.artist,
        'cover': enriched.cover,
        'album_audio_id': enriched.recordingId,
      };
      while (entries.length > 128) {
        entries.remove(entries.keys.first);
      }
      try {
        await invitationArtworkPreferences!.setString(
          _artKey,
          jsonEncode(entries),
        );
      } on Object {
        // The verified cover can still paint during this visit.
      }
    }
    return enriched;
  }

  final Future<TogetherSong?> Function(String recordingId)? recordingArt;
  static bool owns(KugouFriendRoom room) =>
      room.eventId == '${KugouConceptPairApi.eventPrefix}${room.id}';
  static bool _conceptInvite(KugouFriendInvitation invitation) =>
      invitation.eventId ==
      '${KugouConceptPairApi.eventPrefix}${invitation.roomId}';

  KugouFriendRoom _room(String id, String host, [String version = '']) =>
      KugouFriendRoom(
        id: int.parse(id),
        // This is a local transport/lifetime key, not a fabricated server eid.
        // Concept group ids are verified against the account's live membership.
        eventId: '${KugouConceptPairApi.eventPrefix}$id',
        ownerId: host,
        listVersion: version,
      );

  Future<Map<String, dynamic>> _call(
    KugouConceptPairRoute route, {
    Map<String, Object?> query = const {},
    Map<String, Object?> body = const {},
  }) => concept.call(route, owner, query: query, body: body);

  Map<String, Object?> _audio(TogetherSong song) {
    final mix = int.tryParse(song.mixId);
    if (mix == null ||
        mix <= 0 ||
        !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(song.hash)) {
      throw const KugouOfficialException('当前歌曲缺少酷狗录音信息');
    }
    return {'hash': song.hash.toLowerCase(), 'mixsongid': mix};
  }

  Map<String, Object?> _progress(
    TogetherSong song,
    Duration position,
    bool playing,
    int mode,
  ) => {
    'hash': song.hash.toLowerCase(),
    'album_audio_id': int.parse(song.mixId),
    'progress': position.isNegative ? 0 : position.inSeconds,
    'pause': playing ? 1 : 2,
    'play_mode': '$mode',
  };

  @override
  Future<KugouFriendRoom> create(
    TogetherSong song,
    Duration position,
    bool playing, {
    List<TogetherSong> preceding = const [],
    List<TogetherSong> following = const [],
  }) async {
    final seen = <String>{};
    final songs = [
      for (final next in [...preceding, song, ...following])
        if (seen.add('${next.hash.toLowerCase()}:${next.mixId}')) next,
    ];
    // Validate before creating any remote state.
    for (final next in songs) {
      _audio(next);
    }
    final existing = await _call(
      KugouConceptPairRoute.status,
      body: {'room_id': ''},
    );
    final existingId = NoticeTarget.identifier(existing['groupid']);
    if (existingId.isNotEmpty && existingId != '0') {
      final restored = await _verify(existingId);
      if (restored != null) return restored;
      throw const KugouOfficialException('请先恢复或退出已有的概念版一起听房间');
    }
    final created = await _call(
      KugouConceptPairRoute.create,
      body: {
        'introduction': '',
        'biz_defined_data': [
          {'key': 'lyric_switch', 'value': 1},
        ],
        'pass_through_data': {'room_privacy': 3, 'cp_notice': 1},
      },
    );
    final id = NoticeTarget.identifier(created['groupid']);
    if (int.tryParse(id) case final value? when value > 0) {
      var room = _room(id, owner.userId);
      try {
        await _joinGroup(id);
        final progress = _progress(song, position, playing, 1);
        final first = songs.take(50).toList();
        final initial = await _call(
          KugouConceptPairRoute.initialize,
          query: {'roomid': id},
          body: {
            'sendall': songs.length <= 50 ? 1 : 0,
            'audios': [
              for (final next in first) {..._audio(next), 'fid': 0},
            ],
            'progress_info': progress,
          },
        );
        var version = noticeText(initial['list_version']);
        if (version.isEmpty) throw const KugouOfficialException('概念版未确认初始歌单');
        room = _room(id, owner.userId, version);
        if (songs.length > 50) {
          version = await _write(
            room,
            songs.skip(50).toList(),
            version,
            progress: progress,
          );
        }
        return _room(id, owner.userId, version);
      } on Object catch (failure) {
        // A rejected initialization must not strand an empty pair session.
        // If cleanup is uncertain, retain the confirmed group for recovery.
        try {
          await leave(room);
        } on Object {
          throw KugouFriendPlaylistFailure(room, failure);
        }
        rethrow;
      }
    }
    throw const KugouOfficialException('概念版未确认一起听房间已创建');
  }

  Future<void> _joinGroup(String id) async {
    await _call(
      KugouConceptPairRoute.join,
      body: {
        'groupid': id,
        'pass_through_data': {'cp_notice': 1},
      },
    );
  }

  Future<Map<String, dynamic>> _invitationInfo(String id) =>
      _call(KugouConceptPairRoute.inviteInfo, query: {'roomid': id});

  @override
  Future<List<KugouFriendInvitation>> invitations({
    bool includeRemote = true,
  }) async {
    final result = await super.invitations(includeRemote: false);
    if (!includeRemote) return result;
    final payload = await readKugouInvitationFeed(NoticeAccount(owner));
    api.check(owner);
    final seen = {
      for (final invite in result) '${invite.roomId}:${invite.eventId}',
    };
    return [
      ...result,
      for (final row in payload.kugouRows)
        if (KugouFriendInvitation.decode(row) case final invite?)
          if (invite.inviter.id != owner.userId &&
              seen.add('${invite.roomId}:${invite.eventId}'))
            invite,
    ];
  }

  Future<KugouFriendRoom?> _verify(String id) async {
    final state = await _call(
      KugouConceptPairRoute.status,
      body: {'room_id': id},
    );
    if (NoticeTarget.identifier(state['groupid']) != id) return null;
    final info = await _invitationInfo(id);
    final host = NoticeTarget.identifier(
      noticeMap(info['inviter_info'])['userid'],
    );
    final listener = NoticeTarget.identifier(
      noticeMap(info['listener_info'])['userid'],
    );
    if (host.isEmpty || (owner.userId != host && owner.userId != listener)) {
      return null;
    }
    return _room(id, host);
  }

  @override
  Future<KugouFriendRoom?> recover(KugouFriendRoom? remembered) async {
    // A saved main-app room remains recoverable on upgrade. Concept discovery
    // is used after leaving it, or when a Concept room was already remembered.
    if (remembered != null && !owns(remembered)) {
      return super.recover(remembered);
    }
    final status = await _call(
      KugouConceptPairRoute.status,
      body: {'room_id': ''},
    );
    final id = NoticeTarget.identifier(status['groupid']);
    if (id.isNotEmpty && id != '0') return _verify(id);
    return remembered == null ? super.recover(null) : null;
  }

  @override
  Future<KugouFriendRoom?> verifyMembership(KugouFriendRoom candidate) =>
      owns(candidate)
      ? _verify('${candidate.id}')
      : super.verifyMembership(candidate);

  @override
  Future<String?> invitationHost(KugouFriendInvitation invitation) async {
    if (!_conceptInvite(invitation)) return super.invitationHost(invitation);
    final data = await _invitationInfo('${invitation.roomId}');
    final host = NoticeTarget.identifier(
      noticeMap(data['inviter_info'])['userid'],
    );
    final listener = NoticeTarget.identifier(
      noticeMap(data['listener_info'])['userid'],
    );
    return host == invitation.inviter.id &&
            (listener.isEmpty || listener == '0' || listener == owner.userId)
        ? host
        : null;
  }

  @override
  Future<KugouFriendInvitation> invitationPreview(
    KugouFriendInvitation invitation,
  ) async {
    if (!_conceptInvite(invitation)) return invitation;
    if (invitation.cover.isNotEmpty) {
      // A later history response may retain only the generic invitation text.
      // Save artwork already attached to this exact message before returning.
      return _rememberArtwork(
        invitation,
        TogetherSong(
          hash: '',
          title: invitation.song,
          artist: invitation.artist,
          cover: invitation.cover,
          mixId: invitation.recordingId,
        ),
      );
    }
    final cached = noticeMap(_knownArtwork()[_artEntry(invitation)]);
    final cachedCover = noticeText(cached['cover']);
    if (invitation.time > 0 && cachedCover.isNotEmpty) {
      return invitation.withRecording(
        TogetherSong(
          hash: '',
          title: noticeText(cached['title']),
          artist: noticeText(cached['artist']),
          cover: cachedCover,
          mixId: NoticeTarget.identifier(cached['album_audio_id']),
        ),
      );
    }
    final id = '${invitation.roomId}';
    final recordedId = invitation.recordingId;
    final fresh =
        invitation.time == 0 ||
        DateTime.now().millisecondsSinceEpoch - invitation.time <
            const Duration(minutes: 2).inMilliseconds;
    bool matchesOriginal(TogetherSong song) =>
        (recordedId.isNotEmpty && song.mixId == recordedId) ||
        (invitation.song.isNotEmpty && song.title == invitation.song);
    try {
      if ((int.tryParse(recordedId) ?? 0) > 0) {
        final artwork = await recordingArt?.call(recordedId);
        if (artwork != null && artwork.cover.isNotEmpty) {
          return _rememberArtwork(invitation, artwork);
        }
      }
      // Old messages without a recording identity can have their room reused.
      // A changing room snapshot cannot identify the song in such a message.
      if (!fresh &&
          (invitation.song.isEmpty || invitation.song.contains('耳机分你一半'))) {
        return invitation;
      }
      final info = await _invitationInfo(id);
      if (NoticeTarget.identifier(noticeMap(info['inviter_info'])['userid']) !=
          invitation.inviter.id) {
        return invitation;
      }
      var song = TogetherSong.fromJson(noticeMap(info['song_info']));
      if (song.cover.isNotEmpty && (fresh || matchesOriginal(song))) {
        return _rememberArtwork(invitation, song);
      }
      final data = await _call(
        KugouConceptPairRoute.snapshot,
        query: {'roomid': id, 'frm': 2},
      );
      final point = noticeMap(data['progress_info']);
      song = TogetherSong.fromJson(noticeMap(data['song_info']));
      if (song.cover.isNotEmpty && (fresh || matchesOriginal(song))) {
        return _rememberArtwork(invitation, song);
      }
      final hash = NoticeTarget.audioHash(point['cur_song']);
      final mix = NoticeTarget.identifier(point['album_audio_id']);
      if (hash.isEmpty && mix.isEmpty) return invitation;
      if ((int.tryParse(mix) ?? 0) > 0) {
        final artwork = await recordingArt?.call(mix);
        if (artwork != null &&
            artwork.cover.isNotEmpty &&
            (fresh || matchesOriginal(artwork))) {
          return _rememberArtwork(invitation, artwork);
        }
      }
      final result = await _call(
        KugouConceptPairRoute.playlist,
        query: {'roomid': id},
        body: {'pagesize': 50},
      );
      final row = noticeRows(result['songs_info'])
          .map(TogetherSong.fromJson)
          .where(
            (item) =>
                item.matches(hash, mix) && (fresh || matchesOriginal(item)),
          )
          .firstOrNull;
      return row == null ? invitation : _rememberArtwork(invitation, row);
    } on Object {
      // A closed room can withhold track data; joining stays independent.
      return invitation;
    }
  }

  /// The Concept Android client requests this signed record after leaving.
  /// Counts and timestamps come from the service, never the local player.
  Future<Map<String, dynamic>> officialSessionReport(
    String roomId, {
    required KugouContact peer,
  }) async {
    final record = await _call(
      KugouConceptPairRoute.privateRecord,
      query: {'roomid': roomId},
    );
    final echoedRoom = NoticeTarget.identifier(record['room_id']);
    if (echoedRoom.isNotEmpty && echoedRoom != roomId) {
      throw const KugouOfficialException('概念版未返回本次一起听的报告');
    }
    int seconds(Object? value) {
      final time = int.tryParse('$value') ?? 0;
      return time >= 100000000000 ? time ~/ 1000 : time;
    }

    final start = seconds(record['start_time']);
    final end = seconds(record['end_time']);
    final count = int.tryParse('${record['song_num']}');
    if (start <= 0 || end < start || count == null || count < 0) {
      throw const KugouOfficialException('酷狗概念版尚未生成本次听歌报告');
    }
    return {
      'duration': end - start,
      'songCount': count,
      'nickName': owner.nickname,
      'userLogo': owner.avatarUrl,
      'toNickName': peer.name,
      'toUserLogo': peer.avatar,
      'conceptOfficial': true,
    };
  }

  @override
  Future<KugouFriendRoom> join(KugouFriendInvitation invitation) async {
    if (!_conceptInvite(invitation)) return super.join(invitation);
    final host = await invitationHost(invitation);
    if (host == null) throw const KugouOfficialException('该邀请已失效或房间已有好友');
    await _joinGroup('${invitation.roomId}');
    final room = await _verify('${invitation.roomId}');
    if (room == null) throw const KugouOfficialException('概念版暂未确认已加入房间');
    return room;
  }

  @override
  Future<({bool? open, int? heartbeatSeconds, String? eventId})> status(
    KugouFriendRoom room,
  ) async {
    if (!owns(room)) return super.status(room);
    final state = await _call(
      KugouConceptPairRoute.status,
      body: {'room_id': '${room.id}'},
    );
    return (
      open: NoticeTarget.identifier(state['groupid']) == '${room.id}',
      heartbeatSeconds: 30,
      eventId: room.eventId,
    );
  }

  @override
  Future<KugouFriendHeartbeat> heartbeat(KugouFriendRoom room) async {
    if (!owns(room)) return super.heartbeat(room);
    await _call(
      KugouConceptPairRoute.heartbeat,
      body: {'groupid': '${room.id}'},
    );
    final detail = await _call(
      KugouConceptPairRoute.info,
      query: {'roomid': '${room.id}', 'biz': '1009'},
    );
    final seconds = int.tryParse('${detail['room_duration']}');
    return KugouFriendHeartbeat(
      togetherTime: seconds == null || seconds < 0
          ? null
          : Duration(seconds: seconds),
    );
  }

  @override
  Future<List<KugouContact>> members(KugouFriendRoom room) async {
    if (!owns(room)) return super.members(room);
    final data = await _invitationInfo('${room.id}');
    return [
      for (final key in ['inviter_info', 'listener_info'])
        if (noticeMap(data[key]) case final row
            when (int.tryParse('${row['userid']}') ?? 0) > 0)
          ?KugouContact.fromJson({
            ...row,
            'nickname': row['nick_name'],
            'pic': row['user_pic'],
            'room_status': 1,
          }),
    ];
  }

  @override
  Future<bool> invite(KugouFriendRoom room, String to) async {
    if (!owns(room)) return super.invite(room, to);
    final id = NoticeTarget.identifier(to);
    if (id.isEmpty || id == owner.userId) return false;
    await _call(
      KugouConceptPairRoute.invite,
      query: {'invitee_id': id},
      body: {'roomid': '${room.id}'},
    );
    return true;
  }

  @override
  Future<void> leave(KugouFriendRoom room) async {
    if (!owns(room)) return super.leave(room);
    await _call(
      room.ownerId == owner.userId
          ? KugouConceptPairRoute.dismiss
          : KugouConceptPairRoute.leave,
      body: {'groupid': '${room.id}', 'reason': 0},
    );
  }

  @override
  Future<Map<String, dynamic>> snapshot(KugouFriendRoom room) async {
    if (!owns(room)) return super.snapshot(room);
    final result = await _call(
      KugouConceptPairRoute.snapshot,
      query: {'roomid': '${room.id}', 'frm': 2},
    );
    // Concept sync supplies singular song_info, unlike v4's songs_info array.
    // Preserve its actual permission, including genuine preview-only receipts.
    return {
      ...result,
      'songs_info': [
        if (noticeMap(result['song_info']).isNotEmpty)
          noticeMap(result['song_info']),
      ],
    };
  }

  @override
  Future<KugouFriendPlaylist> playlist(KugouFriendRoom room) async {
    if (!owns(room)) return super.playlist(room);
    final songs = <TogetherSong>[];
    final seen = <String>{};
    TogetherSong? cursor;
    String? version;
    while (true) {
      final result = await _call(
        KugouConceptPairRoute.playlist,
        query: {'roomid': '${room.id}'},
        body: {'pagesize': 50, if (cursor != null) 'audio': _audio(cursor)},
      );
      final nextVersion = noticeText(result['list_version']);
      if (nextVersion.isEmpty || version != null && version != nextVersion) {
        throw const KugouOfficialException('概念版房间歌单正在变化，请重试');
      }
      version = nextVersion;
      final rows = noticeRows(result['songs_info']);
      final before = songs.length;
      for (final row in rows) {
        final song = TogetherSong.fromJson(row);
        _audio(song);
        if (seen.add('${song.hash}:${song.mixId}')) songs.add(song);
        cursor = song;
      }
      if (rows.length < 50) {
        return KugouFriendPlaylist(List.unmodifiable(songs), version);
      }
      if (before == songs.length) {
        throw const KugouOfficialException('概念版房间歌单尚未完整返回');
      }
    }
  }

  Future<String> _write(
    KugouFriendRoom room,
    List<TogetherSong> songs,
    String version, {
    bool replace = false,
    Map<String, Object?>? progress,
  }) async {
    if (songs.isEmpty || version.isEmpty) {
      throw const KugouOfficialException('概念版尚未确认待更新的房间歌单');
    }
    var next = version;
    for (var offset = 0; offset < songs.length; offset += 50) {
      final last = offset + 50 >= songs.length;
      final result = await _call(
        KugouConceptPairRoute.add,
        query: {'roomid': '${room.id}'},
        body: {
          'action': replace && offset == 0 ? 3 : 2,
          'list_version': next,
          'sendall': last ? 1 : 0,
          'audios': [
            for (final song in songs.skip(offset).take(50)) _audio(song),
          ],
          if (last && progress != null) 'progress_info': progress,
        },
      );
      next = noticeText(result['list_version']);
      if (next.isEmpty) throw const KugouOfficialException('概念版未确认歌单更新');
    }
    return next;
  }

  @override
  Future<String> addSongs(
    KugouFriendRoom room,
    List<TogetherSong> songs,
    String version, {
    required Map<String, dynamic> snapshot,
    bool initializeIfEmpty = false,
  }) async {
    if (!owns(room)) {
      return super.addSongs(
        room,
        songs,
        version,
        snapshot: snapshot,
        initializeIfEmpty: initializeIfEmpty,
      );
    }
    final point = noticeMap(snapshot['progress_info']);
    final origin = initializeIfEmpty
        ? songs.first
        : TogetherSong(
            hash: '${point['cur_song']}',
            mixId: '${point['album_audio_id']}',
          );
    return _write(
      room,
      songs,
      version,
      progress: _progress(
        origin,
        Duration(
          seconds: initializeIfEmpty ? 0 : int.parse('${point['progress']}'),
        ),
        !initializeIfEmpty && '${snapshot['pause']}' == '1',
        int.tryParse('${snapshot['play_mode']}') ?? 1,
      ),
    );
  }

  @override
  Future<String> appendRecommendedSongs(
    KugouFriendRoom room,
    List<TogetherSong> songs,
    String version, {
    required Map<String, dynamic> snapshot,
  }) => owns(room)
      // The room clock is independent of an append. Sending the old progress
      // after the request arrives could rewind a song or undo a peer's seek.
      ? _write(room, songs, version)
      : super.appendRecommendedSongs(room, songs, version, snapshot: snapshot);

  @override
  Future<String> replaceSongs(
    KugouFriendRoom room,
    List<TogetherSong> songs,
    String version, {
    required TogetherSong start,
    required Duration position,
    required bool playing,
    required int mode,
  }) => owns(room)
      ? _write(
          room,
          songs,
          version,
          replace: true,
          progress: _progress(start, position, playing, mode),
        )
      : super.replaceSongs(
          room,
          songs,
          version,
          start: start,
          position: position,
          playing: playing,
          mode: mode,
        );

  @override
  Future<void> setPosition(KugouFriendRoom room, Duration position) async {
    if (!owns(room)) return super.setPosition(room, position);
    await _call(
      KugouConceptPairRoute.player,
      query: {'roomid': '${room.id}'},
      body: {'action': 2, 'progress': position.inSeconds},
    );
  }

  @override
  Future<void> setPlaying(KugouFriendRoom room, bool playing) async {
    if (!owns(room)) return super.setPlaying(room, playing);
    await _call(
      KugouConceptPairRoute.player,
      query: {'roomid': '${room.id}'},
      body: {'action': 3, 'pause': playing ? '1' : '2'},
    );
  }

  @override
  Future<void> setRoomPlaybackMode(KugouFriendRoom room, int mode) async {
    if (!owns(room)) return super.setRoomPlaybackMode(room, mode);
    await _call(
      KugouConceptPairRoute.player,
      query: {'roomid': '${room.id}'},
      body: {'action': 1, 'play_mode': mode},
    );
  }

  @override
  Future<Map<String, dynamic>> select(
    KugouFriendRoom room,
    Track track,
    String version, {
    required String previousMixId,
    bool automatic = false,
  }) async {
    if (!owns(room)) {
      return super.select(
        room,
        track,
        version,
        previousMixId: previousMixId,
        automatic: automatic,
      );
    }
    final song = TogetherSong.fromTrack(track);
    if (song == null) throw const KugouOfficialException('当前歌曲缺少酷狗录音信息');
    return _call(
      KugouConceptPairRoute.select,
      query: {'roomid': '${room.id}'},
      body: {
        'act_type': 1,
        'list_version': version,
        'is_auto': automatic ? '1' : '0',
        'audio': _audio(song),
      },
    );
  }

  @override
  Future<Track?> resolveRoomTrack(KugouFriendRoom room, Track track) async {
    if (!owns(room)) return super.resolveRoomTrack(room, track);
    final song = TogetherSong.fromTrack(track);
    if (song == null) return null;
    final data = await _call(
      KugouConceptPairRoute.playback,
      query: {'page_id': '147780134', 'ppage_id': '356753938'},
      body: {
        'userid': int.parse(owner.userId),
        'token': owner.token,
        'roomid': '${room.id}',
        'audio': _audio(song),
      },
    );
    final url = playableTogetherAudio(data);
    // A missing decodable candidate falls back to this account's ordinary
    // Concept resolver. Authentication/business rejections still propagate.
    if (url.isEmpty) return null;
    return track.copyWith(
      audioAsset: url,
      duration: PlatformTrackDuration.fromFields(data) ?? track.duration,
    );
  }

  @override
  Future<List<KugouNoticeChatMessage>> chat(KugouFriendRoom room) async {
    if (!owns(room)) return super.chat(room);
    final data = await _call(
      KugouConceptPairRoute.chatHistory,
      body: {'groupid': '${room.id}', 'maxid': '0', 'pagesize': '50'},
    );
    return parseKugouNoticeHistory({'status': 1, 'list': togetherRows(data)});
  }

  @override
  Future<KugouNoticeRoomText> send(KugouFriendRoom room, String text) async {
    if (!owns(room)) return super.send(room, text);
    final message = text.trim();
    if (message.isEmpty || message.runes.length > 500) {
      throw const KugouOfficialException('请检查要发送的消息');
    }
    final data = await _call(
      KugouConceptPairRoute.chat,
      body: {
        'groupid': '${room.id}',
        'room_id': '${room.id}',
        'message': {
          'msgtype': 801,
          'nickname': owner.nickname,
          'img': owner.avatarUrl,
          'alert': message,
        },
      },
    );
    final id = NoticeTarget.identifier(data['msgid']);
    if (id.isEmpty) throw const KugouOfficialException('概念版未返回消息回执');
    return KugouNoticeRoomText(id, owner.userId, owner.nickname, message);
  }

  @override
  Future<void> editPlaylist(
    KugouFriendRoom room,
    String version,
    TogetherSong source, {
    TogetherSong? after,
  }) async {
    if (!owns(room)) {
      return super.editPlaylist(room, version, source, after: after);
    }
    final list = await playlist(room);
    if (list.version != version) {
      throw const KugouOfficialException('房间歌单已变化，请刷新后重试');
    }
    final songs = list.songs.toList();
    final index = songs.indexWhere(
      (song) => song.matches(source.hash, source.mixId),
    );
    if (index < 0) throw const KugouOfficialException('待修改歌曲已不在房间歌单中');
    final moved = songs.removeAt(index);
    if (after != null) {
      final destination = songs.indexWhere(
        (song) => song.matches(after.hash, after.mixId),
      );
      if (destination < 0) throw const KugouOfficialException('目标歌曲已不在房间歌单中');
      songs.insert(destination + 1, moved);
    }
    final state = await snapshot(room);
    final point = noticeMap(state['progress_info']);
    final current = songs
        .where(
          (song) => song.matches(
            '${point['cur_song']}',
            '${point['album_audio_id']}',
          ),
        )
        .firstOrNull;
    if (current == null) {
      throw const KugouOfficialException('请保留当前播放歌曲，再修改待播列表');
    }
    // The official v2 replacement carries the same optimistic list version and
    // playback origin. It avoids sending a Concept id to v4's edit endpoint.
    await _write(
      room,
      songs,
      version,
      replace: true,
      progress: _progress(
        current,
        Duration(seconds: int.parse('${point['progress']}')),
        '${state['pause']}' == '1',
        int.tryParse('${state['play_mode']}') ?? 1,
      ),
    );
  }

  @override
  Future<Uri> share(KugouFriendRoom room) async {
    if (!owns(room)) return super.share(room);
    throw const KugouOfficialException('请在好友列表中邀请对方加入概念版一起听');
  }

  @override
  Future<void> dress(KugouFriendRoom room, int id) async {
    if (!owns(room)) return super.dress(room, id);
    throw const KugouOfficialException('概念版双人房暂不支持此房间装扮');
  }

  @override
  Future<Map<String, dynamic>> voiceConfiguration(KugouFriendRoom room) async {
    if (!owns(room)) return super.voiceConfiguration(room);
    throw const KugouOfficialException('概念版双人房暂不支持语音对讲');
  }
}
