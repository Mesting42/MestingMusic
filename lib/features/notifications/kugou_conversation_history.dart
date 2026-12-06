import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/network/music_http_client.dart';
import '../../core/network/music_network_diagnostics.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/data/kugou_short_token.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/domain/kugou_voice_message.dart';
import '../music_platform/domain/kugou_chat_content.dart';
import 'notification_models.dart';
import 'notification_sources.dart';
import 'notification_target.dart';

/// A page of the official long-chain synchronizer, not an invented all-history
/// index. The official client merges these rows into its account-scoped MsgDao;
/// it then builds its conversation list from that local database. An empty
/// initial cursor can only recover messages still retained by the service.
class KugouConversationHistoryPage {
  const KugouConversationHistoryPage({
    required this.cursor,
    required this.syncToken,
    required this.isEnd,
    required this.messages,
  });

  final String cursor;

  /// Native code stores `syt` locally; the next request still sends only `s`.
  /// Keep it separate so it cannot accidentally become a signature parameter.
  final String syncToken;
  final bool isEnd;
  final List<Map<String, dynamic>> messages;
}

/// Display metadata and the original typed message are kept separate. In
/// particular a generic notification target must not erase a system's raw tag.
class KugouConversationSummary {
  const KugouConversationSummary({
    required this.tag,
    required this.peerId,
    required this.title,
    required this.avatar,
    required this.time,
    required this.unreadCount,
    required this.lastMessage,
  });

  final String tag, peerId, title, avatar;
  final int time;

  /// Null means that the response did not establish an unread count. The UI
  /// must not present the number of recovered historical rows as unread.
  final int? unreadCount;
  final Map<String, dynamic> lastMessage;
  bool get isPrivate => peerId.isNotEmpty;
  String get preview {
    final payload = noticeMap(lastMessage['message']);
    final type = int.tryParse(
      '${payload['msgtype'] ?? lastMessage['msgtype']}',
    );
    return KugouVoiceMessage.isVoiceType(type)
        ? '[语音]'
        : KugouChatImage.isImageType(type)
        ? (type == 205 ? '[表情]' : '[图片]')
        : KugouChatContent.preview(kugouNoticeMessageBody(payload));
  }
}

/// Read-only transport for MsgLongChainPullProtocol.a from official 20.8.8.
/// No fetch/read/delete endpoint is invoked and reading never sends receipts.
/// Complete pages are returned atomically: failures cannot clear the caller's
/// local history or advance its durable cursor.
class KugouConversationHistoryRepository {
  const KugouConversationHistoryRepository(this.official);
  final KugouOfficialApi official;

  void _check(PlatformSession owner) {
    if (!official.isCurrent(owner) ||
        official.currentIdentity()?.kugouBiCredential !=
            owner.kugouBiCredential) {
      throw const KugouOfficialException('酷狗账号已变化，请重新进入消息中心');
    }
  }

  Future<KugouConversationHistoryPage> pull(
    PlatformSession owner, {
    String cursor = '',
  }) async {
    _check(owner);
    if (cursor.length > 8192) {
      throw const KugouOfficialException('消息同步位置无效，请重新同步');
    }
    try {
      final device = await official.device();
      _check(owner);
      final now = official.clock();
      final query = kugouNoticeParameters(owner, device, 'Android', now)
        ..remove('utype')
        ..remove('machine')
        ..['token'] = kugouNativeToken(
          owner,
          now.millisecondsSinceEpoch ~/ 1000,
        )
        ..['sv'] = '1';
      final body = jsonEncode({'s': cursor});
      query['signature'] = kugouNoticeSignature(owner, query, body);
      final response = await sendMusicRequest(
        client: official.client,
        platform: 'kugou',
        operation: MusicNetworkOperation.kugouSocialRead,
        timeout: const Duration(seconds: 18),
        maximumResponseBytes: 2 * 1024 * 1024,
        build: (abort) =>
            http.AbortableRequest(
                'POST',
                Uri.https(
                  'gateway.kugou.com',
                  '/msg.mobile/v3/sync/pull',
                  query,
                ),
                abortTrigger: abort,
              )
              ..followRedirects = false
              ..headers.addAll({
                'Content-Type': 'application/json;charset=utf-8',
                'Accept': 'application/json',
              })
              ..body = body,
      );
      _check(owner);
      if (response.statusCode != 200) {
        throw const KugouOfficialException('消息历史服务响应异常，请重试');
      }
      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map) throw const FormatException();
      return parsePage(
        Map<String, dynamic>.from(decoded),
        owner.userId,
        previousCursor: cursor,
      );
    } on KugouOfficialException {
      rethrow;
    } on MusicTransportException catch (error) {
      _check(owner);
      throw KugouOfficialException(error.message, outcome: error.outcome);
    } on Object {
      _check(owner);
      throw const KugouOfficialException('消息历史格式暂时无法读取，请重试');
    }
  }

  static String _syncPosition(Object? value) {
    if (value == null) return '';
    try {
      return kugouMessageCursor(value);
    } on FormatException {
      throw const KugouOfficialException('酷狗返回的消息同步位置无效，请重试');
    }
  }

  static KugouConversationHistoryPage parsePage(
    Map<String, dynamic> response,
    String ownerId, {
    String previousCursor = '',
    bool recoverCachedRows = false,
  }) {
    if ('${response['status']}' != '1') {
      final code = int.tryParse('${response['errcode']}');
      throw KugouOfficialException(
        '酷狗未确认消息历史读取${code == null ? '' : '（错误码 $code）'}',
        serviceCode: code,
        outcome: MusicNetworkOutcome.business,
      );
    }
    final end = response['is_end'];
    if (!const {'0', '1'}.contains('$end')) {
      throw const KugouOfficialException('酷狗未返回消息历史分页状态，请重试');
    }
    // The Android client reads both opaque tokens via JSONObject.optString.
    final cursor = _syncPosition(response['s']);
    final syncToken = _syncPosition(response['syt']);
    final isEnd = '$end' == '1';
    // A non-final unchanged/empty cursor would otherwise create an endless
    // restore loop. Keep the caller's saved messages and expose the failure.
    if (!isEnd && (cursor.isEmpty || cursor == previousCursor)) {
      throw const KugouOfficialException('酷狗消息历史同步未推进，请稍后重试');
    }
    final raw = response['list'];
    if (raw != null && raw is! List || raw is List && raw.length > 2000) {
      throw const KugouOfficialException('酷狗返回的消息历史列表无效，请重试');
    }
    final messages = <Map<String, dynamic>>[];
    for (final value in (raw as List?) ?? const []) {
      if (value is! Map) {
        if (recoverCachedRows) continue;
        throw const KugouOfficialException('酷狗返回的消息历史条目无效，请重试');
      }
      final row = Map<String, dynamic>.from(value);
      final message = noticeMap(row['message']);
      final type = int.tryParse('${message['msgtype'] ?? row['msgtype']}') ?? 0;
      if (type < 0 ||
          type == 93 ||
          const {2, 6, 7}.contains(int.tryParse('${row['type']}'))) {
        continue;
      }
      final rawTag = NoticeTarget.messageTag(row['tag']);
      final tag = NoticeTarget.canonicalKugouMessageTag(
        rawTag,
        ownerId,
        sender: row['uid'],
        recipient: row['to_uid'] ?? message['to_userid'],
      );
      if (rawTag.isNotEmpty && tag.isEmpty) continue;
      final private = NoticeTarget.kugouPeerFromTag(tag, ownerId).isNotEmpty;
      // The device field applies to system deliveries. Account-private
      // messages also appear in chain history after sending on another device.
      if (!private &&
          row['platform'] != null &&
          row['platform'] != '' &&
          row['platform'] != 'android') {
        continue;
      }
      if (tag.isEmpty ||
          NoticeTarget.identifier(row['msgid']).isEmpty ||
          message.isEmpty) {
        if (recoverCachedRows) continue;
        throw const KugouOfficialException('酷狗返回的消息历史标识无效，请重试');
      }
      // Commands are not content cards. Preserve all other system tags rather
      // than restricting them to the notification poll's music-only md filter.
      if (const {
        'syscmd',
        'offline',
        'offpull',
        'fetchaudio',
        'detect',
        'visitremind',
      }.contains(tag)) {
        continue;
      }
      messages.add(
        Map<String, dynamic>.unmodifiable({
          ...row,
          'tag': tag,
          'message': Map<String, dynamic>.unmodifiable(message),
        }),
      );
    }
    return KugouConversationHistoryPage(
      cursor: cursor,
      syncToken: syncToken,
      isEnd: isEnd,
      messages: List.unmodifiable(messages),
    );
  }

  /// Derive conversation summaries from the caller's merged, account-scoped
  /// message store. More than one system message with the same tag is one
  /// conversation, just as private messages sharing a chat tag are.
  static List<KugouConversationSummary> summarize(
    Iterable<Map<String, dynamic>> messages,
    String ownerId,
  ) {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final row in messages) {
      final tag = NoticeTarget.canonicalKugouMessageTag(
        row['tag'],
        ownerId,
        sender: row['uid'],
      );
      final messageType = int.tryParse(
        '${noticeMap(row['message'])['msgtype']}',
      );
      // MsgDao.getLatestMsgs excludes deleted/receipt-only rows from the
      // conversation index, while callers may still retain them in history.
      if (tag == 'mcomment2' ||
          '${row['isdelete']}' == '1' ||
          int.tryParse('${row['type']}') == 4 ||
          messageType == 283) {
        continue;
      }
      if (tag.isNotEmpty) (grouped[tag] ??= []).add(row);
    }
    final result = <KugouConversationSummary>[];
    for (final entry in grouped.entries) {
      final rows = entry.value..sort(_compareRows);
      final last = rows.last;
      final peerId = NoticeTarget.kugouPeerFromTag(entry.key, ownerId);
      String title = '', avatar = '';
      // App-owned receipt rows may carry explicit peer metadata. This is
      // distinct from message.nickname, which belongs to the sender.
      for (final row in rows.reversed) {
        if (title.isEmpty) title = noticeText(row['peer_name'], 100);
        if (avatar.isEmpty) avatar = _image(row['peer_avatar']);
        if (title.isNotEmpty && avatar.isNotEmpty) break;
      }
      // Do not relabel a private conversation with the owner's own nickname
      // or portrait when the most recent message was sent by the owner.
      for (final row in rows.reversed) {
        if (peerId.isNotEmpty && '${row['uid']}' == ownerId) continue;
        final payload = noticeMap(row['message']);
        final content = noticeMap(payload['content']);
        if (title.isEmpty) {
          // Empty envelope fields are common in synchronized system rows.
          // Keep searching the accepted sender metadata instead of masking it
          // with an empty string and labeling the channel as generic system.
          title =
              [
                    row['title'],
                    payload['title'],
                    payload['nickname'],
                    content['title'],
                  ]
                  .map((value) => noticeText(value, 100))
                  .where((s) => s.isNotEmpty)
                  .firstOrNull ??
              '';
        }
        if (avatar.isEmpty) {
          avatar =
              [
                row['icon'],
                payload['icon'],
                payload['user_pic'],
                payload['pic'],
                content['icon'],
              ].map(_image).where((s) => s.isNotEmpty).firstOrNull ??
              '';
        }
        if (title.isNotEmpty && avatar.isNotEmpty) break;
      }
      final unread = int.tryParse(
        '${last['unread_count'] ?? last['unreadCount']}',
      );
      result.add(
        KugouConversationSummary(
          tag: entry.key,
          peerId: peerId,
          title: title.isNotEmpty
              ? title
              : peerId.isNotEmpty
              ? '用户 $peerId'
              : '系统消息',
          avatar: avatar,
          time: _time(last['addtime']),
          unreadCount: unread != null && unread >= 0 ? unread : null,
          lastMessage: Map.unmodifiable(last),
        ),
      );
    }
    return result..sort((a, b) => b.time.compareTo(a.time));
  }

  static int _compareRows(Map<String, dynamic> a, Map<String, dynamic> b) {
    // Native MsgDao groups by tag and picks max(msgid), then orders summaries
    // by addtime. Timestamp skew must not replace the newest message preview.
    final id = (BigInt.tryParse('${a['msgid']}') ?? BigInt.zero).compareTo(
      BigInt.tryParse('${b['msgid']}') ?? BigInt.zero,
    );
    return id != 0 ? id : _time(a['addtime']).compareTo(_time(b['addtime']));
  }

  static int _time(Object? raw) {
    final value = int.tryParse('$raw') ?? 0;
    return value > 0 && value < 100000000000 ? value * 1000 : value;
  }

  static String _image(Object? raw) {
    final value = raw is String ? raw : '';
    final uri = Uri.tryParse(value);
    return value.length <= 2048 &&
            uri != null &&
            const {'http', 'https'}.contains(uri.scheme) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? value
        : '';
  }
}
