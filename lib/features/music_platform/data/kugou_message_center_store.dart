import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../notifications/kugou_conversation_history.dart';
import '../../notifications/notification_models.dart';
import '../../notifications/notification_sources.dart'
    show kugouInvitationTarget, kugouMessageSection;
import '../../notifications/notification_target.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import 'kugou_official_api.dart';
import 'kugou_social_repository.dart';

/// One live store per account, shared by the message center and private chat.
/// Refreshing credentials disposes the old store, while its on-disk history
/// remains scoped to the same account rather than to a short-lived token.
final kugouMessageCenterStoreProvider =
    Provider.family<KugouMessageCenterStore, String>((ref, ownerId) {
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
      // The store's lifetime follows the login, so a new avatar does not
      // disconnect open conversations from the incoming-message stream.
      final owner = ref.read(platformAccountProvider).value;
      if (owner == null || owner.ownerId != ownerId) {
        throw const KugouOfficialException('酷狗账号已变化，请重新进入消息中心');
      }
      final official = ref.watch(kugouSocialRepositoryProvider).api.official;
      final store = KugouMessageCenterStore(
        owner: owner,
        isCurrent: () =>
            official.isCurrent(owner) &&
            official.currentIdentity()?.kugouBiCredential ==
                owner.kugouBiCredential,
        pull: (cursor) => KugouConversationHistoryRepository(
          official,
        ).pull(owner, cursor: cursor),
      );
      ref.onDispose(store.dispose);
      return store;
    });

/// The server is a synchronizer, not a separate conversation-list endpoint.
/// Persist complete accepted pages with their cursor so a process restart does
/// not make old conversations disappear. No credential is written to disk.
class KugouMessageCenterStore extends ChangeNotifier {
  KugouMessageCenterStore({
    required this.owner,
    required this.isCurrent,
    required this.pull,
    Future<File?> Function()? cacheFile,
  }) : _cacheFile = cacheFile;

  final PlatformSession owner;
  final bool Function() isCurrent;
  final Future<KugouConversationHistoryPage> Function(String cursor) pull;
  final Future<File?> Function()? _cacheFile;
  final _rows = <String, Map<String, dynamic>>{};
  final _read = <String, String>{};
  List<KugouConversationSummary>? _summaries;
  Map<String, int>? _liveUnread;
  static const _maxCacheBytes = 16 * 1024 * 1024;
  Future<void>? _restoration;
  Future<void> _writeTail = Future.value();
  bool _disposed = false;
  bool syncing = false, hasMore = true;
  String cursor = '', error = '', storageError = '';

  bool get _current => !_disposed && isCurrent();
  String get _syncAuthorization =>
      '${owner.kugouAppId}:${owner.kugouBiCredential != null}';
  List<KugouConversationSummary> get conversations => _summaries ??=
      KugouConversationHistoryRepository.summarize(_rows.values, owner.userId);

  /// Category views read the same accepted messages without deleting them or
  /// changing the synchronization cursor. Unknown/system content stays visible.
  String _sectionOf(Map<String, dynamic> row) {
    if (kugouInvitationTarget(row) != null) return 'invites';
    final explicit = kugouMessageSection(row);
    if (explicit.isNotEmpty) return explicit;
    return NoticeTarget.kugouPeerFromTag('${row['tag']}', owner.userId).isEmpty
        ? 'system'
        : 'private';
  }

  List<Map<String, dynamic>> sectionMessages(String section) => [
    for (final row in _rows.values)
      if (_sectionOf(row) == section) row,
  ];

  List<KugouConversationSummary> conversationsOutside(String section) =>
      KugouConversationHistoryRepository.summarize(
        _rows.values.where((row) => kugouMessageSection(row) != section),
        owner.userId,
      );

  List<KugouConversationSummary> _sectionConversations(String section) =>
      KugouConversationHistoryRepository.summarize(
        sectionMessages(section),
        owner.userId,
      );

  static const _inviteReadPrefix = 'invite-read:';

  int sectionUnread(String section) {
    if (section == 'invites') {
      return sectionMessages(section).where((row) {
        final tag = '${row['tag']}';
        final id = BigInt.tryParse('${row['msgid']}');
        final chatRead = BigInt.tryParse(_read[tag] ?? '') ?? BigInt.zero;
        final inviteRead =
            BigInt.tryParse(_read['$_inviteReadPrefix$tag'] ?? '') ??
            BigInt.zero;
        return id != null &&
            id > chatRead &&
            id > inviteRead &&
            kugouInvitationTarget(row)?.id != owner.userId &&
            (row['_mestUnread'] == true ||
                (int.tryParse('${row['unread_count']}') ?? 0) > 0);
      }).length;
    }
    return _sectionConversations(
      section,
    ).fold(0, (count, row) => count + (unread(row) ?? 0));
  }

  Future<void> markSectionOpened(String section) async {
    await restore();
    if (!_current) return;
    if (section == 'invites') {
      // The invitation shortcut must not mark other private messages read.
      for (final row in sectionMessages(section)) {
        final key = '$_inviteReadPrefix${row['tag']}';
        final id = BigInt.tryParse('${row['msgid']}');
        if (id != null &&
            id > (BigInt.tryParse(_read[key] ?? '') ?? BigInt.zero)) {
          _read[key] = '$id';
        }
      }
      notifyListeners();
      await _persist();
      return;
    }
    for (final conversation in _sectionConversations(section)) {
      await markOpened(conversation);
    }
  }

  /// Reuses the same unread values as the inbox rows, including local reads.
  int get unreadTotal =>
      conversations.fold(0, (total, row) => total + (unread(row) ?? 0));

  List<Map<String, dynamic>> messages(String tag) => [
    for (final row in _rows.values)
      if (row['tag'] ==
          NoticeTarget.canonicalKugouMessageTag(tag, owner.userId))
        row,
  ];

  /// Recent accepted room tags can help an upgrade recover a pair room
  /// before it has ever saved a dedicated room hint.
  Future<List<Map<String, dynamic>>> togetherRoomHints() async {
    await restore();
    if (!_current) return const [];
    final rows = _rows.values.where((row) {
      final tag = '${row['tag']}';
      return tag == 'gentingsys' ||
          tag.startsWith('genting:') ||
          tag.startsWith('chat:') &&
              '${noticeMap(row['message'])['msgtype'] ?? row['msgtype']}' ==
                  '273';
    }).toList();
    rows.sort((left, right) {
      final a = BigInt.tryParse('${left['msgid']}') ?? BigInt.zero;
      final b = BigInt.tryParse('${right['msgid']}') ?? BigInt.zero;
      return b.compareTo(a);
    });
    return rows.take(100).toList(growable: false);
  }

  int? unread(KugouConversationSummary conversation) {
    final read = BigInt.tryParse(_read[conversation.tag] ?? '');
    final last = BigInt.tryParse('${conversation.lastMessage['msgid']}');
    if (read != null && last != null && read >= last) return 0;
    // Live rows can omit unread_count. Count only new, identified inbound
    // messages recorded for this account and above the local read watermark.
    final local = (_liveUnread ??= _indexLiveUnread())[conversation.tag] ?? 0;
    final server = conversation.unreadCount ?? 0;
    if (local > server) return local;
    return conversation.unreadCount;
  }

  Map<String, int> _indexLiveUnread() {
    final counts = <String, int>{};
    for (final row in _rows.values) {
      if (row['_mestUnread'] != true) continue;
      final tag = '${row['tag']}';
      final read = BigInt.tryParse(_read[tag] ?? '');
      final id = BigInt.tryParse('${row['msgid']}');
      if (id != null && (read == null || id > read)) {
        counts.update(tag, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  Future<File?> _file() async {
    if (_cacheFile != null) return _cacheFile();
    final root = await getApplicationSupportDirectory();
    final account = sha256.convert(utf8.encode(owner.ownerId));
    return File('${root.path}/music_platform/messages/$account.json');
  }

  Future<void> restore() => _restoration ??= _restore();

  Future<void> _restore() async {
    if (!_current) return;
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return;
      if (await file.length() > _maxCacheBytes) {
        throw const FormatException('History cache too large');
      }
      final data = noticeMap(jsonDecode(await file.readAsString()));
      if (!_current) return;
      if (!const {1, 2}.contains(data['version']) ||
          data['owner'] != owner.ownerId ||
          data['messages'] is! List ||
          data['cursor'] is! String ||
          (data['cursor'] as String).length > 8192) {
        throw const FormatException('Unknown history cache');
      }
      // The per-network-page limit applies to each chunk. A durable cache
      // contains many pages, so apply validation to the entire snapshot.
      final cached = data['messages'] as List;
      final validated = <Map<String, dynamic>>[];
      for (var offset = 0; offset < cached.length; offset += 1000) {
        validated.addAll(_parseRows(cached.skip(offset).take(1000).toList()));
      }
      _merge(validated);
      // v1 could advance past private rows excluded by the old device filter.
      // Replay the chain once and merge it into the existing snapshot and reads.
      // The standard account can expose conversations the prior login did
      // not return. Keep accepted rows and read markers, and replay its cursor.
      if (data['version'] == 2 &&
          data['syncAuthorization'] == _syncAuthorization) {
        cursor = data['cursor'] as String;
        hasMore = data['hasMore'] != false;
      }
      for (final entry in noticeMap(data['read']).entries) {
        final invitation = entry.key.startsWith(_inviteReadPrefix);
        final canonical = NoticeTarget.canonicalKugouMessageTag(
          invitation
              ? entry.key.substring(_inviteReadPrefix.length)
              : entry.key,
          owner.userId,
        );
        final tag = canonical.isEmpty
            ? ''
            : invitation
            ? '$_inviteReadPrefix$canonical'
            : canonical;
        final id = BigInt.tryParse(NoticeTarget.identifier(entry.value));
        final previous = BigInt.tryParse(_read[tag] ?? '');
        if (tag.isNotEmpty &&
            id != null &&
            (previous == null || id > previous)) {
          _read[tag] = id.toString();
        }
      }
    } on Object {
      if (_current) storageError = '本机消息历史暂时无法读取，正在尝试从酷狗恢复';
    } finally {
      if (_current) notifyListeners();
    }
  }

  List<Map<String, dynamic>> _parseRows(List rows) =>
      KugouConversationHistoryRepository.parsePage(
        {'status': 1, 'is_end': 1, 'list': rows},
        owner.userId,
        recoverCachedRows: true,
      ).messages;

  bool _merge(Iterable<Map<String, dynamic>> rows, {bool live = false}) {
    var changed = false;
    for (final row in rows) {
      final id = '${row['msgid']}';
      final tag = NoticeTarget.canonicalKugouMessageTag(
        row['tag'],
        owner.userId,
        sender: row['uid'],
      );
      if (tag.isEmpty) continue;
      final key = '$tag\u0000$id';
      final previous = _rows[key];
      // Retain explicit peer details from our receipt until a network row
      // includes them. Refresh other fields from the authoritative row.
      final sender = NoticeTarget.identifier(row['uid']);
      final merged = {
        ...?previous,
        ...row,
        'tag': tag,
        // Sync and realtime reads can finish in either order at startup. A
        // genuine inbound delivery remains unread even when sync inserted its
        // row first. The per-conversation read watermark suppresses duplicates
        // that have already been opened, including after a process restart.
        if (live &&
            sender != owner.userId &&
            (sender.isNotEmpty || _sectionOf({...row, 'tag': tag}) == 'system'))
          '_mestUnread': true,
      };
      if (previous != null && jsonEncode(previous) == jsonEncode(merged)) {
        continue;
      }
      _rows[key] = Map.unmodifiable(merged);
      changed = true;
    }
    if (changed) {
      _summaries = null;
      _liveUnread = null;
    }
    return changed;
  }

  /// Limit work per gesture, not the recovered history. The caller can continue
  /// from the committed cursor; a failed or non-advancing page changes no rows.
  Future<void> synchronize({int maxPages = 4}) async {
    if (syncing) return;
    await restore();
    if (!_current || syncing) return;
    syncing = true;
    error = '';
    notifyListeners();
    try {
      for (var i = 0; i < maxPages; i++) {
        final page = await pull(cursor);
        if (!_current) return;
        final changed = _merge(page.messages, live: !hasMore);
        final next = page.cursor.isEmpty && page.isEnd ? cursor : page.cursor;
        final positionChanged = cursor != next || hasMore == page.isEnd;
        cursor = next;
        hasMore = !page.isEnd;
        if (changed || positionChanged || storageError.isNotEmpty) {
          await _persist();
        }
        if (!_current) return;
        notifyListeners();
        if (page.isEnd) break;
      }
    } on Object catch (failure) {
      if (_current) {
        error = failure is KugouOfficialException
            ? failure.message
            : '消息历史暂时无法同步，请重试';
      }
    } finally {
      syncing = false;
      if (_current) notifyListeners();
    }
  }

  /// Persist a genuine send receipt. Pending/failed messages never enter this
  /// store and a cache error must not turn an accepted send into a retry.
  Future<void> recordConfirmed({
    required String tag,
    required String id,
    required Map<String, Object?> payload,
    required String peerName,
    String peerAvatar = '',
    DateTime? time,
  }) async {
    await restore();
    if (!_current ||
        NoticeTarget.identifier(id).isEmpty ||
        NoticeTarget.messageTag(tag).isEmpty) {
      return;
    }
    _merge([
      {
        'tag': tag,
        'msgid': id,
        'uid': owner.userId,
        'type': 0,
        'addtime': (time ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000,
        'message': payload,
        'peer_name': peerName,
        'peer_avatar': peerAvatar,
        'unread_count': 0,
      },
    ]);
    notifyListeners();
    await _persist();
  }

  Future<void> mergeConversation(Iterable<Map<String, dynamic>> rows) async {
    await restore();
    if (!_current) return;
    if (!_merge(rows)) return;
    await _persist();
    if (_current) notifyListeners();
  }

  /// Cache a verified sender portrait/name alongside its accepted row. The
  /// original tag, unread count, payload, cursor and message ID stay intact.
  Future<void> confirmSender(
    KugouConversationSummary conversation,
    KugouContact sender,
  ) async {
    if (!_current || sender.id == owner.userId) return;
    final key = '${conversation.tag}\u0000${conversation.lastMessage['msgid']}';
    final current = _rows[key];
    if (current == null) return;
    final expected = conversation.isPrivate
        ? conversation.peerId
        : NoticeTarget.identifier(current['uid']);
    if (expected != sender.id) return;
    final changed = _merge([
      {
        ...current,
        if (sender.name.isNotEmpty) 'peer_name': sender.name,
        if (sender.avatar.isNotEmpty) 'peer_avatar': sender.avatar,
      },
    ]);
    if (!changed) return;
    notifyListeners();
    await _persist();
  }

  /// Foreground poll and offline fetch feed the same durable history. Their
  /// cursors remain independent of the long-chain sync position.
  Future<void> mergeReceived(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty || !_current) return;
    await restore();
    if (!_current || !_merge(_parseRows(rows), live: true)) return;
    notifyListeners();
    await _persist();
  }

  Future<void> markOpened(KugouConversationSummary conversation) =>
      markViewed(conversation.tag, '${conversation.lastMessage['msgid']}');

  Future<void> markViewed(String tag, String messageId) async {
    await restore();
    tag = NoticeTarget.canonicalKugouMessageTag(tag, owner.userId);
    if (!_current || tag.isEmpty) return;
    final id = BigInt.tryParse(NoticeTarget.identifier(messageId));
    final previous = BigInt.tryParse(_read[tag] ?? '');
    if (id == null || (previous != null && previous >= id)) return;
    _read[tag] = messageId;
    _liveUnread = null;
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() async {
    final body = jsonEncode({
      'version': 2,
      'owner': owner.ownerId,
      'cursor': cursor,
      'syncAuthorization': _syncAuthorization,
      'hasMore': hasMore,
      'read': _read,
      'messages': _rows.values.toList(),
    });
    _writeTail = _writeTail
        .then((_) async {
          if (!_current) return;
          if (utf8.encode(body).length > _maxCacheBytes) {
            throw const FormatException('History cache limit');
          }
          final file = await _file();
          if (file == null || !_current) return;
          await file.parent.create(recursive: true);
          // Give each write its own temporary path, including across account
          // changes while an older write is finishing.
          final draft = await file.parent.createTemp('.message-history-');
          final pending = File('${draft.path}/snapshot.json');
          try {
            await pending.writeAsString(body, flush: true);
            if (!_current) return;
            await pending.rename(file.path);
          } finally {
            if (await pending.exists()) await pending.delete();
            await draft.delete();
          }
          if (_current) storageError = '';
        })
        .catchError((Object _) {
          if (_current) storageError = '消息已读取，但本机历史保存失败，请重试';
        });
    await _writeTail;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
