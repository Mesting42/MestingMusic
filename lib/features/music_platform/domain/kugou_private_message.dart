import 'kugou_voice_message.dart';
import 'kugou_chat_content.dart';
import 'kugou_chat_song.dart';
import '../../../shared/models/track.dart';

/// The ordinary ChatFragment sender uses 201/203. Uikit's 801/803 types belong
/// to a different message component and must not be used for a friend's chat.
/// Keep the wire codec independent from recording, HTTP and presentation.
abstract final class KugouPrivateMessage {
  static const textType = 201;

  /// Official ChatFragment dispatches this type to its centered friend event.
  static const friendshipType = 223;
  static const friendshipGreeting = '我们已经是好友啦，快来打个招呼吧！';

  static Map<String, Object?> text(String value, {required String nickname}) =>
      _base(textType, value.trim(), nickname);

  static Map<String, Object?> voice(
    KugouVoiceMessage recording, {
    required String nickname,
  }) => {
    ..._base(KugouVoiceMessage.type, '[语音]', nickname),
    // The upload receipt identifies the BSS object. The original service URL
    // travels with the message, while playback uses its HTTPS CDN equivalent.
    'url': recording.uri
        .replace(scheme: 'http', host: 'voicemsg.bssdlbig.kugou.com')
        .toString(),
    'timelen': recording.seconds,
  };

  /// Photos carry the confirmed BSS URL and physical dimensions. The private
  /// `locPath` used by the official pending-message cache stays on the device.
  static Map<String, Object?> image(
    KugouChatImage image, {
    required String nickname,
  }) => {
    ..._base(202, '[图片]', nickname),
    'url': image.uri.toString(),
    'isOriginal': false,
    'width': image.width,
    'height': image.height,
  };

  /// Type 251 is ChatFragment's song card. Its nested object is shared by
  /// incoming parsing and outgoing serialization so hashes cannot drift.
  static Map<String, Object?> song(Track track, {required String nickname}) {
    final song = KugouChatSong.fromTrack(track);
    if (song == null) throw const FormatException('无效的酷狗歌曲');
    return {
      ..._base(KugouChatSong.type, '[分享歌曲]', nickname),
      'data': song.data,
    };
  }

  static Map<String, Object?> _base(
    int type,
    String alert,
    String nickname,
  ) => {
    'msgtype': type,
    'alert': alert,
    'nickname': nickname,
    // Mesting identifies its own generic source; no official UI entry number,
    // location, local recording path or editor telemetry is impersonated.
    'source': 0,
    'follow_source': 0,
  };
}
