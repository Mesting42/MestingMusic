import '../../core/network/kugou_playback_diagnostics.dart';
import '../music_platform/data/kugou_social_api.dart';
import '../notifications/notification_models.dart';
import '../notifications/notification_target.dart';

/// Record the room clock and entitlement metadata without account credentials,
/// raw room identifiers, audio hashes, or stream URLs.
void traceKugouRoomWire(
  KugouSocialRoute route,
  Map<String, Object?> request,
  Map<String, dynamic>? response, {
  required bool completed,
}) {
  if (!kugouPlaybackDiagnosticsEnabled) return;
  switch (route) {
    case KugouSocialRoute.playerSnapshot:
    case KugouSocialRoute.playerAction:
    case KugouSocialRoute.switchSong:
    case KugouSocialRoute.createRoom:
    case KugouSocialRoute.enterRoom:
    case KugouSocialRoute.addRoomSongs:
    case KugouSocialRoute.editRoomSongs:
    case KugouSocialRoute.roomHeartbeat:
      break;
    default:
      return;
  }
  // Log reads just once in the response phase. A failed write still leaves
  // its request visible in case the service performed it before disconnecting.
  if (route == KugouSocialRoute.playerSnapshot && !completed) return;
  final audio = noticeMap(request['audio']);
  final start = noticeMap(request['progress_info']);
  final progress = noticeMap(response?['progress_info']);
  final room = NoticeTarget.identifier(
    request['roomid'] ?? response?['roomid'],
  );
  final rights = [
    for (final row in noticeRows(response?['songs_info']).take(12))
      '${_recording(row['album_audio_id'] ?? row['audio_id'])}'
          ':${_number(row['canplay'])}/${_number(row['genting'])}'
          '/${_number(row['anchor_play'])}'
          '@${_number(noticeMap(row['hash_offset'])['start_ms'])}'
          '-${_number(noticeMap(row['hash_offset'])['end_ms'])}',
  ];
  traceKugouPlayback(
    'wire at=${DateTime.now().toIso8601String()} route=${route.name} '
    'phase=${completed ? 'response' : 'request'} room=${room.hashCode} '
    'action=${_number(request['action'] ?? request['act_type'])} '
    'auto=${_number(request['is_auto'])} event=${_number(request['event'])} '
    'from=${_recording(request['prev_song'])} '
    'to=${_recording(audio['audio_id'] ?? start['album_audio_id'])} '
    'writeSec=${_number(request['progress'] ?? start['progress'])} '
    'writePause=${_number(request['pause'] ?? start['pause'])} '
    'subver=${_number(request['subver'])} reused=${_number(response?['is_prev'])} '
    'roomSec=${_number(progress['progress'])} roomPause=${_number(response?['pause'])} '
    'serverTime=${_number(response?['timestamp'])} '
    'track=${_recording(progress['album_audio_id'])} '
    'list=${noticeText(response?['list_version']).hashCode} rights=${rights.join(',')}',
  );
}

int? _number(Object? value) => int.tryParse('$value');

int? _recording(Object? value) {
  final id = NoticeTarget.identifier(value);
  return id.isEmpty ? null : id.hashCode;
}
