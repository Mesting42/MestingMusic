import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../music_platform/domain/platform_session.dart';
import '../notifications/notification_target.dart';
import 'kugou_friend_listen_repository.dart';

/// A remembered room is only a discovery hint, never proof of membership.
///
/// The namespace and envelope both bind it to one account. No credential,
/// playback URL, message content, or microphone configuration is stored here. Every
/// restored hint must pass the repository's read-only server validation before
/// the controller exposes a room or changes playback.
class KugouFriendRoomStore {
  KugouFriendRoomStore(this.preferences, PlatformSession owner)
    : _owner = owner.ownerId;

  final SharedPreferences preferences;
  final String _owner;
  Future<void> _pendingWrite = Future<void>.value();

  String get _key => 'mesting_kugou_friend_room_v1:$_owner';

  // Explicit list repeat is tied to the host and this room event. The
  // service reports the same ordered mode for list repeat and ordered play.
  bool listRepeat(KugouFriendRoom room) =>
      preferences.getString('$_key:list-repeat') ==
      '${room.id}:${room.eventId}';

  Future<void> writeListRepeat(KugouFriendRoom room, bool value) async {
    if (value) {
      await preferences.setString(
        '$_key:list-repeat',
        '${room.id}:${room.eventId}',
      );
    } else if (listRepeat(room)) {
      await preferences.remove('$_key:list-repeat');
    }
  }

  /// Read positions are scoped to both account and room lifetime. Reusing a
  /// numeric room ID with a new event cannot inherit the former session's read.
  String readChatPosition(KugouFriendRoom room) {
    final raw = preferences.get('$_key:chat-read:${room.id}');
    if (raw is! String || raw.length > 4096) return '';
    try {
      final value = jsonDecode(raw);
      if (value is Map && value['eid'] == room.eventId) {
        return NoticeTarget.identifier(value['msgid']);
      }
    } on FormatException {
      // A malformed local read position cannot hide newly received messages.
    }
    return '';
  }

  Future<void> markChatViewed(KugouFriendRoom room, String messageId) {
    final next = _pendingWrite.then((_) async {
      final id = BigInt.tryParse(NoticeTarget.identifier(messageId));
      final before = BigInt.tryParse(readChatPosition(room));
      if (id == null || before != null && before >= id) return;
      await preferences.setString(
        '$_key:chat-read:${room.id}',
        jsonEncode({'eid': room.eventId, 'msgid': messageId}),
      );
    });
    // A failed disk write must reach its caller while releasing the serial
    // queue so a later accepted room mutation or read can still be persisted.
    _pendingWrite = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  KugouFriendRoom? read() {
    final raw = preferences.get(_key);
    if (raw is! String || raw.length > 4096) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map ||
          value['version'] != 1 ||
          value['account'] != _owner) {
        return null;
      }
      final id = int.tryParse('${value['roomid']}');
      final event = value['eid'];
      final creator = NoticeTarget.identifier(value['creator']);
      final listVersion = value['list_version'];
      if (id == null ||
          id <= 0 ||
          event is! String ||
          event.isEmpty ||
          event.length > 512 ||
          creator.isEmpty ||
          listVersion is! String ||
          listVersion.length > 512) {
        return null;
      }
      return KugouFriendRoom(
        id: id,
        eventId: event,
        ownerId: creator,
        listVersion: listVersion,
      );
    } on FormatException {
      return null;
    }
  }

  /// Preserve mutation order when an accepted create is followed immediately
  /// by leave. A slower save must never resurrect a room after its clear.
  Future<void> write(KugouFriendRoom? room) {
    final next = _pendingWrite.then(
      (_) => _write(room),
      onError: (Object error, StackTrace stack) => _write(room),
    );
    _pendingWrite = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> _write(KugouFriendRoom? room) async {
    if (room == null) {
      await preferences.remove(_key);
      return;
    }
    await preferences.setString(
      _key,
      jsonEncode({
        'version': 1,
        'account': _owner,
        'roomid': room.id,
        'eid': room.eventId,
        'creator': room.ownerId,
        'list_version': room.listVersion,
      }),
    );
  }
}
