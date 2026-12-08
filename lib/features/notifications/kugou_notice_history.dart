import 'dart:convert';
import '../../core/network/music_http_client.dart';
import '../../core/network/music_network_diagnostics.dart';
import '../music_platform/data/kugou_short_token.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/domain/kugou_voice_message.dart';
import '../music_platform/domain/kugou_chat_content.dart';
import '../music_platform/domain/kugou_chat_song.dart';
import '../music_platform/domain/kugou_private_message.dart';
import 'package:http/http.dart' as http;
import 'notification_models.dart';
import 'notification_sources.dart';
import 'notification_target.dart';

class KugouNoticeChatMessage {
  const KugouNoticeChatMessage({
    required this.id,
    required this.sender,
    required this.text,
    required this.time,
    this.tag = '',
    this.type,
    this.voice,
    this.image,
    this.song,
    this.togetherInvitation,
    this.friendshipEstablished = false,
  });
  final String id, sender, text;

  /// Preserve the verified conversation origin when a typed invitation passes
  /// through the private-chat view model. Concept 273 is not a gentingsys row.
  final String tag;
  final int time;
  final int? type;
  final KugouVoiceMessage? voice;
  final KugouChatImage? image;
  final KugouChatSong? song;
  final Map<String, dynamic>? togetherInvitation;
  final bool friendshipEstablished;

  bool get isFriendship => type == KugouPrivateMessage.friendshipType;
}

/// A genuine friendship-established event supplies a known start date. A
/// custom source-8 alert or the oldest retained chat row cannot establish it.
/// Require a fresh mutual relation so an old event cannot outlive an unfollow.
int? kugouMutualFollowDays(
  Iterable<KugouNoticeChatMessage> messages,
  int? relation, {
  DateTime? now,
}) {
  if (relation != 3) return null;
  final current = now ?? DateTime.now();
  var start = 0;
  for (final message in messages) {
    if (message.friendshipEstablished &&
        message.time > start &&
        message.time <= current.millisecondsSinceEpoch) {
      start = message.time;
    }
  }
  if (start <= 0) return null;
  final date = DateTime.fromMillisecondsSinceEpoch(start);
  final today = DateTime.utc(current.year, current.month, current.day);
  final firstDay = DateTime.utc(date.year, date.month, date.day);
  return today.difference(firstDay).inDays + 1;
}

/// Official MsgHistoryProtocol.a reads one exact conversation tag. It does not
/// mark a message as read, send a message, or invoke the official application.
Future<List<KugouNoticeChatMessage>> readKugouNoticeHistory(
  NoticeAccount account,
  NoticeTarget target, {
  String before = '',
  String machine = 'Android',
}) async => parseKugouNoticeHistory(
  await readKugouNoticeHistoryPayload(
    account,
    target,
    before: before,
    machine: machine,
  ),
);

/// Keep authentication and pagination in the same transport when a caller
/// needs to parse a particular officially typed message payload.
Future<Map<String, dynamic>> readKugouNoticeHistoryPayload(
  NoticeAccount account,
  NoticeTarget target, {
  String before = '',
  String machine = 'Android',
}) => _readKugouMessagePayload(
  account.identity,
  target: target,
  before: before,
  machine: machine,
);

/// Official Concept friend offline messages are fetched separately from the
/// system poll and the main-app long-chain cursor. No read receipt is sent.
Future<Map<String, dynamic>> readKugouConceptOfflinePayload(
  NoticeAccount account,
) => _readKugouMessagePayload(kugouConceptMessageIdentity(account.identity));

Future<Map<String, dynamic>> _readKugouMessagePayload(
  PlatformSession identity, {
  NoticeTarget? target,
  String before = '',
  String machine = 'Android',
}) async {
  if (target != null && target.tag.isEmpty) {
    throw const FormatException('Missing conversation tag');
  }
  final now = DateTime.now();
  final query =
      kugouNoticeParameters(
          identity,
          await readKugouNoticeDevice(),
          machine,
          now,
        )
        ..remove('utype')
        ..remove('machine')
        ..addAll({
          'token': kugouNativeToken(
            identity,
            now.millisecondsSinceEpoch ~/ 1000,
          ),
          if (identity.kugouAppId == 3116) 'clientver': '11590',
          if (target == null) 'machine': machine,
          if (target != null) ...{
            'tag': target.tag,
            'filter': '1',
            'pagesize': '30',
            if (NoticeTarget.identifier(before).isNotEmpty) 'maxid': before,
          },
        });
  query['signature'] = kugouNoticeSignature(identity, query, '');
  final client = MusicHttpClient();
  try {
    final response = await sendMusicRequest(
      client: client,
      platform: 'kugou',
      operation: MusicNetworkOperation.other,
      maximumResponseBytes: 1024 * 1024,
      build: (abort) => http.AbortableRequest(
        'GET',
        Uri.https(
          'gateway.kugou.com',
          target == null
              ? '/msg.mobile/v3/sync/fetch'
              : '/msg.mobile/v3/msgtag/history',
          query,
        ),
        abortTrigger: abort,
      )..followRedirects = false,
    );
    if (response.statusCode != 200) {
      throw const FormatException('Conversation unavailable');
    }
    final data = noticeMap(jsonDecode(utf8.decode(response.bodyBytes)));
    if ('${data['status']}' != '1' || data['list'] is! List) {
      throw const FormatException('Conversation not confirmed');
    }
    return data;
  } finally {
    client.close();
  }
}

List<KugouNoticeChatMessage> parseKugouNoticeHistory(
  Map<String, dynamic> response,
) {
  if ('${response['status']}' != '1' || response['list'] is! List) {
    throw const FormatException('Conversation not confirmed');
  }
  final messages = <KugouNoticeChatMessage>[];
  for (final row in noticeRows(response['list'])) {
    final id = NoticeTarget.identifier(row['msgid']);
    if (id.isEmpty) continue;
    final payload = noticeMap(row['message']);
    final type = int.tryParse('${payload['msgtype'] ?? row['msgtype']}');
    final isVoice = KugouVoiceMessage.isVoiceType(type);
    final voice = isVoice
        ? KugouVoiceMessage.fromPayload(
            payload['url'],
            type == KugouVoiceMessage.type
                ? payload['timelen']
                : payload['duration'],
          )
        : null;
    final text = kugouNoticeMessageBody(row['message']);
    final isImage = KugouChatImage.isImageType(type);
    final image = KugouChatImage.fromPayload(type, payload);
    final song = KugouChatSong.fromPayload(type, payload);
    final time = int.tryParse('${row['addtime']}') ?? 0;
    messages.add(
      KugouNoticeChatMessage(
        id: id,
        sender: NoticeTarget.identifier(row['uid']),
        text: type == KugouPrivateMessage.friendshipType
            ? _friendshipText(payload)
            : isVoice
            ? (voice == null ? '语音暂不可播放' : '[语音]')
            : isImage
            ? (image == null
                  ? '${type == 205 ? '表情' : '图片'}暂不可显示'
                  : '[${image.label}]')
            : type == KugouChatSong.type
            ? (song == null ? '歌曲暂不可打开' : '[分享歌曲] ${song.title}')
            : (text.isEmpty ? '[消息内容]' : text),
        time: time > 0 && time < 100000000000 ? time * 1000 : time,
        tag: NoticeTarget.messageTag(row['tag']),
        type: type,
        voice: voice,
        image: image,
        song: song,
        togetherInvitation:
            kugouInvitationTarget({
                  ...row,
                  'tag': row['tag'] ?? 'gentingsys',
                }) ==
                null
            ? null
            : Map.unmodifiable(payload),
        friendshipEstablished:
            type == KugouPrivateMessage.friendshipType &&
            '${payload['source']}' != '8',
      ),
    );
  }
  return messages..sort((a, b) => a.time.compareTo(b.time));
}

String _friendshipText(Map<String, dynamic> payload) {
  // The official delegate accepts a custom alert only for source 8.
  final alert = noticeText(payload['alert']);
  return '${payload['source']}' == '8' && alert.isNotEmpty
      ? alert
      : KugouPrivateMessage.friendshipGreeting;
}
