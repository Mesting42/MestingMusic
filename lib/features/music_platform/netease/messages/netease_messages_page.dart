import '../../../../shared/widgets/scroll_viewport_edges.dart';
import '../../../../core/platform/windows_desktop.dart';
import '../together/netease_together_panel.dart';
import '../together/netease_together_controller.dart'
    show NeteaseTogetherInvitation;
import '../../domain/platform_session.dart';
import '../../presentation/shared_playlist_chat_card.dart';
import '../../presentation/together_invitation_card.dart';
import '../together/together_source_sync.dart';
import '../../../player/presentation/beta_playback_actions.dart';
import '../../../../shared/models/track.dart';
import '../../../../shared/widgets/track_artwork.dart';
import '../../../../shared/widgets/music_glass_segments.dart';
import '../../presentation/platform_lazy_list.dart';
import '../../../../shared/widgets/beta_content_insets.dart';
import '../../../../shared/widgets/music_refresh_indicator.dart';
import '../../../../shared/widgets/music_loading_scope.dart';
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../shared/widgets/artwork_image.dart';
import '../../../../shared/widgets/round_avatar_frame.dart';
import '../../../../shared/widgets/beta_glass_action.dart';
import '../../../../shared/widgets/beta_glass_controls.dart';
import '../../../../shared/widgets/beta_bottom_search.dart';
import '../../../../shared/widgets/beta_page_search_layout.dart';
import '../../../../shared/widgets/beta_page_motion.dart';
import '../../../../shared/widgets/beta_swipe_pages.dart';
import '../../../../shared/widgets/keyboard_visibility_builder.dart';
import '../../platform_backend_providers.dart';
import '../../presentation/platform_design.dart';
import '../../../../shared/widgets/chat_message_input.dart';
import '../../presentation/platform_comments_page.dart';
import '../netease_music_repository.dart';
import '../netease_features_page.dart';
import '../netease_features_repository.dart';
import '../netease_user_page.dart';
import '../../domain/platform_search_user.dart';
import '../full/netease_together_page.dart';
import '../together/desktop_netease_together_room.dart';
import '../full/netease_entity_picker.dart';
import '../netease_user_providers.dart';
import '../../platform_profile_provider.dart';
import 'netease_messages_repository.dart';
import 'netease_emojis.dart';
import 'netease_message_card_view.dart';
import 'netease_message_diagnostic_action.dart';
import 'netease_unread.dart';
import '../../../../shared/widgets/beta_popup_menu_button.dart';
import '../../../themes/music_typography.dart';
import '../../../themes/theme_pack/bikini_chat.dart';
import '../../../themes/theme_pack/theme_pack.dart';

/// A conversation stays on the same stack as its message inbox. Pushing it on
/// the application root split a two-step Back sequence across the root and tab
/// navigators, allowing Android's next edge gesture to leave the Activity.
Future<T?> _open<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(betaContentRoute<T>(page));

String neteaseMessageTime(DateTime time) {
  if (time.millisecondsSinceEpoch == 0) return '';
  final now = DateTime.now(), delta = DateTime.now().difference(time);
  if (delta.inMinutes < 1) return '刚刚';
  if (now.year == time.year && now.month == time.month && now.day == time.day) {
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }
  return '${time.year == now.year ? '' : '${time.year}/'}${time.month}/${time.day}';
}

class NeteasePersonAvatar extends ConsumerWidget {
  const NeteasePersonAvatar(
    this.person, {
    this.size = 48,
    this.avatarUrl,
    super.key,
  });
  final NeteasePerson person;
  final double size;
  final String? avatarUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(
      platformAccountAvatarProvider('netease:${person.id}'),
    );
    final url = account.isNotEmpty
        ? account
        : avatarUrl?.isNotEmpty == true
        ? avatarUrl!
        : person.avatar;
    return RoundAvatarFrame(
      size: size,
      child: url.isEmpty
          ? ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const Icon(CupertinoIcons.person_fill),
            )
          : ArtworkImage(uri: url, fit: BoxFit.cover),
    );
  }
}

final _neteaseChatPeerAvatarProvider = FutureProvider.autoDispose
    .family<String, String>(
      (ref, id) async =>
          (await ref.watch(neteaseUserRepositoryProvider).profile(id)).avatar,
      retry: (_, _) => null,
    );

/// A page owns polling only while visible. The conversation itself remains in
/// NetEase, and the together session has independent application ownership.
abstract class _MessageState<T extends ConsumerStatefulWidget>
    extends ConsumerState<T>
    with WidgetsBindingObserver {
  late final NeteaseMessagesRepository repository;
  bool foreground = true;
  bool get current =>
      mounted &&
      ref.read(usesNeteaseProvider) &&
      ref.read(neteaseMessagesRepositoryProvider).music.credential ==
          repository.music.credential;
  @override
  void initState() {
    super.initState();
    repository = ref.read(neteaseMessagesRepositoryProvider);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget stale() => const PlatformPageFrame(
    title: '我的消息',
    child: Center(child: Text('账号已变化，请返回后重新打开')),
  );
}

class NeteaseMessagesPage extends ConsumerStatefulWidget {
  const NeteaseMessagesPage({super.key});
  @override
  ConsumerState<NeteaseMessagesPage> createState() =>
      _NeteaseMessagesPageState();
}

class _NeteaseMessagesPageState extends _MessageState<NeteaseMessagesPage> {
  final _conversations = <NeteaseConversation>[];
  Map<String, int> _counts = {};
  int _conversationRevision = 0, _visibleRevision = -1;
  int? _visibleReadRevision;
  String? _visibleFilter;
  List<NeteaseConversation> _visible = const [];
  Map<String, int>? _lastRawCounts;
  int _countsDataRevision = -1, _countsReadRevision = -1;
  Map<String, int> _visibleTotals = const {};
  String _filter = '';
  bool _managing = false, _managingBusy = false;
  final _selectedPeers = <String>{};
  String? _error;
  bool _busy = false, _more = true;
  int _offset = 0;
  late final _search = BetaPageSearchController(
    hintText: '搜索消息或联系人',
    onSubmitted: _filterList,
    onChanged: _filterList,
    onCleared: () => _filterList(''),
  );
  void _filterList(String value) {
    if (mounted) setState(() => _filter = value);
  }

  @override
  void initState() {
    super.initState();
    if (isWindowsDesktop && current) {
      final cached = repository.cachedInbox;
      if (cached != null) {
        _conversations.addAll(cached);
        _offset = cached.length;
        _more = cached.length >= 30;
      }
      _counts = repository.cachedCounts;
    }
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool next = false}) async {
    if (_busy || !current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final list = await repository.conversations(next ? _offset : 0);
      if (!current) return;
      setState(() {
        if (!next) {
          _conversations.clear();
          _offset = 0;
        }
        _offset += list.length;
        final ids = _conversations.map((c) => c.peer.id).toSet();
        _conversations.addAll(list.where((c) => ids.add(c.peer.id)));
        _conversationRevision++;
        _more = list.length >= 30;
      });
      try {
        final counts = await repository.counts();
        if (current) {
          repository.rememberCounts(counts);
          setState(() => _counts = counts);
        }
      } catch (_) {
        /* Conversation reading remains useful if counts fail. */
      }
    } catch (e) {
      if (current) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggleSelection(String id) => setState(() {
    if (!_selectedPeers.add(id)) _selectedPeers.remove(id);
  });

  Future<void> _manageSelected({required bool remove}) async {
    if (_managingBusy || !current) return;
    // Take a snapshot before a dialog or disk write. Newer arrivals must not
    // be acknowledged or hidden by this older selection.
    final selected = _conversations
        .where((row) => _selectedPeers.contains(row.peer.id))
        .toList(growable: false);
    if (selected.isEmpty) return;
    if (remove) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('删除所选会话？'),
          content: const Text('仅从本应用的会话列表移除，聊天记录保留。收到新消息后，会话会重新出现。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              child: const Text('删除会话'),
            ),
          ],
        ),
      );
      if (confirmed != true || !current) return;
    }
    setState(() => _managingBusy = true);
    try {
      if (remove) {
        await repository.removeConversations(selected);
      } else {
        repository.markConversationsRead(selected);
      }
      if (!current) return;
      setState(() {
        _selectedPeers.clear();
        _conversationRevision++;
      });
    } catch (error) {
      if (current) setState(() => _error = '操作未完成，请重试：$error');
    } finally {
      if (mounted) setState(() => _managingBusy = false);
    }
  }

  Widget _managementToolbar() => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      8,
      16,
      BetaContentInsets.musicBottomOf(context, 12),
    ),
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      child: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              onPressed: _selectedPeers.isEmpty || _managingBusy
                  ? null
                  : () => _manageSelected(remove: false),
              icon: const Icon(CupertinoIcons.check_mark_circled),
              label: const Text('标记已读'),
            ),
          ),
          Expanded(
            child: TextButton.icon(
              onPressed: _selectedPeers.isEmpty || _managingBusy
                  ? null
                  : () => _manageSelected(remove: true),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              icon: const Icon(CupertinoIcons.trash),
              label: Text(_managingBusy ? '处理中…' : '删除会话'),
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _chat(NeteasePerson peer) async {
    await _open<void>(context, NeteaseChatPage(peer: peer));
    if (current) await _load();
  }

  Widget _category(
    String title,
    String subtitle,
    IconData icon,
    Color color,
    int count,
    NeteaseNoticeKind kind, {
    bool horizontal = false,
  }) {
    Future<void> open() async {
      await _open<void>(context, NeteaseNoticesPage(initial: kind));
      if (current) await _load();
    }

    final avatar = CircleAvatar(
      radius: horizontal ? 23 : 26,
      backgroundColor: color,
      child: Icon(icon, color: Colors.white),
    );
    if (horizontal) {
      return Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Column(
              spacing: 7,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    avatar,
                    if (count > 0)
                      Positioned(
                        right: -12,
                        top: -3,
                        child: NeteaseUnreadBadge(count),
                      ),
                  ],
                ),
                Text(title, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      );
    }
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
      leading: avatar,
      title: Text(
        title,
        style: const TextStyle(fontWeight: MusicTypography.titleWeight),
      ),
      subtitle: Text(subtitle),
      trailing: count > 0
          ? NeteaseUnreadBadge(count)
          : const Icon(CupertinoIcons.chevron_right, size: 16),
      onTap: open,
    );
  }

  /// Loading indicators and search focus do not change conversation data.
  /// Read receipts do: include their revision so unread badges refresh at once.
  List<NeteaseConversation> _visibleConversations(int readRevision) {
    if (_visibleRevision == _conversationRevision &&
        _visibleReadRevision == readRevision &&
        _visibleFilter == _filter) {
      return _visible;
    }
    final query = _filter.toLowerCase();
    _visible = _conversations
        .where((row) => !repository.isConversationHidden(row))
        .map(repository.visibleConversation)
        .where(
          (c) => '${c.peer.name} ${_chatText(c.last)}'.toLowerCase().contains(
            query,
          ),
        )
        .toList(growable: false);
    _visibleRevision = _conversationRevision;
    _visibleReadRevision = readRevision;
    _visibleFilter = _filter;
    return _visible;
  }

  Map<String, int> _visibleCounts(int readRevision) {
    if (_countsDataRevision == _conversationRevision &&
        _countsReadRevision == readRevision &&
        identical(_lastRawCounts, _counts)) {
      return _visibleTotals;
    }
    _visibleTotals = repository.visibleCounts(_counts);
    _countsDataRevision = _conversationRevision;
    _countsReadRevision = readRevision;
    _lastRawCounts = _counts;
    return _visibleTotals;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(neteaseMessagesRepositoryProvider);
    ref.watch(usesNeteaseProvider);
    if (!current) return stale();
    final readRevision =
        ref.watch(neteaseMessageReadRevisionProvider).value ?? 0;
    final counts = _visibleCounts(readRevision);
    final list = _visibleConversations(readRevision);
    return BetaPageSearchLayout(
      controller: _search,
      child: PlatformPageFrame(
        title: _managing ? '已选 ${_selectedPeers.length} 项' : '我的消息',
        actions: [
          if (_managing) ...[
            TextButton(
              onPressed: _managingBusy
                  ? null
                  : () => setState(() {
                      _managing = false;
                      _selectedPeers.clear();
                    }),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: _managingBusy || list.isEmpty
                  ? null
                  : () => setState(() {
                      final ids = list.map((row) => row.peer.id).toSet();
                      if (ids.every(_selectedPeers.contains)) {
                        _selectedPeers.removeAll(ids);
                      } else {
                        _selectedPeers.addAll(ids);
                      }
                    }),
              child: Text(
                list.isNotEmpty &&
                        list.every(
                          (row) => _selectedPeers.contains(row.peer.id),
                        )
                    ? '取消全选'
                    : '全选',
              ),
            ),
          ] else ...[
            BetaGlassAction(
              label: '发起聊天',
              icon: CupertinoIcons.person_add,
              blue: false,
              onPressed: () async {
                final peer = await _open<NeteasePerson>(
                  context,
                  const NeteaseFriendsPage(),
                );
                if (peer != null && current) await _chat(peer);
              },
            ),
            TextButton(
              onPressed: () => setState(() => _managing = true),
              child: const Text('管理'),
            ),
          ],
        ],
        child: Column(
          children: [
            Expanded(
              child: MusicRefreshIndicator(
                onRefresh: _load,
                child: buildPlatformLazyList(
                  padding: _managing
                      ? EdgeInsets.zero
                      : BetaContentInsets.musicPaddingOf(
                          context,
                          EdgeInsets.zero,
                        ),
                  physics: const AlwaysScrollableScrollPhysics(),
                  header: [
                    if (_filter.isEmpty) ...[
                      LayoutBuilder(
                        builder: (context, bounds) {
                          final row =
                              isWindowsDesktop && bounds.maxWidth >= 420;
                          final entries = [
                            _category(
                              '新增粉丝',
                              '关注你的朋友',
                              CupertinoIcons.person_fill,
                              const Color(0xFFFF4D63),
                              counts['newFollowerCount'] ?? 0,
                              NeteaseNoticeKind.fans,
                              horizontal: row,
                            ),
                            _category(
                              '评论和@提及',
                              '查看评论、回复和提及',
                              CupertinoIcons.chat_bubble_text_fill,
                              const Color(0xFF289AD9),
                              (counts['commentCount'] ?? 0) +
                                  (counts['forwardCount'] ?? 0),
                              NeteaseNoticeKind.comments,
                              horizontal: row,
                            ),
                            _category(
                              '赞和通知',
                              '互动与平台通知',
                              CupertinoIcons.hand_thumbsup_fill,
                              const Color(0xFFFFB634),
                              counts['noticeCount'] ?? 0,
                              NeteaseNoticeKind.notices,
                              horizontal: row,
                            ),
                          ];
                          return row
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                  child: Row(
                                    spacing: 8,
                                    children: [
                                      for (final entry in entries)
                                        Expanded(child: entry),
                                    ],
                                  ),
                                )
                              : Column(children: entries);
                        },
                      ),
                      const Divider(indent: 22, endIndent: 22),
                    ],
                    if (_error != null) _MessageFeedback(_error!, retry: _load),
                    // Returning from chat refreshes read receipts in place. Inserting
                    // a loading header would shift every retained conversation while
                    // the pop animation is still revealing the inbox.
                    if (_busy && _conversations.isEmpty)
                      const MusicLoadingPlaceholder(
                        child: Padding(
                          padding: EdgeInsets.all(20),
                          child: Center(child: BetaActivityIndicator()),
                        ),
                      ),
                  ],
                  itemCount: list.length,
                  itemBuilder: (context, index) {
                    final conversation = list[index];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 8,
                      ),
                      leading: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_managing) ...[
                            Semantics(
                              checked: _selectedPeers.contains(
                                conversation.peer.id,
                              ),
                              child: Icon(
                                _selectedPeers.contains(conversation.peer.id)
                                    ? CupertinoIcons.check_mark_circled_solid
                                    : CupertinoIcons.circle,
                                color:
                                    _selectedPeers.contains(
                                      conversation.peer.id,
                                    )
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.outline,
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          NeteasePersonAvatar(conversation.peer, size: 54),
                        ],
                      ),
                      title: Text(
                        conversation.peer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: MusicTypography.titleWeight,
                        ),
                      ),
                      subtitle: Text(
                        conversation.last.isOutgoingTogetherInvitation(
                              repository.self,
                            )
                            ? '你已发送一起听邀请'
                            : conversation.last.image.isEmpty
                            ? _chatText(conversation.last)
                            : '[图片]',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            neteaseMessageTime(conversation.last.time),
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          if (conversation.unread > 0) ...[
                            const SizedBox(height: 5),
                            NeteaseUnreadBadge(conversation.unread),
                          ],
                        ],
                      ),
                      onTap: _managingBusy
                          ? null
                          : () => _managing
                                ? _toggleSelection(conversation.peer.id)
                                : _chat(conversation.peer),
                    );
                  },
                  footer: [
                    if (!_busy && _error == null && list.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Text(
                          '暂无会话，可从好友列表选择朋友开始聊天',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    if (_more && _conversations.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.all(22),
                        child: BetaGlassButton(
                          onPressed: _busy ? null : () => _load(next: true),
                          child: const Text('更多会话'),
                        ),
                      ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
            if (_managing) _managementToolbar(),
          ],
        ),
      ),
    );
  }
}

class _MessageFeedback extends StatelessWidget {
  const _MessageFeedback(this.text, {this.retry});
  final String text;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      children: [
        Text(text, textAlign: TextAlign.center),
        if (retry != null) ...[
          const SizedBox(height: 12),
          BetaGlassButton(onPressed: retry, child: const Text('重新加载')),
        ],
      ],
    ),
  );
}

/// Friends and recent contacts are immediately available; online search is an
/// optional way to start a new conversation, never a prerequisite to replying.
class NeteaseFriendsPage extends ConsumerStatefulWidget {
  const NeteaseFriendsPage({super.key});
  @override
  ConsumerState<NeteaseFriendsPage> createState() => _NeteaseFriendsPageState();
}

class _NeteaseFriendsPageState extends _MessageState<NeteaseFriendsPage> {
  final _people = <NeteasePerson>[];
  List<NeteasePerson>? _results;
  int _peopleRevision = 0, _matchedRevision = -1;
  String? _matchedFilter;
  List<NeteasePerson>? _matchedResults;
  List<NeteasePerson> _matchedPeople = const [];
  String _filter = '';
  String? _error;
  bool _busy = false, _more = false;
  int _offset = 0, _epoch = 0;
  late final _search = BetaPageSearchController(
    hintText: '搜索朋友',
    onSubmitted: _online,
    onChanged: (value) {
      _epoch++;
      setState(() {
        _filter = value;
        _results = null;
        _busy = false;
      });
    },
    onCleared: () {
      _epoch++;
      setState(() {
        _filter = '';
        _results = null;
        _busy = false;
      });
    },
  );
  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _epoch++;
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy || !current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final friends = await repository.friends(_offset);
      if (!current) return;
      final ids = _people.map((p) => p.id).toSet();
      setState(() {
        _people.addAll(friends.where((p) => ids.add(p.id)));
        _peopleRevision++;
        _offset += friends.length;
        _more = friends.length >= 50;
      });
      if (_offset == friends.length) {
        try {
          final conversations = await repository.conversations();
          if (current) {
            setState(() {
              _people.addAll(
                conversations.map((c) => c.peer).where((p) => ids.add(p.id)),
              );
              _peopleRevision++;
            });
          }
        } catch (_) {
          /* The friend list does not depend on private history. */
        }
      }
    } catch (e) {
      if (current) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _online(String query) async {
    if (query.trim().isEmpty || !current) return;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await repository.music.call('/search', {
        'keywords': query.trim(),
        'type': 1002,
        'limit': 50,
      });
      final result = NeteaseMusicRepository.object(r['result']);
      if (current && epoch == _epoch) {
        setState(
          () => _results = NeteaseMusicRepository.rows(
            result['userprofiles'],
          ).map(NeteasePerson.parse).toList(),
        );
      }
    } catch (e) {
      if (current && epoch == _epoch) setState(() => _error = '$e');
    } finally {
      if (mounted && epoch == _epoch) setState(() => _busy = false);
    }
  }

  List<NeteasePerson> get _visiblePeople {
    if (_matchedRevision == _peopleRevision &&
        _matchedFilter == _filter &&
        identical(_matchedResults, _results)) {
      return _matchedPeople;
    }
    final query = _filter.toLowerCase();
    _matchedPeople =
        (_results ?? _people.where((p) => p.name.toLowerCase().contains(query)))
            .where((p) => p.id.isNotEmpty && p.id != repository.self)
            .toList(growable: false);
    _matchedRevision = _peopleRevision;
    _matchedFilter = _filter;
    _matchedResults = _results;
    return _matchedPeople;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(neteaseMessagesRepositoryProvider);
    ref.watch(usesNeteaseProvider);
    if (!current) return stale();
    final people = _visiblePeople;
    return BetaPageSearchLayout(
      controller: _search,
      child: PlatformPageFrame(
        title: '选择朋友',
        child: buildPlatformLazyList(
          padding: BetaContentInsets.musicPaddingOf(context, EdgeInsets.zero),
          header: [
            if (_error != null) _MessageFeedback(_error!, retry: _load),
            if (_busy)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: BetaActivityIndicator(),
                ),
              ),
          ],
          itemCount: people.length,
          itemBuilder: (context, index) {
            final person = people[index];
            return ListTile(
              leading: NeteasePersonAvatar(person),
              title: Text(person.name),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 22,
                vertical: 6,
              ),
              onTap: () => Navigator.of(context).pop(person),
            );
          },
          footer: [
            if (!_busy && people.isEmpty)
              const _MessageFeedback('暂无匹配的朋友，可以在底部搜索网易云用户'),
            if (_more && _results == null)
              Padding(
                padding: const EdgeInsets.all(22),
                child: BetaGlassButton(
                  onPressed: _busy ? null : _load,
                  child: const Text('更多朋友'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class NeteaseChatPage extends ConsumerStatefulWidget {
  const NeteaseChatPage({required this.peer, this.share, super.key});
  final NeteasePerson peer;
  final NeteaseChatShare? share;
  @override
  ConsumerState<NeteaseChatPage> createState() => _NeteaseChatPageState();
}

class _NeteaseChatPageState extends _MessageState<NeteaseChatPage> {
  final _draft = TextEditingController();
  final _messages = <NeteaseChatMessage>[];
  final _scroll = ScrollController();
  Timer? _poll;
  DateTime _nextPeerProfileRead = DateTime.now().add(
    const Duration(minutes: 1),
  );
  Uint8List? _picture;
  NeteaseChatShare? _share;
  String? _error;
  bool _loading = false,
      _quietLoad = false,
      _sending = false,
      _emojis = false,
      _attachments = false,
      _more = false,
      _uncertain = false;
  @override
  void initState() {
    super.initState();
    _share = widget.share;
    final cached = isWindowsDesktop && current
        ? repository.cachedChat(widget.peer.id)
        : null;
    if (cached != null) {
      _messages.addAll(cached);
      _more = cached.length >= 30;
      WidgetsBinding.instance.addPostFrameCallback((_) => _displayedLatest());
    }
    _scroll.addListener(_displayedLatest);
    Future.microtask(() => _load(quiet: cached != null));
    _poll = Timer.periodic(const Duration(seconds: 8), (_) {
      if (foreground &&
          current &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        _load(quiet: true);
        if (widget.peer.id.isNotEmpty &&
            DateTime.now().isAfter(_nextPeerProfileRead)) {
          _nextPeerProfileRead = DateTime.now().add(const Duration(minutes: 1));
          ref.invalidate(_neteaseChatPeerAvatarProvider(widget.peer.id));
        }
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _draft.clear();
    _draft.dispose();
    _picture = null;
    _scroll.dispose();
    super.dispose();
  }

  void _displayedLatest() {
    if (!current ||
        !foreground ||
        !(ModalRoute.of(context)?.isCurrent ?? false) ||
        !_scroll.hasClients ||
        _scroll.offset > 80 ||
        _messages.isEmpty) {
      return;
    }
    repository.reads.displayed(widget.peer.id, _messages.first.time);
  }

  Future<void> _load({bool older = false, bool quiet = false}) async {
    if (_loading || !current) return;
    setState(() {
      _loading = true;
      _quietLoad = quiet;
      if (!quiet) _error = null;
    });
    try {
      final before = older && _messages.isNotEmpty
          ? _messages.last.time.millisecondsSinceEpoch
          : 0;
      final rows = await repository.history(widget.peer.id, before);
      if (!current) return;
      setState(() {
        final byId = {for (final m in _messages) m.id: m};
        for (final row in rows) {
          final previous = byId[row.id];
          if ((previous?.sharedSong == null || row.sharedSong != null) &&
              (previous?.sharedPlaylist == null ||
                  row.sharedPlaylist != null)) {
            byId[row.id] = row;
          }
        }
        _messages
          ..clear()
          ..addAll(
            byId.values.toList()..sort((a, b) => b.time.compareTo(a.time)),
          );
        if (older || !quiet) _more = rows.length >= 30;
        _uncertain = false;
      });
      if (isWindowsDesktop) repository.rememberChat(widget.peer.id, _messages);
      WidgetsBinding.instance.addPostFrameCallback((_) => _displayedLatest());
    } catch (e) {
      if (current && !quiet) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Selection only prepares a draft. Sending still requires the user's tap.
  Future<void> _pickSong() async {
    final picked = await Navigator.of(context).push<NeteasePickedEntity>(
      MestingPageRoute(
        builder: (_) =>
            const NeteaseEntityPicker(kind: 'song', includeDetails: true),
      ),
    );
    if (picked != null && current) {
      setState(() {
        _share = NeteaseChatShare('song', picked.id, picked.name);
        _picture = null;
        _attachments = false;
      });
    }
  }

  Future<void> _pickPicture() async {
    if (_sending || !current) return;
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 90,
      );
      if (image == null || !current) return;
      final bytes = await image.readAsBytes();
      if (current) {
        setState(() {
          _picture = bytes;
          _emojis = false;
        });
      }
    } catch (_) {
      if (current) setState(() => _error = '图片未能读取，请重新选择');
    }
  }

  Future<void> _send() async {
    if (_sending || _uncertain || !current) return;
    final text = _draft.text.trim(), picture = _picture;
    final share = _share;
    if (text.isEmpty && picture == null && share == null) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      List<NeteaseChatMessage> rows;
      if (picture != null) {
        final codec = await ui.instantiateImageCodec(picture);
        final frame = await codec.getNextFrame();
        final width = frame.image.width, height = frame.image.height;
        frame.image.dispose();
        codec.dispose();
        if (!current) return;
        rows = await repository.sendPicture(
          widget.peer.id,
          picture,
          width,
          height,
        );
      } else if (share != null) {
        rows = await repository.sendResource(widget.peer.id, share, text);
      } else {
        rows = await repository.sendText(widget.peer.id, text);
      }
      if (!current) return;
      setState(() {
        if (picture != null) {
          _picture = null;
        } else {
          _share = null;
          if (_draft.text.trim() == text) _draft.clear();
        }
        final ids = _messages.map((m) => m.id).toSet();
        _messages.insertAll(0, rows.where((m) => ids.add(m.id)));
      });
      if (isWindowsDesktop) repository.rememberChat(widget.peer.id, _messages);
      await _load(quiet: true);
      if (_scroll.hasClients) {
        await _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    } catch (e) {
      if (current) {
        setState(() {
          _uncertain = true;
          _error = '$e\n草稿已保留，请先刷新聊天核对是否送达，再决定是否重发。';
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _appendEmoji(String emoji) {
    final selection = _draft.selection;
    final at = selection.isValid ? selection.start : _draft.text.length;
    final end = selection.isValid ? selection.end : at;
    _draft.value = TextEditingValue(
      text: _draft.text.replaceRange(at, end, emoji),
      selection: TextSelection.collapsed(offset: at + emoji.length),
    );
  }

  Widget _messageList(String? peerAvatar) => ListView.builder(
    controller: _scroll,
    reverse: true,
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    itemCount: _messages.length + 1,
    itemBuilder: (context, index) {
      if (index == _messages.length) {
        return Column(
          children: [
            if (_loading && !_quietLoad)
              const Padding(
                padding: EdgeInsets.all(16),
                child: BetaActivityIndicator(),
              ),
            if (_more)
              BetaGlassButton(
                onPressed: _loading ? null : () => _load(older: true),
                child: const Text('更早的消息'),
              ),
            if (!_loading && _messages.isEmpty)
              const _MessageFeedback('和朋友打个招呼吧'),
          ],
        );
      }
      final message = _messages[index];
      final source = TogetherSourcePreference.parse(message.text);
      final inviteText = message.togetherInvitationText;
      final invitation = NeteaseTogetherInvitation.parse(inviteText ?? '');
      final mine =
          message.from.id == repository.self ||
          message.isOutgoingTogetherInvitation(repository.self);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Column(
          children: [
            BikiniChatTimestamp(neteaseMessageTime(message.time)),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: mine
                  ? MainAxisAlignment.end
                  : MainAxisAlignment.start,
              children: [
                if (!mine) ...[
                  Semantics(
                    button: true,
                    label: '查看${widget.peer.name}的个人主页',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.peer.id.isEmpty
                          ? null
                          : () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              openNeteaseUser(
                                context,
                                PlatformSearchUser(
                                  id: widget.peer.id,
                                  nickname: widget.peer.name,
                                  avatar: widget.peer.avatar,
                                ),
                              );
                            },
                      child: NeteasePersonAvatar(
                        widget.peer,
                        size: 36,
                        avatarUrl: peerAvatar,
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                ],
                Flexible(
                  child: invitation != null
                      ? FutureBuilder<Track?>(
                          future: repository.invitationTrack(invitation.songId),
                          builder: (context, snapshot) => TogetherInvitationCard(
                            title:
                                snapshot.data?.title ??
                                message.togetherSongTitle,
                            cover: snapshot.data?.coverAsset ?? '',
                            artist: snapshot.data?.artist ?? '',
                            onJoin: !current
                                ? null
                                : () async {
                                    if (isWindowsDesktop) {
                                      if (mine) {
                                        await showDesktopNeteaseTogetherRoom(
                                          context,
                                          ref,
                                        );
                                      } else {
                                        await acceptDesktopNeteaseTogetherInvitation(
                                          context,
                                          ref,
                                          inviteText!,
                                        );
                                      }
                                      return;
                                    }
                                    await _open<void>(
                                      context,
                                      NeteaseTogetherPage(
                                        invitation: mine ? null : inviteText,
                                      ),
                                    );
                                  },
                            actionLabel: mine ? '查看一起听' : '加入一起听',
                          ),
                        )
                      : source != null
                      ? _TogetherSourceCard(source: source)
                      : _ChatMessageSurface(
                          mine: mine,
                          togetherRecord: message.card?.togetherRecord == true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (message.sharedSong case final song?)
                                _SharedSongMessage(
                                  song: song,
                                  note: message.shareNote,
                                  onPlay: () => playBetaSelection(
                                    context,
                                    ref,
                                    song,
                                    stillCurrent: () => current,
                                  ),
                                )
                              else if (message.sharedPlaylist
                                  case final playlist?)
                                SharedPlaylistChatCard(
                                  identity: (
                                    platform: MusicPlatform.netease,
                                    id: playlist.id,
                                  ),
                                  title: playlist.title,
                                  cover: playlist.cover,
                                  note: message.shareNote,
                                  onOpen: !current
                                      ? null
                                      : () => openNeteaseItem(
                                          context,
                                          NeteaseItem(
                                            id: playlist.id,
                                            name: playlist.title,
                                            cover: playlist.cover,
                                            kind: NeteaseEntity.playlist,
                                          ),
                                        ),
                                )
                              else if (message.card != null)
                                NeteaseMessageCardView(
                                  card: message.card!,
                                  time: message.time,
                                  peer: widget.peer,
                                  self: message.from.id == repository.self
                                      ? message.from
                                      : message.to,
                                )
                              else if (message.image.isNotEmpty)
                                GestureDetector(
                                  onTap: () => _open<void>(
                                    context,
                                    PlatformPageFrame(
                                      title: '图片',
                                      child: InteractiveViewer(
                                        child: Center(
                                          child: ArtworkImage(
                                            uri: message.image,
                                            fit: BoxFit.contain,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(9),
                                    child: ArtworkImage(
                                      uri: message.image,
                                      width: 180,
                                      height: 220,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                )
                              else
                                SelectableText(
                                  displayNeteaseEmojis(message.text),
                                  style: const TextStyle(
                                    fontSize: MusicTypography.calloutSize,
                                    height: 1.45,
                                    fontFamilyFallback: [
                                      'Noto Color Emoji',
                                      'Apple Color Emoji',
                                      'Segoe UI Emoji',
                                    ],
                                  ),
                                ),
                              if (message.diagnostics != null)
                                NeteaseMessageDiagnosticAction(
                                  report: message.diagnostics!,
                                  isCurrent: () => current,
                                ),
                            ],
                          ),
                        ),
                ),
                if (mine) ...[
                  const SizedBox(width: 9),
                  NeteasePersonAvatar(message.from, size: 36),
                ],
              ],
            ),
          ],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final peerAvatar = current && widget.peer.id.isNotEmpty
        ? ref.watch(_neteaseChatPeerAvatarProvider(widget.peer.id)).value
        : null;
    ref.watch(neteaseMessagesRepositoryProvider);
    ref.watch(usesNeteaseProvider);
    if (!current) return stale();
    return KeyboardVisibilityBuilder(
      builder: (context, keyboard) => PlatformPageFrame(
        musicChrome: false,
        title: widget.peer.name,
        centerTitle: true,
        titleWeight: MusicTypography.titleWeight,
        titleFontSize: MediaQuery.sizeOf(context).width < 360 ? 16 : 18,
        actions: [
          Tooltip(
            message: '一起听',
            child: BetaGlassButton(
              label: '一起听',
              height: 40,
              width: MediaQuery.sizeOf(context).width < 360 ? 44 : null,
              horizontalPadding: 10,
              blue: false,
              onPressed: () => isWindowsDesktop
                  ? showNeteaseTogetherPanel(context, invitee: widget.peer)
                  : _open<void>(
                      context,
                      NeteaseTogetherPage(invitee: widget.peer),
                    ),
              child: MediaQuery.sizeOf(context).width < 360
                  ? const Icon(CupertinoIcons.headphones, size: 18)
                  : const Text(
                      '一起听',
                      style: TextStyle(
                        fontSize: MusicTypography.footnoteSize,
                        fontWeight: MusicTypography.bodyWeight,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 4),
          BetaPopupMenuButton<String>(
            tooltip: '聊天菜单',
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'refresh', child: Text('刷新消息')),
              PopupMenuItem(value: 'earlier', child: Text('查看更早消息')),
            ],
            onSelected: (value) => _load(older: value == 'earlier'),
          ),
        ],
        child: BikiniChatBackdrop(
          // The background reaches the bottom controls. The flex layout
          // reserves their measured height above the keyboard and safe area,
          // including multiline input and any attachment or emoji panel.
          child: Column(
            children: [
              Expanded(
                child: ScrollViewportEdges(
                  top: false,
                  child: _messageList(peerAvatar),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Column(
                    children: [
                      Text(
                        _error!,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                      ),
                      BetaGlassButton(
                        onPressed: _loading || _sending ? null : _load,
                        child: const Text('刷新聊天'),
                      ),
                    ],
                  ),
                ),
              if (_picture != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(
                          _picture!,
                          width: 90,
                          height: 90,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _draft.text.isEmpty
                              ? '图片已选择，点击发送'
                              : '图片已选择，发送后文字保留为草稿',
                        ),
                      ),
                      BetaGlassAction(
                        label: '移除图片',
                        icon: CupertinoIcons.xmark,
                        blue: false,
                        onPressed: _sending
                            ? null
                            : () => setState(() => _picture = null),
                      ),
                    ],
                  ),
                ),
              if (_share != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: ListTile(
                    leading: const Icon(CupertinoIcons.music_note),
                    title: Text('分享：${_share!.name}'),
                    trailing: BetaGlassAction(
                      label: '取消分享',
                      icon: CupertinoIcons.xmark,
                      blue: false,
                      onPressed: _sending
                          ? null
                          : () => setState(() => _share = null),
                    ),
                  ),
                ),
              if (_attachments && !keyboard)
                ChatAttachmentPanel(
                  actions: [
                    ChatAttachmentAction(
                      '图片',
                      CupertinoIcons.photo,
                      _sending ? null : _pickPicture,
                    ),
                    ChatAttachmentAction(
                      '分享歌曲',
                      CupertinoIcons.music_note,
                      _sending ? null : _pickSong,
                    ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: ChatMessageInput(
                        controller: _draft,
                        disabled: _sending || _uncertain,
                        sending: _sending,
                        hintText: '发送消息…',
                        onSend: _send,
                        emojiButton: IconButton(
                          tooltip: '表情',
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.transparent,
                          ),
                          icon: const Icon(CupertinoIcons.smiley, size: 22),
                          onPressed: _sending
                              ? null
                              : () {
                                  FocusScope.of(context).unfocus();
                                  setState(() {
                                    _emojis = !_emojis;
                                    _attachments = false;
                                  });
                                },
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton(
                      tooltip: _attachments ? '收起更多消息' : '更多消息',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.transparent,
                      ),
                      icon: Icon(
                        _attachments
                            ? CupertinoIcons.xmark_circle
                            : CupertinoIcons.add_circled,
                      ),
                      onPressed: _sending
                          ? null
                          : () {
                              FocusScope.of(context).unfocus();
                              setState(() {
                                _attachments = !_attachments;
                                _emojis = false;
                              });
                            },
                    ),
                  ],
                ),
              ),
              if (_emojis && !keyboard)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                  child: _NeteaseEmojiPicker(onSelected: _appendEmoji),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NeteaseEmojiPicker extends StatefulWidget {
  const _NeteaseEmojiPicker({required this.onSelected});

  final ValueChanged<String> onSelected;

  @override
  State<_NeteaseEmojiPicker> createState() => _NeteaseEmojiPickerState();
}

class _NeteaseEmojiPickerState extends State<_NeteaseEmojiPicker> {
  String _group = neteaseChatEmojiGroups.keys.first;

  @override
  Widget build(BuildContext context) {
    final choices = neteaseChatEmojiGroups[_group]!;
    return Column(
      children: [
        MusicGlassSegments<String>(
          expand: true,
          groupValue: _group,
          children: {
            for (final name in neteaseChatEmojiGroups.keys) name: Text(name),
          },
          onValueChanged: (value) {
            if (value != null) setState(() => _group = value);
          },
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: (MediaQuery.sizeOf(context).height * .23).clamp(88.0, 176.0),
          child: GridView.builder(
            key: ValueKey(_group),
            primary: false,
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 54,
              mainAxisExtent: 44,
            ),
            itemCount: choices.length,
            itemBuilder: (context, index) => TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => widget.onSelected(choices[index]),
              child: Text(
                choices[index],
                style: const TextStyle(
                  fontSize: MusicTypography.sectionTitleSize,
                  fontFamilyFallback: [
                    'Noto Color Emoji',
                    'Apple Color Emoji',
                    'Segoe UI Emoji',
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A theme changes the paint and content padding. The conversation still owns
/// selection, image taps, message cards, and sending.
String _chatText(NeteaseChatMessage message) {
  final choice = TogetherSourcePreference.parse(message.text);
  return choice == null ? message.text : '一起听选源 · ${choice.source.label}';
}

class _TogetherSourceCard extends StatelessWidget {
  const _TogetherSourceCard({required this.source});
  final TogetherSourcePreference source;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            Icon(
              CupertinoIcons.antenna_radiowaves_left_right,
              color: colors.primary,
            ),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  const Text(
                    '一起听选源',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    source.source.label,
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatMessageSurface extends StatelessWidget {
  const _ChatMessageSurface({
    required this.mine,
    required this.togetherRecord,
    required this.child,
  });

  final bool mine, togetherRecord;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const constraints = BoxConstraints(maxWidth: 300);
    if (hasBikiniTheme(context)) {
      return ConstrainedBox(
        constraints: constraints,
        child: BikiniChatBubble(mine: mine, child: child),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: constraints,
      padding: togetherRecord ? EdgeInsets.zero : const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: togetherRecord
            ? Colors.transparent
            : mine
            ? scheme.primaryContainer
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: child,
    );
  }
}

/// A share starts from its content, then chooses a real conversation partner.
/// The last step is the same chat composer and explicit Send as ordinary text.
class NeteaseShareMessagePage extends ConsumerStatefulWidget {
  const NeteaseShareMessagePage({
    required this.kind,
    this.id = '',
    this.name = '',
    super.key,
  });
  final String kind, id, name;
  @override
  ConsumerState<NeteaseShareMessagePage> createState() =>
      _NeteaseShareMessagePageState();
}

class _NeteaseShareMessagePageState
    extends _MessageState<NeteaseShareMessagePage> {
  NeteaseChatShare? _share;
  @override
  void initState() {
    super.initState();
    if (widget.id.isNotEmpty) {
      _share = NeteaseChatShare(
        widget.kind,
        widget.id,
        widget.name.isEmpty
            ? '已选${neteaseEntityLabel(widget.kind)}'
            : widget.name,
      );
    }
  }

  Future<void> _choose() async {
    final picked = await _open<NeteasePickedEntity>(
      context,
      NeteaseEntityPicker(kind: widget.kind, includeDetails: true),
    );
    if (current && picked != null) {
      setState(
        () => _share = NeteaseChatShare(widget.kind, picked.id, picked.name),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(usesNeteaseProvider);
    ref.watch(neteaseMessagesRepositoryProvider);
    if (!current) return stale();
    return PlatformPageFrame(
      title: '分享${neteaseEntityLabel(widget.kind)}',
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(
                _share?.name ?? '选择${neteaseEntityLabel(widget.kind)}',
              ),
              trailing: const Icon(CupertinoIcons.chevron_right),
              onTap: _choose,
            ),
            const SizedBox(height: 22),
            BetaGlassButton(
              blue: true,
              onPressed: _share == null
                  ? null
                  : () async {
                      final peer = await _open<NeteasePerson>(
                        context,
                        const NeteaseFriendsPage(),
                      );
                      if (!context.mounted || !current || peer == null) return;
                      await _open<void>(
                        context,
                        NeteaseChatPage(peer: peer, share: _share),
                      );
                    },
              child: const Text('选择朋友'),
            ),
          ],
        ),
      ),
    );
  }
}

class NeteaseNoticesPage extends StatefulWidget {
  const NeteaseNoticesPage({required this.initial, super.key});
  final NeteaseNoticeKind initial;
  @override
  State<NeteaseNoticesPage> createState() => _NeteaseNoticesPageState();
}

class _NeteaseNoticesPageState extends State<NeteaseNoticesPage> {
  late int _index = widget.initial == NeteaseNoticeKind.mentions ? 1 : 0;
  @override
  Widget build(BuildContext context) {
    if (widget.initial != NeteaseNoticeKind.comments &&
        widget.initial != NeteaseNoticeKind.mentions) {
      return _NeteaseNoticeList(initial: widget.initial);
    }
    return PlatformPageFrame(
      title: '评论和@提及',
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: MusicGlassSegments<int>(
              groupValue: _index,
              children: const {0: Text('评论'), 1: Text('@我')},
              onValueChanged: (index) {
                if (index != null) {
                  setState(() => _index = index);
                }
              },
            ),
          ),
          Expanded(
            child: BetaSwipePages(
              index: _index,
              length: 2,
              onChanged: (index) {
                if (_index != index) {
                  setState(() => _index = index);
                }
              },
              itemBuilder: (context, index) => _NeteaseNoticeList(
                key: ValueKey(index),
                embedded: true,
                initial: index == 0
                    ? NeteaseNoticeKind.comments
                    : NeteaseNoticeKind.mentions,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NeteaseNoticeList extends ConsumerStatefulWidget {
  const _NeteaseNoticeList({
    required this.initial,
    this.embedded = false,
    super.key,
  });
  final bool embedded;
  final NeteaseNoticeKind initial;
  @override
  ConsumerState<_NeteaseNoticeList> createState() => _NeteaseNoticeListState();
}

class _NeteaseNoticeListState extends _MessageState<_NeteaseNoticeList> {
  late final NeteaseNoticeKind _kind = widget.initial;
  final _rows = <NeteaseMessageNotice>[];
  String? _error;
  bool _busy = false, _more = false;
  int _offset = 0, _before = -1;
  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load({bool next = false}) async {
    if (_busy || !current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final rows = await repository.notices(
        _kind,
        next ? _before : -1,
        next ? _offset : 0,
      );
      if (!current) return;
      setState(() {
        if (!next) {
          _rows.clear();
          _offset = 0;
        }
        final ids = _rows.map((r) => r.id).toSet();
        _rows.addAll(rows.where((r) => ids.add(r.id)));
        _offset += rows.length;
        if (rows.isNotEmpty) _before = rows.last.time.millisecondsSinceEpoch;
        _more = rows.length >= 30;
      });
    } catch (e) {
      if (current) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _detail(NeteaseMessageNotice row) async {
    final songId =
        RegExp(r'R_SO_4_(\d+)').firstMatch(row.threadId)?.group(1) ??
        (row.resourceType == 'song' ? row.resourceId : '');
    if (songId.isNotEmpty) {
      try {
        final r = await repository.music.call('/song/detail', {
          'ids': [songId],
        });
        final tracks = NeteaseMusicRepository.tracks(r['songs']);
        if (mounted && current && tracks.isNotEmpty) {
          await openPlatformSongComments(context, ref, tracks.first);
          return;
        }
      } catch (_) {
        /* Keep the full notice readable when the resource vanished. */
      }
    }
    if (!mounted || !current) return;
    await _open<void>(
      context,
      PlatformPageFrame(
        title: row.person.name,
        child: ListView(
          padding: BetaContentInsets.musicPaddingOf(
            context,
            const EdgeInsets.all(24),
          ),
          children: [
            Text(neteaseMessageTime(row.time)),
            const SizedBox(height: 18),
            SelectableText(
              row.text,
              style: const TextStyle(fontSize: MusicTypography.bodySize),
            ),
            if (row.person.id.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: BetaGlassButton(
                  onPressed: () =>
                      _open<void>(context, NeteaseChatPage(peer: row.person)),
                  child: const Text('发送私信'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(neteaseMessagesRepositoryProvider);
    ref.watch(usesNeteaseProvider);
    if (!current) return stale();
    final title = switch (_kind) {
      NeteaseNoticeKind.fans => '新增粉丝',
      NeteaseNoticeKind.comments => '评论和@提及',
      NeteaseNoticeKind.mentions => '评论和@提及',
      NeteaseNoticeKind.notices => '赞和通知',
    };
    final list = MusicRefreshIndicator(
      onRefresh: _load,
      child: buildPlatformLazyList(
        key: PageStorageKey('notices-${_kind.name}'),
        padding: BetaContentInsets.musicPaddingOf(
          context,
          EdgeInsets.only(bottom: 190),
        ),
        physics: const AlwaysScrollableScrollPhysics(),
        header: [
          if (_error != null) _MessageFeedback(_error!, retry: _load),
          if (_busy)
            const MusicLoadingPlaceholder(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: BetaActivityIndicator()),
              ),
            ),
        ],
        itemCount: _rows.length,
        itemBuilder: (context, index) {
          final row = _rows[index];
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 22,
              vertical: 8,
            ),
            leading: NeteasePersonAvatar(row.person),
            title: Text(row.person.name),
            subtitle: Text(
              row.text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Text(
              neteaseMessageTime(row.time),
              style: Theme.of(context).textTheme.labelSmall,
            ),
            onTap: () => _detail(row),
          );
        },
        footer: [
          if (!_busy && _rows.isEmpty && _error == null)
            const _MessageFeedback('暂时没有消息'),
          if (_more)
            Padding(
              padding: const EdgeInsets.all(22),
              child: BetaGlassButton(
                onPressed: _busy ? null : () => _load(next: true),
                child: const Text('加载更多'),
              ),
            ),
        ],
      ),
    );
    return widget.embedded
        ? list
        : PlatformPageFrame(title: title, child: list);
  }
}

/// Display a recognized invite as an action while keeping the protocol URL.
class _DesktopSharedSongMessage extends StatelessWidget {
  const _DesktopSharedSongMessage({
    required this.song,
    required this.note,
    required this.onPlay,
  });

  final Track song;
  final String note;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 272,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (note.isNotEmpty) ...[
            SelectableText(displayNeteaseEmojis(note)),
            const SizedBox(height: 8),
          ],
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio: 1.6,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  TrackArtwork(track: song),
                  Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: onPlay,
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Positioned(
                    right: 7,
                    bottom: 7,
                    child: IconButton(
                      tooltip: '播放《${song.title}》',
                      onPressed: onPlay,
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(CupertinoIcons.play_fill, size: 16),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            song.title.isEmpty ? '分享的歌曲' : song.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
          Text(
            song.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _SharedSongMessage extends StatelessWidget {
  const _SharedSongMessage({
    required this.song,
    required this.note,
    required this.onPlay,
  });
  final Track song;
  final String note;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) => isWindowsDesktop
      ? _DesktopSharedSongMessage(song: song, note: note, onPlay: onPlay)
      : ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onPlay,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: TrackArtwork(track: song, width: 44, height: 44),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.title.isEmpty ? '分享的歌曲' : song.title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              song.artist.isEmpty ? '歌曲' : song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(Icons.play_circle_outline_rounded),
                    ],
                  ),
                ),
              ),
              if (note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SelectableText(displayNeteaseEmojis(note)),
                ),
            ],
          ),
        );
}
