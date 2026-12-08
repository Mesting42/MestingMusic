import '../../themes/theme_pack/bikini_chat.dart';
import '../../themes/theme_pack/theme_pack.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/widgets/beta_content_insets.dart';

import '../../kugou_together/kugou_friend_listen_repository.dart';
import '../../notifications/kugou_conversation_history.dart';
import '../../notifications/notification_models.dart';
import '../../notifications/notification_sources.dart';
import '../data/kugou_message_center_store.dart';
import '../data/kugou_official_api.dart';
import '../data/kugou_social_repository.dart';
import '../domain/platform_session.dart';
import '../domain/kugou_chat_content.dart';
import '../music_platform_providers.dart';
import 'platform_avatar.dart';
import 'platform_design.dart';
import 'kugou_chat_message_body.dart';

String kugouConversationTime(int value) {
  if (value <= 0 || value > 253402300799999) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(value);
  final now = DateTime.now();
  String two(int number) => '$number'.padLeft(2, '0');
  if (time.year == now.year && time.month == now.month && time.day == now.day) {
    return '${two(time.hour)}:${two(time.minute)}';
  }
  return time.year == now.year
      ? '${time.month}月${time.day}日'
      : '${time.year}/${two(time.month)}/${two(time.day)}';
}

class KugouUnreadBadge extends StatelessWidget {
  const KugouUnreadBadge(this.count, {this.dot = false, super.key});

  final int count;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    const red = Color(0xFFD62B50);
    return Semantics(
      label: '有 $count 条未读消息',
      excludeSemantics: true,
      child: dot
          ? const SizedBox.square(
              dimension: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(color: red, shape: BoxShape.circle),
              ),
            )
          : Container(
              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              decoration: const ShapeDecoration(
                color: red,
                shape: StadiumBorder(),
              ),
              child: Align(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
    );
  }
}

/// Group nearby messages, but always put a time label above a new day.
String kugouChatTime(int value, int? previous, {DateTime? now}) {
  if (value <= 0 || value > 253402300799999) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(value);
  final day = DateUtils.dateOnly(time);
  if (previous != null &&
      previous > 0 &&
      previous <= value &&
      value - previous < const Duration(minutes: 4).inMilliseconds &&
      DateUtils.isSameDay(
        time,
        DateTime.fromMillisecondsSinceEpoch(previous),
      )) {
    return '';
  }
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final hours = '${time.hour}'.padLeft(2, '0');
  final minutes = '${time.minute}'.padLeft(2, '0');
  final clock = '$hours:$minutes';
  if (day == today) return clock;
  if (day == DateTime(today.year, today.month, today.day - 1)) {
    return '昨天 $clock';
  }
  final date = '${time.month}月${time.day}日';
  return '${time.year == today.year ? '' : '${time.year}年'}$date $clock';
}

class KugouChatTimeSeparator extends StatelessWidget {
  const KugouChatTimeSeparator(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 10),
    child: Center(
      child: hasBikiniTheme(context)
          ? BikiniChatTimestamp(label)
          : Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
    ),
  );
}

/// Both private and official/system conversations use the same honest summary:
/// an absent unread count remains absent, and the original avatar/tag is kept.
class KugouConversationTile extends StatelessWidget {
  const KugouConversationTile({
    required this.conversation,
    required this.unread,
    required this.onTap,
    this.avatar,
    super.key,
  });
  final KugouConversationSummary conversation;
  final String? avatar;
  final int? unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    key: ValueKey('conversation:${conversation.tag}'),
    leading: (avatar ?? conversation.avatar).isNotEmpty
        ? PlatformAvatar(url: avatar ?? conversation.avatar, size: 48)
        : CircleAvatar(
            child: Icon(
              conversation.isPrivate
                  ? CupertinoIcons.person_fill
                  : CupertinoIcons.bell_fill,
            ),
          ),
    title: Text(
      conversation.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    // The durable row retains the original payload. Render its named/image
    // expressions here immediately, before a private conversation is opened.
    subtitle: Builder(
      builder: (context) {
        final payload = noticeMap(conversation.lastMessage['message']);
        final type = int.tryParse(
          '${payload['msgtype'] ?? conversation.lastMessage['msgtype']}',
        );
        final text = kugouNoticeMessageBody(payload);
        final fallback = conversation.preview.isEmpty
            ? '[消息]'
            : conversation.preview;
        return KugouChatMessageBody(
          text: type == 201 && text.isNotEmpty ? text : fallback,
          image: KugouChatImage.fromPayload(type, payload),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          preview: true,
        );
      },
    ),
    trailing: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          kugouConversationTime(conversation.time),
          style: Theme.of(context).textTheme.labelSmall,
        ),
        if (unread != null && unread! > 0) ...[
          const SizedBox(height: 4),
          KugouUnreadBadge(
            unread!,
            dot: !conversation.isPrivate && unread == 1,
          ),
        ],
      ],
    ),
    onTap: onTap,
  );
}

/// System tags have history too. They must open a history page rather than a
/// single notification preview or a private-message composer for a fake UID.
class KugouSystemConversation extends ConsumerStatefulWidget {
  const KugouSystemConversation({
    required this.owner,
    required this.conversation,
    required this.store,
    required this.onInvite,
    super.key,
  });
  final PlatformSession owner;
  final KugouConversationSummary conversation;
  final KugouMessageCenterStore store;
  final ValueChanged<KugouFriendInvitation> onInvite;
  @override
  ConsumerState<KugouSystemConversation> createState() =>
      _SystemConversationState();
}

class _SystemConversationState extends ConsumerState<KugouSystemConversation> {
  bool _busy = false, _more = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  List<Map<String, dynamic>> get _rows {
    final result = widget.store.messages(widget.conversation.tag);
    result.sort(
      (a, b) => (BigInt.tryParse('${a['msgid']}') ?? BigInt.zero).compareTo(
        BigInt.tryParse('${b['msgid']}') ?? BigInt.zero,
      ),
    );
    return result;
  }

  Future<void> _load({bool older = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final rows = await ref
          .read(kugouSocialRepositoryProvider)
          .conversationHistory(
            widget.owner,
            widget.conversation.tag,
            before: older && _rows.isNotEmpty ? '${_rows.first['msgid']}' : '',
          );
      await widget.store.mergeConversation(rows);
      if (!mounted) return;
      // Refresh may load deliveries newer than the summary we opened.
      if (ModalRoute.of(context)?.isCurrent ?? true) {
        final newest = _rows.lastOrNull;
        if (newest != null) {
          unawaited(
            widget.store.markViewed(
              widget.conversation.tag,
              '${newest['msgid']}',
            ),
          );
        }
      }
      setState(() => _more = rows.length >= 30);
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _error = error is KugouOfficialException
              ? error.message
              : '消息历史暂时无法读取，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(platformAccountProvider).value;
    if (current?.ownerId != widget.owner.ownerId ||
        current?.token != widget.owner.token ||
        current?.kugouStandardToken != widget.owner.kugouStandardToken ||
        current?.kugouBiCredential != widget.owner.kugouBiCredential) {
      return const PlatformPageFrame(
        title: '消息',
        child: Center(child: Text('酷狗账号已变化')),
      );
    }
    final rows = _rows;
    final controls = <Widget>[
      if (_busy) const Center(child: CupertinoActivityIndicator()),
      if (_error.isNotEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Text(_error),
              TextButton(
                onPressed: () => unawaited(_load()),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      if (_more && rows.isNotEmpty)
        TextButton(
          onPressed: _busy ? null : () => unawaited(_load(older: true)),
          child: const Text('加载更早消息'),
        ),
      if (!_busy && _error.isEmpty && rows.isEmpty)
        const Padding(
          padding: EdgeInsets.all(36),
          child: Center(child: Text('暂时没有消息记录')),
        ),
    ];
    return PlatformPageFrame(
      title: widget.conversation.title,
      child: MusicRefreshIndicator(
        windowsOnly: true,
        onRefresh: _load,
        child: Builder(
          builder: (context) => ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            // This page also lives below the floating player and navigation.
            // Reserve the same measured chrome clearance as the inbox itself.
            padding: EdgeInsets.fromLTRB(
              18,
              8,
              18,
              BetaContentInsets.musicBottomOf(context, 24),
            ),
            itemCount: controls.length + rows.length,
            itemBuilder: (context, index) {
              if (index < controls.length) return controls[index];
              final row = rows[index - controls.length];
              final body = kugouNoticeMessageBody(row['message']);
              final payload = noticeMap(row['message']);
              final image = KugouChatImage.fromPayload(
                int.tryParse('${payload['msgtype'] ?? row['msgtype']}'),
                payload,
              );
              final invite = KugouFriendInvitation.decode(row);
              final rawTime = int.tryParse('${row['addtime']}') ?? 0;
              final millis = rawTime < 100000000000 ? rawTime * 1000 : rawTime;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: Text(
                        kugouConversationTime(millis),
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                  ),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          KugouChatMessageBody(
                            selectable: widget.conversation.tag != 'gentingsys',
                            image: image,
                            text: body.isNotEmpty
                                ? body
                                : invite != null
                                ? '${invite.inviter.displayName}邀请你一起听'
                                : '[消息内容暂不支持显示]',
                          ),
                          if (invite != null)
                            TextButton(
                              onPressed: () => widget.onInvite(invite),
                              child: const Text('查看邀请'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
