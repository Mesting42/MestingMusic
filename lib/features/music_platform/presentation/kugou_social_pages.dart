import 'kugou_standard_authorization_page.dart';
import '../../themes/theme_pack/bikini_chat.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../themes/theme_pack/bikini_character_badge.dart';
import '../../themes/theme_pack/theme_pack.dart';
import '../../../shared/widgets/scroll_viewport_edges.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/music_glass_inputs.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/models/track.dart';
import '../../kugou_together/kugou_friend_listen_page.dart';
import '../../kugou_together/kugou_friend_listen_repository.dart';
import '../../kugou_together/kugou_invitation_card.dart';
import '../../notifications/kugou_notice_history.dart';
import '../../notifications/kugou_conversation_history.dart';
import '../../notifications/notification_models.dart';
import '../../notifications/notification_sources.dart'
    show parseKugouNoticePoll;
import '../../notifications/notification_target.dart';
import '../data/kugou_official_api.dart';
import '../data/kugou_message_center_store.dart';
import '../data/kugou_social_repository.dart';
import '../data/kugou_voice_repository.dart';
import '../data/kugou_chat_media_repository.dart';
import '../domain/kugou_voice_message.dart';
import '../domain/kugou_private_message.dart';
import '../domain/platform_session.dart';
import '../domain/kugou_profile_background.dart';
import '../music_platform_providers.dart';
import '../platform_profile_provider.dart';
import '../platform_artwork_providers.dart';
import 'platform_avatar.dart';
import 'kugou_chat_composer.dart';
import 'kugou_chat_song_picker.dart';
import 'kugou_voice_playback_button.dart';
import 'kugou_chat_message_body.dart';
import 'kugou_social_failure.dart';
import 'kugou_message_history_widgets.dart';
import 'kugou_profile_masthead.dart';
import 'platform_design.dart';

void openKugouSocialPage(BuildContext context, Widget page) {
  unawaited(Navigator.of(context).push(betaContentRoute<void>(page)));
}

String _failure(Object? error) =>
    error is KugouOfficialException ? error.message : '酷狗服务暂时无法连接';

bool kugouSocialOwnerIsCurrent(WidgetRef ref, PlatformSession owner) {
  final current = ref.watch(platformAccountProvider).value;
  return current?.ownerId == owner.ownerId &&
      current?.token == owner.token &&
      current?.kugouStandardToken == owner.kugouStandardToken &&
      current?.kugouBiCredential == owner.kugouBiCredential;
}

// Empty conversation portraits can be hydrated from the same profile source
// as the contact page. The authenticated owner is part of the cache key.
final _conversationPeerAvatar = FutureProvider.autoDispose
    .family<String, (PlatformSession, String)>((ref, identity) async {
      final (owner, id) = identity;
      final active = ref.watch(platformAccountProvider).value;
      if (active?.ownerId != owner.ownerId || active?.token != owner.token) {
        return '';
      }
      final repository = ref.watch(kugouSocialRepositoryProvider);
      final profile = await repository.profile(owner, id);
      return profile.contact.avatar;
    }, retry: (_, _) => null);

String _peerAvatar(
  WidgetRef ref,
  PlatformSession owner,
  String id,
  String avatar,
) {
  if (avatar.trim().isNotEmpty || id.isEmpty) return avatar;
  return ref.watch(_conversationPeerAvatar((owner, id))).value ?? '';
}

class KugouSocialShortcuts extends StatelessWidget {
  const KugouSocialShortcuts(this.owner, {super.key});
  final PlatformSession owner;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
    child: Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        for (final (label, icon, page) in kugouSocialDestinations(owner))
          BetaGlassButton(
            height: 44,
            label: label,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17),
                const SizedBox(width: 6),
                Text(label),
                if (page is KugouMessageCenter)
                  KugouMessageShortcutBadge(owner),
              ],
            ),
            onPressed: () => openKugouSocialPage(context, page),
          ),
      ],
    ),
  );
}

/// Mobile shortcuts and desktop account rows open the same scoped routes.
List<(String, IconData, Widget)> kugouSocialDestinations(
  PlatformSession owner,
) => [
  ('好友', CupertinoIcons.person_2, KugouContactsScreen(owner: owner)),
  (
    '访客',
    CupertinoIcons.person_crop_circle,
    KugouContactsScreen(owner: owner, initial: KugouContacts.visitors),
  ),
  ('消息中心', CupertinoIcons.bubble_left_bubble_right, KugouMessageCenter(owner)),
];

class KugouMessageShortcutBadge extends ConsumerWidget {
  const KugouMessageShortcutBadge(this.owner, {super.key});

  final PlatformSession owner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!kugouSocialOwnerIsCurrent(ref, owner)) {
      return const SizedBox.shrink();
    }
    final store = ref.watch(kugouMessageCenterStoreProvider(owner.ownerId));
    unawaited(store.restore());
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final total = store.unreadTotal;
        return total == 0
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(left: 6),
                child: KugouUnreadBadge(total),
              );
      },
    );
  }
}

class KugouContactsScreen extends StatefulWidget {
  const KugouContactsScreen({
    required this.owner,
    this.initial = KugouContacts.friends,
    super.key,
  });
  final PlatformSession owner;
  final KugouContacts initial;

  @override
  State<KugouContactsScreen> createState() => _KugouContactsScreenState();
}

class _KugouContactsScreenState extends State<KugouContactsScreen> {
  late KugouContacts _tab = widget.initial;
  final _counts = <KugouContacts, int>{};

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    centerTitle: true,
    title: widget.initial == KugouContacts.visitors ? '新增访客' : '我的好友',
    child: Column(
      children: [
        if (widget.initial != KugouContacts.visitors)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final tab in [
                  KugouContacts.friends,
                  KugouContacts.following,
                  KugouContacts.fans,
                ])
                  BetaSelectionChip(
                    label: Text(
                      _counts[tab] == null || _counts[tab] == 0
                          ? tab.label
                          : '${tab.label} ${_counts[tab]}',
                    ),
                    selected: _tab == tab,
                    showCheckmark: false,
                    onSelected: (_) {
                      if (_tab != tab) setState(() => _tab = tab);
                    },
                  ),
              ],
            ),
          ),
        Expanded(
          child: KugouContactList(
            key: ValueKey(_tab),
            owner: widget.owner,
            group: _tab,
            onCount: (total) {
              if (mounted && total != null && _counts[_tab] != total) {
                setState(() => _counts[_tab] = total);
              }
            },
          ),
        ),
      ],
    ),
  );
}

/// The same lazy list serves the three relation tabs, visitors and the
/// invitation sheet. Each fetch advances a single server page at a time.
class KugouContactList extends ConsumerStatefulWidget {
  const KugouContactList({
    required this.owner,
    required this.group,
    this.initialKind = KugouFollowingKind.all,
    this.onCount,
    this.onAction,
    this.actionLabel,
    this.loadingActionId,
    this.profileTarget,
    super.key,
  });

  final PlatformSession owner;
  final KugouContacts group;
  final KugouFollowingKind initialKind;
  final ValueChanged<int?>? onCount;
  final ValueChanged<KugouContact>? onAction;
  final String? actionLabel, loadingActionId;

  /// A guest list belongs to the displayed profile, independently of the
  /// authenticated account used to sign its request.
  final String? profileTarget;

  @override
  ConsumerState<KugouContactList> createState() => _KugouContactListState();
}

class _KugouContactListState extends ConsumerState<KugouContactList> {
  final _rows = <String, KugouContact>{};
  final _recommended = <String, KugouContact>{};
  late KugouFollowingKind _kind = widget.initialKind;
  String _query = '', _error = '', _recommendationError = '';
  bool _offerAuthorization = false, _authorizing = false;
  int _page = 0;
  bool _busy = false,
      _recommendationBusy = false,
      _recommendationsEnabled = true,
      _more = false,
      _ascending = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load(first: true));
  }

  PlatformSession? get _activeOwner {
    final owner = ref.read(platformAccountProvider).value;
    return owner?.ownerId == widget.owner.ownerId ? owner : null;
  }

  void _openProfile(KugouContact user) {
    final owner = _activeOwner;
    if (owner == null) return;
    openKugouSocialPage(context, KugouUserProfilePage(owner, user));
  }

  Future<void> _load({bool first = false}) async {
    if (_busy || _authorizing) return;
    final owner = _activeOwner;
    if (owner == null) return;
    setState(() {
      _busy = true;
      _error = '';
      _offerAuthorization = false;
    });
    final page = first ? 1 : _page + 1;
    try {
      final repository = ref.read(kugouSocialRepositoryProvider);
      final result = widget.profileTarget == null
          ? await repository.contacts(owner, widget.group, page: page)
          : await repository.profileContacts(
              owner,
              widget.profileTarget!,
              widget.group,
              page: page,
            );
      if (!mounted) return;
      setState(() {
        if (first) _rows.clear();
        _rows.addEntries(
          result.contacts.map((user) => MapEntry(user.id, user)),
        );
        _page = page;
        _more = result.hasMore;
        _error = '';
      });
      widget.onCount?.call(result.total ?? (_more ? null : _rows.length));
      if (first &&
          widget.group == KugouContacts.fans &&
          (widget.profileTarget == null ||
              widget.profileTarget == widget.owner.userId) &&
          result.contacts.isEmpty) {
        unawaited(_loadRecommendations());
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _error = _failure(error);
          _offerAuthorization =
              isWindowsDesktop &&
              widget.profileTarget == null &&
              error is KugouOfficialException &&
              error.loginRequired;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reauthorize() async {
    if (_authorizing) return;
    final owner = _activeOwner;
    if (owner == null) return;
    setState(() => _authorizing = true);
    var accepted = false;
    try {
      accepted = await openKugouStandardAuthorization(context, owner);
    } finally {
      if (mounted) setState(() => _authorizing = false);
    }
    if (accepted && mounted) await _load(first: true);
  }

  Future<void> _loadRecommendations() async {
    final owner = _activeOwner;
    if (owner == null) return;
    if (_recommendationBusy || !_recommendationsEnabled) return;
    setState(() {
      _recommendationBusy = true;
      _recommendationError = '';
    });
    try {
      final result = await ref
          .read(kugouSocialRepositoryProvider)
          .recommendations(owner);
      if (!mounted) return;
      setState(() {
        _recommended
          ..clear()
          ..addEntries(result.contacts.map((user) => MapEntry(user.id, user)));
      });
    } on Object catch (error) {
      if (mounted) setState(() => _recommendationError = _failure(error));
    } finally {
      if (mounted) setState(() => _recommendationBusy = false);
    }
  }

  Future<void> _followRecommendation(KugouContact user) async {
    final owner = _activeOwner;
    if (owner == null) return;
    try {
      await ref
          .read(kugouSocialRepositoryProvider)
          .setFollowing(owner, user.id, true);
      if (mounted) setState(() => _recommended.remove(user.id));
    } on Object catch (error) {
      if (mounted) {
        showMusicNotice(
          context,
          icon: CupertinoIcons.info_circle,
          title: '关注未确认',
          message: _failure(error),
        );
      }
    }
  }

  Widget _row(KugouContact user) {
    final timestamp = user.visitTime;
    final actionLabel = widget.actionLabel;
    final onAction = widget.onAction;
    final VoidCallback? onPressed = onAction == null
        ? null
        : () => onAction(user);
    final Widget? action = actionLabel == null
        ? null
        : widget.loadingActionId == user.id
        ? const SizedBox(
            width: 64,
            height: 48,
            child: Center(child: CupertinoActivityIndicator(radius: 8)),
          )
        : widget.group == KugouContacts.invitations
        ? FilledButton.tonal(onPressed: onPressed, child: Text(actionLabel))
        : TextButton(onPressed: onPressed, child: Text(actionLabel));
    return ListTile(
      key: ValueKey(user.id),
      leading: GestureDetector(
        onTap: () => _openProfile(user),
        child: PlatformAvatar(url: user.avatar, size: 45),
      ),
      title: Text(
        user.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle:
          user.subtitle.isEmpty && timestamp == null && user.badges.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (user.subtitle.isNotEmpty || timestamp != null)
                  Text(
                    timestamp == null
                        ? user.subtitle
                        : '${timestamp.month}月${timestamp.day}日访问',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                if (user.badges.isNotEmpty)
                  Text(
                    user.badges.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
      onTap: () => _openProfile(user),
      trailing: action,
    );
  }

  Widget _emptyContent(BuildContext context) {
    final label = switch (widget.group) {
      KugouContacts.friends => '互相关注即可成为好友',
      KugouContacts.following => '还没有关注',
      KugouContacts.fans => '还没有粉丝',
      KugouContacts.visitors => '还没有访客',
      KugouContacts.invitations => '暂时没有可邀请的人',
    };
    if (widget.group == KugouContacts.friends) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/images/kugou-report-empty.png',
                width: 148,
                height: 148,
                excludeFromSemantics: true,
              ),
              const SizedBox(height: 30),
              Text(label, style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
        ),
      );
    }
    final recommended = _recommended.values.toList(growable: false);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 44, 16, 28),
      child: Column(
        children: [
          Image.asset(
            'assets/images/kugou-report-empty.png',
            width: 148,
            height: 148,
            excludeFromSemantics: true,
          ),
          const SizedBox(height: 18),
          Text(label),
          if (widget.group == KugouContacts.fans) ...[
            const SizedBox(height: 44),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '为你推荐更多好友',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const Icon(CupertinoIcons.info_circle, size: 16),
                const SizedBox(width: 4),
                MusicSwitch.adaptive(
                  value: _recommendationsEnabled,
                  onChanged: (value) {
                    setState(() => _recommendationsEnabled = value);
                    if (value && _recommended.isEmpty) {
                      unawaited(_loadRecommendations());
                    }
                  },
                ),
              ],
            ),
            if (_recommendationBusy)
              const Padding(
                padding: EdgeInsets.all(16),
                child: CupertinoActivityIndicator(),
              ),
            if (_recommendationError.isNotEmpty)
              TextButton(
                onPressed: _loadRecommendations,
                child: Text(_recommendationError),
              ),
            for (final user
                in _recommendationsEnabled ? recommended : <KugouContact>[])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: PlatformAvatar(url: user.avatar, size: 46),
                title: Text(user.displayName),
                subtitle: Text(
                  user.subtitle.isEmpty ? '可能认识的人' : user.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: TextButton(
                  onPressed: () => _followRecommendation(user),
                  child: const Text('关注'),
                ),
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentOwner = ref.watch(platformAccountProvider).value;
    if (currentOwner?.ownerId != widget.owner.ownerId) {
      return const Center(child: Text('酷狗账号已变化，请重新打开页面'));
    }
    final rows = _rows.values
        .where(
          (user) =>
              widget.group != KugouContacts.following || _kind.includes(user),
        )
        .where(
          (user) =>
              _query.isEmpty || user.displayName.toLowerCase().contains(_query),
        )
        .toList();
    if (_ascending) {
      rows.sort((a, b) => a.displayName.compareTo(b.displayName));
    }
    if (_busy && _page == 0) {
      return const Center(child: CupertinoActivityIndicator());
    }
    final following = widget.group == KugouContacts.following;
    final showEmpty = rows.isEmpty && _error.isEmpty && !_more;
    return Column(
      children: [
        if (following && _rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: CupertinoSearchTextField(
                    placeholder: '搜索已关注的人',
                    onChanged: (query) =>
                        setState(() => _query = query.trim().toLowerCase()),
                  ),
                ),
                IconButton(
                  tooltip: '切换关注排序',
                  onPressed: () => setState(() => _ascending = !_ascending),
                  icon: const Icon(CupertinoIcons.arrow_up_arrow_down),
                ),
              ],
            ),
          ),
        if (following && _rows.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                for (final kind in KugouFollowingKind.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: BetaSelectionChip(
                      key: ValueKey('kugou-follow-${kind.name}'),
                      label: Text(kind.label),
                      selected: _kind == kind,
                      showCheckmark: false,
                      onSelected: (_) {
                        if (_kind != kind) setState(() => _kind = kind);
                      },
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: MusicRefreshIndicator(
            windowsOnly: true,
            onRefresh: () => _load(first: true),
            child:
                showEmpty &&
                    widget.group == KugouContacts.friends &&
                    _query.isEmpty
                ? CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _emptyContent(context),
                      ),
                    ],
                  )
                : ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 36),
                    itemCount: rows.length + 1,
                    itemBuilder: (context, index) {
                      if (index < rows.length) return _row(rows[index]);
                      if (_busy) {
                        return const Center(
                          child: CupertinoActivityIndicator(),
                        );
                      }
                      if (_error.isNotEmpty) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Retry(
                              _error,
                              () => _load(first: _page == 0 || !_more),
                            ),
                            if (_offerAuthorization)
                              TextButton(
                                onPressed: _authorizing ? null : _reauthorize,
                                child: const Text('验证酷狗账号'),
                              ),
                          ],
                        );
                      }
                      if (_more) {
                        return Center(
                          child: TextButton(
                            onPressed: _load,
                            child: const Text('加载更多'),
                          ),
                        );
                      }
                      if (showEmpty) {
                        if (_query.isNotEmpty ||
                            following && _kind != KugouFollowingKind.all) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 52),
                            child: Center(
                              child: Text(
                                _query.isNotEmpty
                                    ? '没有匹配的人'
                                    : '还没有关注${_kind.label}',
                              ),
                            ),
                          );
                        }
                        return _emptyContent(context);
                      }
                      return const SizedBox.shrink();
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class KugouUserProfilePage extends ConsumerStatefulWidget {
  const KugouUserProfilePage(this.owner, this.user, {super.key});
  final PlatformSession owner;
  final KugouContact user;

  @override
  ConsumerState<KugouUserProfilePage> createState() => _KugouUserProfileState();
}

class _KugouUserProfileState extends ConsumerState<KugouUserProfilePage> {
  late Future<KugouSocialProfile> _profile = _load();
  Future<KugouSocialProfile> _load() => ref
      .read(kugouSocialRepositoryProvider)
      .profile(widget.owner, widget.user.id);
  late final Future<String> _pendant = ref
      .read(kugouSocialRepositoryProvider)
      .avatarPendant(widget.owner, widget.user.id);
  late Future<int?> _playlistCount = _readPlaylistCount();
  // Optional public background media must not prevent a usable profile when
  // its separate CDN/configuration service is temporarily unavailable.
  late final Future<KugouProfileBackground> _background = ref
      .read(kugouSocialRepositoryProvider)
      .profileBackground(widget.owner, widget.user.id)
      .onError((_, _) => const KugouProfileBackground());

  Future<int?> _readPlaylistCount() => ref
      .read(kugouSocialRepositoryProvider)
      .publicPlaylistCount(widget.owner, widget.user.id);

  bool _changingFollow = false;
  int _section = 0;

  void _openCount(KugouContacts group) {
    // Visitor identities are supplied only for the authenticated account.
    // Guest fans and follows use the displayed user's own public lists.
    if (group == KugouContacts.visitors &&
        widget.user.id != widget.owner.userId) {
      showMusicNotice(
        context,
        icon: CupertinoIcons.person,
        title: '访客',
        message: '访客列表仅本人可查看',
      );
      return;
    }
    openKugouSocialPage(
      context,
      PlatformPageFrame(
        title: group.label,
        child: KugouContactList(
          owner: widget.owner,
          group: group,
          profileTarget: widget.user.id,
        ),
      ),
    );
  }

  String _fieldText(Map<String, dynamic> fields, List<String> keys) {
    for (final key in keys) {
      final value = noticeText(fields[key], 160);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  List<Map<String, dynamic>>? _fieldRows(
    Map<String, dynamic> fields,
    List<String> keys,
  ) {
    var supplied = false;
    final rows = <Map<String, dynamic>>[];
    for (final key in keys) {
      final value = fields[key];
      if (value is! List || value.any((row) => row is! Map)) continue;
      supplied = true;
      rows.addAll(value.map((row) => noticeMap(row)));
    }
    return supplied ? rows : null;
  }

  Widget _profileSection(
    BuildContext context,
    String title,
    List<Map<String, dynamic>> rows,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              for (final row in rows.take(20))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading:
                      _fieldText(row, ['pic', 'cover', 'img', 'avatar']).isEmpty
                      ? const Icon(CupertinoIcons.music_note)
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: ArtworkImage(
                            uri: PlatformSession.picture(
                              _fieldText(row, [
                                'pic',
                                'cover',
                                'img',
                                'avatar',
                              ]),
                            ),
                            width: 42,
                            height: 42,
                          ),
                        ),
                  title: Text(
                    _fieldText(row, [
                          'name',
                          'title',
                          'playlist_name',
                          'songname',
                          'ori_audio_name',
                        ]).isEmpty
                        ? '酷狗内容'
                        : _fieldText(row, [
                            'name',
                            'title',
                            'playlist_name',
                            'songname',
                            'ori_audio_name',
                          ]),
                  ),
                  subtitle:
                      _fieldText(row, [
                        'description',
                        'intro',
                        'author_name',
                        'singer_name',
                      ]).isEmpty
                      ? null
                      : Text(
                          _fieldText(row, [
                            'description',
                            'intro',
                            'author_name',
                            'singer_name',
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _setFollowing(bool follow) async {
    if (_changingFollow) return;
    setState(() => _changingFollow = true);
    try {
      final profile = await ref
          .read(kugouSocialRepositoryProvider)
          .setFollowing(widget.owner, widget.user.id, follow);
      if (mounted) setState(() => _profile = Future.value(profile));
    } on Object catch (error) {
      if (mounted) {
        await showKugouSocialFailure(
          context,
          title: '关注状态未更新',
          message: _failure(error),
        );
      }
    } finally {
      if (mounted) setState(() => _changingFollow = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = kugouSocialOwnerIsCurrent(ref, widget.owner);
    return PlatformPageFrame(
      title: widget.user.displayName,
      headerInScroll: current,
      child: !current
          ? const Center(child: Text('酷狗账号已变化，请重新打开页面'))
          : FutureBuilder<KugouSocialProfile>(
              future: _profile,
              builder: (context, snapshot) {
                final profile = snapshot.data;
                final user = profile?.contact ?? widget.user;
                final fields = profile?.fields ?? const <String, dynamic>{};
                final relation = profile?.relation;
                final visible = '${fields['visible']}' != '0';
                final rows = _section == 0
                    ? _fieldRows(fields, [
                        'playlists',
                        'playlist',
                        'song_list',
                        'works',
                        'opus_list',
                      ])
                    : _fieldRows(fields, [
                        'dynamic_list',
                        'dynamics',
                        'feed',
                        'activity',
                      ]);
                final hasNoPosts =
                    _section == 1 &&
                    // The official parser's optInt default is zero. Profiles
                    // without a dynamic_count/list display the same empty state.
                    int.tryParse('${fields['dynamic_count'] ?? 0}') == 0;
                return ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    FutureBuilder<String>(
                      future: profile != null && visible ? _pendant : null,
                      builder: (context, pendant) =>
                          FutureBuilder<KugouProfileBackground>(
                            future: visible ? _background : null,
                            builder: (context, background) =>
                                KugouProfileMasthead(
                                  user: user,
                                  profile: profile,
                                  pendant: pendant.data ?? '',
                                  background:
                                      background.data ??
                                      const KugouProfileBackground(),
                                  onCount: _openCount,
                                  actions: [
                                    if (user.id != widget.owner.userId) ...[
                                      BetaGlassButton(
                                        label: '聊天',
                                        child: const Text('聊天'),
                                        onPressed: () => openKugouSocialPage(
                                          context,
                                          KugouPrivateChat(widget.owner, user),
                                        ),
                                      ),
                                      if (relation != null &&
                                          relation >= 0 &&
                                          relation <= 3)
                                        BetaGlassButton(
                                          loading: _changingFollow,
                                          label: relation.isOdd ? '已关注' : '关注',
                                          onPressed: _changingFollow
                                              ? null
                                              : () => _setFollowing(
                                                  !relation.isOdd,
                                                ),
                                          child: Text(
                                            relation.isOdd ? '已关注' : '关注',
                                          ),
                                        ),
                                    ],
                                  ],
                                ),
                          ),
                    ),
                    if (!visible)
                      const Padding(
                        padding: EdgeInsets.only(top: 24),
                        child: Center(child: Text('该用户设置了主页访问权限')),
                      ),
                    if (profile != null && visible) ...[
                      Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (index, label) in const [
                              (0, '主页'),
                              (1, '动态'),
                            ])
                              Semantics(
                                selected: _section == index,
                                child: TextButton(
                                  onPressed: () =>
                                      setState(() => _section = index),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        label,
                                        style: TextStyle(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurface,
                                          fontWeight: _section == index
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Container(
                                        width: 20,
                                        height: 2,
                                        decoration: BoxDecoration(
                                          color: _section == index
                                              ? Theme.of(
                                                  context,
                                                ).colorScheme.primary
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(
                                            1,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (rows != null && rows.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: _profileSection(
                            context,
                            _section == 0 ? '歌单与作品' : '动态',
                            rows,
                          ),
                        )
                      else if (rows != null || hasNoPosts)
                        const KugouProfileEmpty()
                      else if (_section == 0)
                        FutureBuilder<int?>(
                          future: _playlistCount,
                          builder: (context, snapshot) {
                            if (snapshot.connectionState !=
                                ConnectionState.done) {
                              return const Padding(
                                padding: EdgeInsets.all(28),
                                child: CupertinoActivityIndicator(),
                              );
                            }
                            final count = snapshot.data;
                            if (count == 0) return const KugouProfileEmpty();
                            if (count != null) {
                              return ListTile(title: Text('公开歌单 $count'));
                            }
                            return _Retry(
                              '暂未取得主页内容',
                              () => setState(
                                () => _playlistCount = _readPlaylistCount(),
                              ),
                            );
                          },
                        )
                      else
                        _Retry(
                          _section == 0 ? '暂未取得主页内容' : '暂未取得动态内容',
                          () => setState(() => _profile = _load()),
                        ),
                    ],
                    if (snapshot.connectionState != ConnectionState.done)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: CupertinoActivityIndicator(),
                      ),
                    if (snapshot.hasError)
                      _Retry(
                        _failure(snapshot.error),
                        () => setState(() => _profile = _load()),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

class KugouMessageCenter extends ConsumerStatefulWidget {
  const KugouMessageCenter(this.owner, {super.key});
  final PlatformSession owner;

  @override
  ConsumerState<KugouMessageCenter> createState() => _KugouMessageCenterState();
}

class _KugouMessageCenterState extends ConsumerState<KugouMessageCenter> {
  final _notices = <String, MusicNotice>{};
  late final KugouMessageCenterStore _history;
  String _cursor = '', _error = '';
  bool _initial = true, _loading = false;
  Timer? _updates;
  final _identityAttempts = <String>{};
  bool _resolvingSenders = false;

  @override
  void initState() {
    super.initState();
    _history = ref.read(kugouMessageCenterStoreProvider(widget.owner.ownerId));
    _history.addListener(_historyChanged);
    unawaited(_restore());
    _updates = Timer.periodic(const Duration(seconds: 12), (_) {
      if (mounted &&
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          appWindowCanAnimate(WidgetsBinding.instance.lifecycleState)) {
        unawaited(_refresh(recoverHistory: false));
      }
    });
  }

  void _historyChanged() {
    if (mounted) setState(() {});
    unawaited(_restoreSenderNames());
  }

  Future<void> _restoreSenderNames() async {
    if (_resolvingSenders || !mounted) return;
    _resolvingSenders = true;
    final repository = ref.read(kugouSocialRepositoryProvider);
    // System notices may omit sender metadata while retaining a real sender
    // ID. Resolve that ID without guessing names from the notice's wording.
    try {
      for (final row in _history.conversations) {
        if (row.title != '系统消息' && row.title != '用户 ${row.peerId}') continue;
        final id = row.isPrivate
            ? row.peerId
            : NoticeTarget.identifier(row.lastMessage['uid']);
        if (id.isEmpty ||
            id == widget.owner.userId ||
            !_identityAttempts.add(id)) {
          continue;
        }
        try {
          final sender = await repository.conversationIdentity(
            widget.owner,
            id,
          );
          if (!mounted) return;
          await _history.confirmSender(row, sender);
        } on Object {
          // Keep accepted summaries available when optional identity reads fail.
          // A later manual refresh can retry with the current account session.
        }
        if (!mounted) return;
      }
    } finally {
      _resolvingSenders = false;
    }
  }

  Future<void> _restore() async {
    await _history.restore();
    if (!mounted) return;
    final social = ref.read(kugouSocialRepositoryProvider);
    try {
      _insertNotices(await social.savedMessages(widget.owner));
    } on Object {
      // The optional notification cache is only an early preview.
    }
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    try {
      final feed = await social.offlineMessageFeed(widget.owner);
      await _history.mergeReceived(feed.kugouRows);
      _insertNotices(feed.events);
    } on Object {
      // History/poll failures are shown by the independent refresh below.
      // A supplementary offline read does not replace either result.
    }
  }

  void _insertNotices(Iterable<MusicNotice> rows) {
    if (!mounted) return;
    setState(() {
      for (final row in rows) {
        _notices[row.id] = row;
      }
    });
  }

  @override
  void dispose() {
    _updates?.cancel();
    _history.removeListener(_historyChanged);
    super.dispose();
  }

  Future<void> _refresh({bool recoverHistory = true}) async {
    if (_loading) return;
    if (recoverHistory) _identityAttempts.clear();
    final cursor = _cursor;
    _loading = true;
    try {
      // Pull the latest conversation changes as well as transport notices.
      // A paused history backfill must not delay the live inbox.
      unawaited(_history.synchronize(maxPages: recoverHistory ? 4 : 1));
      if (!mounted) return;
      final feed = await ref
          .read(kugouSocialRepositoryProvider)
          .messages(widget.owner, cursor);
      await _history.mergeReceived(feed.kugouRows);
      if (!mounted) return;
      setState(() {
        _cursor = feed.cursor;
        _error = '';
        for (final message in feed.events) {
          _notices[message.id] = message;
        }
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      _loading = false;
      if (mounted) setState(() => _initial = false);
    }
  }

  Future<void> _verifyPrivateMessageLogin() async {
    final verified = await openKugouStandardAuthorization(
      context,
      widget.owner,
    );
    if (!verified || !mounted) return;
    final active = ref.read(platformAccountProvider).value;
    if (active == null || active.ownerId != widget.owner.ownerId) return;
    // The new route binds to the new authorization. History for this account
    // remains available while its first server read runs.
    await Navigator.of(
      context,
    ).pushReplacement(betaContentRoute<void>(KugouMessageCenter(active)));
  }

  @override
  Widget build(BuildContext context) {
    if (!kugouSocialOwnerIsCurrent(ref, widget.owner)) {
      return const PlatformPageFrame(
        title: '消息中心',
        child: Center(child: Text('酷狗账号已变化')),
      );
    }
    final ordered = _notices.values.toList()
      ..sort((a, b) => b.time.compareTo(a.time));
    final conversations = _history.conversations.where((row) => row.isPrivate);
    final peers = conversations.map((row) => row.peerId).toSet();
    final rows = [
      for (final event in ordered)
        if (event.target case final target?
            when target.kind == NoticeTargetKind.conversation &&
                target.id.isNotEmpty &&
                target.tag.startsWith('chat:') &&
                peers.add(target.id))
          event,
    ];
    // Sort live preview rows and durable conversations on the same timeline.
    final feed = <({int time, Object item})>[
      for (final row in conversations) (time: row.time, item: row),
      for (final row in rows) (time: row.time, item: row),
    ]..sort((a, b) => b.time.compareTo(a.time));
    return PlatformPageFrame(
      title: '消息中心',
      child: MusicRefreshIndicator(
        windowsOnly: true,
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      _shortcut(
                        '点赞',
                        CupertinoIcons.hand_thumbsup,
                        () => _openNotices('点赞', 'likes'),
                        unread: _history.sectionUnread('likes'),
                      ),
                      _shortcut(
                        '评论和@',
                        CupertinoIcons.chat_bubble,
                        () => _openNotices('评论和@', 'comments'),
                        unread:
                            _history.sectionUnread('comments') +
                            _history.sectionUnread('mentions'),
                      ),
                      _shortcut(
                        '新增粉丝',
                        CupertinoIcons.person_add,
                        () => openKugouSocialPage(
                          context,
                          KugouContactsScreen(
                            owner: widget.owner,
                            initial: KugouContacts.fans,
                          ),
                        ),
                      ),
                      _shortcut(
                        '新增访客',
                        CupertinoIcons.person_2,
                        () => openKugouSocialPage(
                          context,
                          KugouContactsScreen(
                            owner: widget.owner,
                            initial: KugouContacts.visitors,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(CupertinoIcons.person_2),
                    ),
                    title: const Text('一起听邀请'),
                    subtitle: const Text('查看好友发来的历史邀请'),
                    trailing: _history.sectionUnread('invites') > 0
                        ? KugouUnreadBadge(_history.sectionUnread('invites'))
                        : const Icon(CupertinoIcons.chevron_right, size: 16),
                    onTap: () {
                      unawaited(_history.markSectionOpened('invites'));
                      openKugouSocialPage(
                        context,
                        KugouFriendListenInvitesPage(widget.owner),
                      );
                    },
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(CupertinoIcons.bell)),
                  title: const Text('系统消息'),
                  subtitle: const Text('平台通知与酷狗听歌报告'),
                  trailing: _history.sectionUnread('system') > 0
                      ? KugouUnreadBadge(_history.sectionUnread('system'))
                      : const Icon(CupertinoIcons.chevron_right, size: 16),
                  onTap: () => _openNotices('系统消息', 'system'),
                ),
              ),
            ),
            if (isWindowsDesktop &&
                !_initial &&
                feed.isEmpty &&
                widget.owner.kugouStandardToken.isEmpty)
              SliverToBoxAdapter(
                child: ListTile(
                  leading: const Icon(CupertinoIcons.checkmark_shield),
                  title: const Text('验证酷狗官方功能'),
                  subtitle: const Text('验证当前账号后重新同步好友私信'),
                  trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
                  onTap: _verifyPrivateMessageLogin,
                ),
              ),
            if (_history.error.isNotEmpty || _history.storageError.isNotEmpty)
              SliverToBoxAdapter(
                child: _Retry(
                  [
                    _history.error,
                    _history.storageError,
                  ].where((s) => s.isNotEmpty).join('\n'),
                  () => unawaited(_refresh()),
                ),
              ),
            if (_initial ||
                (_error.isNotEmpty && _history.error.isEmpty) ||
                (feed.isEmpty &&
                    _history.error.isEmpty &&
                    _history.storageError.isEmpty))
              SliverToBoxAdapter(
                child: _initial
                    ? const Center(child: CupertinoActivityIndicator())
                    : _error.isNotEmpty
                    ? _Retry(_error, () => unawaited(_refresh()))
                    : const Center(child: Text('暂时没有消息记录')),
              ),
            SliverList.builder(
              itemCount: feed.length,
              itemBuilder: (context, index) {
                final row = feed[index].item;
                if (row is KugouConversationSummary) {
                  return KugouConversationTile(
                    conversation: row,
                    avatar: row.isPrivate
                        ? _peerAvatar(ref, widget.owner, row.peerId, row.avatar)
                        : row.avatar,
                    unread: _history.unread(row),
                    onTap: () => _openConversation(row),
                  );
                }
                final item = row as MusicNotice;
                final target = item.target;
                final avatar =
                    item.kind == MusicNoticeKind.privateMessage &&
                        target?.kind == NoticeTargetKind.conversation
                    ? _peerAvatar(ref, widget.owner, target!.id, '')
                    : '';
                return ListTile(
                  leading: avatar.isNotEmpty
                      ? PlatformAvatar(url: avatar, size: 48)
                      : CircleAvatar(
                          child: Icon(
                            item.kind == MusicNoticeKind.privateMessage
                                ? CupertinoIcons.person_fill
                                : CupertinoIcons.bell,
                          ),
                        ),
                  title: Text(item.title),
                  subtitle: Text(
                    item.body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => openKugouSocialPage(
                    context,
                    KugouPrivateChat(
                      widget.owner,
                      KugouContact(
                        id: target!.id,
                        name: target.name,
                        avatar: avatar,
                      ),
                      target: target,
                    ),
                  ),
                );
              },
            ),
            if (!_initial && _history.hasMore && _history.error.isEmpty)
              SliverToBoxAdapter(
                child: Center(
                  child: TextButton(
                    onPressed: _loading ? null : () => unawaited(_refresh()),
                    child: const Text('继续恢复历史消息'),
                  ),
                ),
              ),
            // Reserve the live chrome footprint inside the scrollable content.
            // This also follows compact navigation and larger system text.
            SliverToBoxAdapter(
              child: Builder(
                builder: (context) => SizedBox(
                  height: BetaContentInsets.musicBottomOf(context, 16),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shortcut(
    String label,
    IconData icon,
    VoidCallback action, {
    int unread = 0,
  }) => Expanded(
    child: TextButton(
      onPressed: action,
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              SizedBox(width: 32, height: 32, child: Icon(icon, size: 25)),
              if (unread > 0)
                Positioned(
                  right: -10,
                  top: -5,
                  child: KugouUnreadBadge(unread),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    ),
  );

  void _openNotices(String label, String section) {
    final accepted = parseKugouNoticePoll(
      {
        'status': 1,
        'list': [
          ..._history.sectionMessages(section),
          if (section == 'comments') ..._history.sectionMessages('mentions'),
        ],
      },
      MusicPlatform.kugou,
      ownerId: widget.owner.userId,
    ).events;
    bool inSection(MusicNotice event) {
      final target = event.target;
      if (section == 'system') {
        return target?.kind != NoticeTargetKind.togetherInvitation &&
            target?.kind != NoticeTargetKind.conversation &&
            !const {'likes', 'comments', 'mentions'}.contains(target?.section);
      }
      return target?.section == section ||
          (section == 'comments' && target?.section == 'mentions');
    }

    final combined = {
      for (final event in _notices.values.where(inSection)) event.id: event,
      for (final event in accepted) event.id: event,
    };
    final rows = combined.values.toList();
    rows.sort((a, b) => b.time.compareTo(a.time));
    unawaited(_history.markSectionOpened(section));
    if (section == 'comments') {
      unawaited(_history.markSectionOpened('mentions'));
    }
    openKugouSocialPage(
      context,
      PlatformPageFrame(
        title: label,
        child: rows.isEmpty
            ? const Center(child: Text('暂时没有此类新消息'))
            : ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) => ListTile(
                  title: Text(rows[index].title),
                  subtitle: Text(rows[index].body),
                  onTap: () => _showNotice(rows[index]),
                ),
              ),
      ),
    );
  }

  void _openConversation(KugouConversationSummary conversation) {
    unawaited(_history.markOpened(conversation));
    if (conversation.isPrivate) {
      openKugouSocialPage(
        context,
        KugouPrivateChat(
          widget.owner,
          KugouContact(
            id: conversation.peerId,
            name: conversation.title,
            avatar: conversation.avatar,
          ),
          target: NoticeTarget(
            kind: NoticeTargetKind.conversation,
            id: conversation.peerId,
            name: conversation.title,
            tag: conversation.tag,
            category: 'privateMessage',
          ),
        ),
      );
    } else {
      openKugouSocialPage(
        context,
        KugouSystemConversation(
          owner: widget.owner,
          conversation: conversation,
          store: _history,
          onInvite: (invite) => openKugouSocialPage(
            context,
            KugouFriendListenInvitesPage(widget.owner, invitation: invite),
          ),
        ),
      );
    }
  }

  void _showNotice(MusicNotice item) => openKugouSocialPage(
    context,
    PlatformPageFrame(
      title: item.title,
      child: ListView(
        padding: const EdgeInsets.all(22),
        children: [SelectableText(item.body)],
      ),
    ),
  );
}

class KugouPrivateChat extends ConsumerStatefulWidget {
  const KugouPrivateChat(this.owner, this.user, {this.target, super.key});
  final PlatformSession owner;
  final KugouContact user;
  final NoticeTarget? target;

  @override
  ConsumerState<KugouPrivateChat> createState() => _KugouPrivateChatState();
}

class _KugouPrivateChatState extends ConsumerState<KugouPrivateChat> {
  final _input = TextEditingController();
  final _retired = Completer<void>();
  final _activeVoice = ValueNotifier<String?>(null);
  final _messages = <String, KugouNoticeChatMessage>{};
  late final KugouMessageCenterStore _history;
  NoticeTarget? _target;
  String _error = '';
  bool _busy = false, _sending = false, _older = false;
  bool _loadedHistory = false, _restoringCache = false;
  int? _relation;
  Timer? _updates;
  String? _latestPeerAvatar;
  DateTime _nextPeerProfileRead = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _history = ref.read(kugouMessageCenterStoreProvider(widget.owner.ownerId));
    _history.addListener(_mergeSyncedMessages);
    unawaited(_load());
    unawaited(_loadRelation());
    _updates = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted &&
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          appWindowCanAnimate(WidgetsBinding.instance.lifecycleState)) {
        unawaited(_load());
        if (DateTime.now().isAfter(_nextPeerProfileRead)) {
          unawaited(_loadRelation());
        }
      }
    });
  }

  List<KugouNoticeChatMessage> get _ordered =>
      _messages.values.toList()..sort((a, b) => a.time.compareTo(b.time));

  Future<void> _loadRelation() async {
    // The relation response already contains the peer's current profile.
    // Reuse it on visible chats without adding a second request per poll.
    _nextPeerProfileRead = DateTime.now().add(const Duration(minutes: 1));
    try {
      final user = await ref
          .read(kugouSocialRepositoryProvider)
          .conversationIdentity(widget.owner, widget.user.id);
      if (!mounted) return;
      ref
          .read(kugouSocialRelationsProvider.notifier)
          .confirm(user.id, user.relation);
      setState(() {
        _relation = user.relation;
        if (user.avatar.isNotEmpty) _latestPeerAvatar = user.avatar;
      });
      await _history.restore();
      if (!mounted) return;
      final summary = _history.conversations
          .where((row) => row.isPrivate && row.peerId == user.id)
          .firstOrNull;
      if (summary != null) await _history.confirmSender(summary, user);
    } on Object {
      // The chat remains usable when its optional relation subtitle is unknown.
    }
  }

  Future<void> _restoreChat() async {
    if (_restoringCache) return;
    _restoringCache = true;
    await _history.restore();
    _mergeSyncedMessages();
  }

  // The conversation endpoint and the inbox sync can finish independently.
  // Accept rows for this chat from both feeds, deduplicated by server ID.
  void _mergeSyncedMessages() {
    final target = _target;
    if (!mounted || target == null) return;
    final unseen = parseKugouNoticeHistory({
      'status': 1,
      'list': _history.messages(target.tag),
    }).where((message) => !_messages.containsKey(message.id)).toList();
    if (unseen.isEmpty) return;
    setState(() {
      for (final message in unseen) {
        _messages[message.id] = message;
      }
    });
    if (ModalRoute.of(context)?.isCurrent ?? true) {
      final newest = _ordered.lastOrNull;
      if (newest != null) {
        unawaited(_history.markViewed(target.tag, newest.id));
      }
    }
  }

  Future<void> _load({bool older = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      final repository = ref.read(kugouSocialRepositoryProvider);
      final target =
          _target ??
          await repository.conversation(
            widget.owner,
            widget.user,
            existing: widget.target,
          );
      if (!mounted) return;
      if (_target == null) setState(() => _target = target);
      if (!_loadedHistory && !older) {
        // A slow app-data directory cannot make a live chat unresponsive.
        unawaited(_restoreChat());
      }
      if (!older) {
        unawaited(_history.synchronize(maxPages: 1));
      }
      final before = older ? _ordered.firstOrNull?.id ?? '' : '';
      final rows = await repository.chat(widget.owner, target, before: before);
      if (!mounted) return;
      setState(() {
        for (final row in rows) {
          _messages[row.id] = row;
        }
        if (older || !_loadedHistory) _older = rows.length == 30;
        _loadedHistory = true;
        _error = '';
      });
      if (ModalRoute.of(context)?.isCurrent ?? true) {
        final newest = _ordered.lastOrNull;
        if (newest != null) {
          unawaited(_history.markViewed(target.tag, newest.id));
        }
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final target = _target, text = _input.text;
    if (target == null || _sending || text.trim().isEmpty) return;
    setState(() => _sending = true);
    try {
      final messageId = await ref
          .read(kugouSocialRepositoryProvider)
          .send(widget.owner, target, text);
      if (!mounted) return;
      _messages[messageId] = KugouNoticeChatMessage(
        id: messageId,
        sender: widget.owner.userId,
        text: text.trim(),
        time: DateTime.now().millisecondsSinceEpoch,
        type: KugouPrivateMessage.textType,
      );
      if (_input.text == text) _input.clear();
      setState(() {});
      unawaited(
        _history.recordConfirmed(
          tag: target.tag,
          id: messageId,
          payload: KugouPrivateMessage.text(
            text,
            nickname: widget.owner.nickname,
          ),
          peerName: target.name.isEmpty ? widget.user.displayName : target.name,
          peerAvatar: widget.user.avatar,
        ),
      );
      await _load();
    } on Object catch (error) {
      if (mounted) {
        await showKugouSocialFailure(
          context,
          title: '发送未确认',
          message: _failure(error),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// A returned ID is the server's acceptance boundary for every rich message.
  /// Decode the same wire payload used by recovered history so the immediate
  /// card and its restored copy always expose identical content.
  void _recordSentContent(String id, Map<String, Object?> payload) {
    final target = _target;
    if (!mounted || target == null) return;
    final now = DateTime.now();
    final rows = parseKugouNoticeHistory({
      'status': 1,
      'list': [
        {
          'msgid': id,
          'uid': widget.owner.userId,
          'addtime': now.millisecondsSinceEpoch ~/ 1000,
          'message': payload,
        },
      ],
    });
    setState(() => _messages[id] = rows.single);
    unawaited(
      _history.recordConfirmed(
        tag: target.tag,
        id: id,
        payload: payload,
        peerName: target.name.isEmpty ? widget.user.displayName : target.name,
        peerAvatar: widget.user.avatar,
        time: now,
      ),
    );
    unawaited(_load());
  }

  Future<void> _sendImage() async {
    final target = _target;
    if (target == null || _sending) return;
    setState(() => _sending = true);
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 88,
      );
      if (!mounted || photo == null) return;
      if (await photo.length() > KugouChatMediaRepository.maxBytes) {
        throw const KugouOfficialException('图片过大，请选择小于 10 MB 的图片');
      }
      final bytes = await photo.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      late final int width, height;
      try {
        final frame = await codec.getNextFrame();
        width = frame.image.width;
        height = frame.image.height;
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      if (!mounted) return;
      final social = ref.read(kugouSocialRepositoryProvider);
      final image = await KugouChatMediaRepository(social.api).uploadImage(
        widget.owner,
        bytes,
        width: width,
        height: height,
        abortTrigger: _retired.future,
      );
      if (!mounted) return;
      final id = await social.sendImage(widget.owner, target, image);
      if (!mounted) return;
      _recordSentContent(
        id,
        KugouPrivateMessage.image(image, nickname: widget.owner.nickname),
      );
    } on Object catch (error) {
      if (mounted) {
        await showKugouSocialFailure(
          context,
          title: '图片发送未确认',
          message: _failure(error),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendSong() async {
    final target = _target;
    if (target == null || _sending) return;
    setState(() => _sending = true);
    try {
      final Track? track = await pickKugouChatSong(context, widget.owner);
      if (!mounted || track == null) return;
      final id = await ref
          .read(kugouSocialRepositoryProvider)
          .sendSong(widget.owner, target, track);
      if (!mounted) return;
      final account = ref.read(platformAccountProvider).value;
      if (account?.ownerId != widget.owner.ownerId ||
          account?.token != widget.owner.token) {
        return;
      }
      ref.read(platformArtworkRepositoryProvider).rememberKugouCover(track);
      _recordSentContent(
        id,
        KugouPrivateMessage.song(track, nickname: widget.owner.nickname),
      );
      showMusicNotice(
        context,
        icon: Icons.check_rounded,
        title: '歌曲分享成功',
        message: '已发送至当前会话',
      );
    } on Object catch (error) {
      if (mounted) {
        await showKugouSocialFailure(
          context,
          title: '歌曲发送未确认',
          message: _failure(error),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<bool> _sendVoice(File file, int seconds, Future<void> abort) async {
    final target = _target;
    if (target == null || _sending) return false;
    setState(() => _sending = true);
    try {
      if (await file.length() > KugouVoiceRepository.maxBytes) {
        throw const KugouOfficialException('录音文件过大');
      }
      final social = ref.read(kugouSocialRepositoryProvider);
      // Relationships may change while a recording draft is being prepared.
      // Reject before uploading bytes, while retaining the user's draft.
      await social.ensureVoiceAllowed(widget.owner, target);
      final voice = await KugouVoiceRepository(social.api).upload(
        widget.owner,
        await file.readAsBytes(),
        seconds: seconds,
        abortTrigger: abort,
      );
      if (!mounted) return false;
      final id = await social.sendVoice(widget.owner, target, voice);
      if (!mounted) return false;
      setState(() {
        _messages[id] = KugouNoticeChatMessage(
          id: id,
          sender: widget.owner.userId,
          text: '[语音]',
          time: DateTime.now().millisecondsSinceEpoch,
          type: KugouVoiceMessage.type,
          voice: voice,
        );
      });
      unawaited(
        _history.recordConfirmed(
          tag: target.tag,
          id: id,
          payload: KugouPrivateMessage.voice(
            voice,
            nickname: widget.owner.nickname,
          ),
          peerName: target.name.isEmpty ? widget.user.displayName : target.name,
          peerAvatar: widget.user.avatar,
        ),
      );
      unawaited(_load());
      return true;
    } on Object catch (error) {
      if (mounted) {
        await showKugouSocialFailure(
          context,
          title: '语音发送未确认',
          message: _failure(error),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<bool> _prepareVoice() async {
    final target = _target;
    if (target == null || _sending) return false;
    try {
      await ref
          .read(kugouSocialRepositoryProvider)
          .ensureVoiceAllowed(widget.owner, target);
      return mounted;
    } on Object catch (error) {
      if (mounted) {
        await showKugouSocialFailure(
          context,
          title: '暂时无法录制语音',
          message: _failure(error),
        );
      }
      return false;
    }
  }

  @override
  void dispose() {
    _updates?.cancel();
    _history.removeListener(_mergeSyncedMessages);
    _input.dispose();
    _retired.complete();
    _activeVoice.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = kugouSocialOwnerIsCurrent(ref, widget.owner);
    final theme = Theme.of(context).colorScheme;
    final bikini = hasBikiniTheme(context);
    final rows = _ordered.reversed.toList(growable: false);
    final peerAvatar = current
        ? _latestPeerAvatar ??
              _peerAvatar(ref, widget.owner, widget.user.id, widget.user.avatar)
        : '';
    final confirmedRelation = ref.watch(
      kugouSocialRelationsProvider,
    )[widget.user.id];
    final days = kugouMutualFollowDays(
      rows,
      _relation == null ? null : confirmedRelation ?? _relation,
    );
    return PlatformPageFrame(
      title: widget.user.displayName,
      subtitle: days == null ? '' : '已互相关注$days天',
      musicChrome: false,
      actions: [
        if (bikini && MediaQuery.sizeOf(context).width >= 330)
          const BikiniCharacterBadge(BikiniCharacter.squidward, size: 38),
        TextButton(
          onPressed: current
              ? () => openKugouSocialPage(
                  context,
                  KugouUserProfilePage(widget.owner, widget.user),
                )
              : null,
          child: const Text('去主页'),
        ),
      ],
      child: !current
          ? const Center(child: Text('酷狗账号已变化'))
          : BikiniChatBackdrop(
              child: Column(
                children: [
                  Expanded(
                    child: MusicRefreshIndicator(
                      windowsOnly: true,
                      onRefresh: _load,
                      child: ScrollViewportEdges(
                        top: false,
                        child: ListView.builder(
                          reverse: true,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                          itemCount: rows.length + 1,
                          itemBuilder: (context, index) {
                            if (index == rows.length) {
                              if (_error.isNotEmpty) {
                                return _Retry(_error, _load);
                              }
                              if (_busy && rows.isEmpty) {
                                return const Center(
                                  child: CupertinoActivityIndicator(),
                                );
                              }
                              if (_older) {
                                return Center(
                                  child: TextButton(
                                    onPressed: () => _load(older: true),
                                    child: const Text('查看更早消息'),
                                  ),
                                );
                              }
                              return const SizedBox.shrink();
                            }
                            final row = rows[index];
                            final own = row.sender == widget.owner.userId;
                            final time = kugouChatTime(
                              row.time,
                              index + 1 < rows.length
                                  ? rows[index + 1].time
                                  : null,
                            );
                            if (row.isFriendship) {
                              return Column(
                                key: ValueKey(row.id),
                                children: [
                                  if (time.isNotEmpty)
                                    KugouChatTimeSeparator(time),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      18,
                                      8,
                                      18,
                                      8,
                                    ),
                                    child: Text(
                                      row.text,
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: theme.onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                ],
                              );
                            }
                            final invite = KugouFriendInvitation.fromMessage(
                              row,
                            );
                            final bubbleInk = own
                                ? theme.onPrimary
                                : theme.onSurface;
                            final message = row.voice != null
                                ? Builder(
                                    builder: (context) =>
                                        KugouVoicePlaybackButton(
                                          voice: row.voice!,
                                          id: row.id,
                                          active: _activeVoice,
                                          color: bikini
                                              ? DefaultTextStyle.of(
                                                      context,
                                                    ).style.color ??
                                                    bubbleInk
                                              : bubbleInk,
                                        ),
                                  )
                                : KugouChatMessageBody(
                                    text: row.text,
                                    image: row.image,
                                    song: row.song,
                                    style: bikini
                                        ? null
                                        : TextStyle(color: bubbleInk),
                                  );
                            final bubble = Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                mainAxisAlignment: own
                                    ? MainAxisAlignment.end
                                    : MainAxisAlignment.start,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if (!own) ...[
                                    GestureDetector(
                                      onTap: () => openKugouSocialPage(
                                        context,
                                        KugouUserProfilePage(
                                          widget.owner,
                                          widget.user,
                                        ),
                                      ),
                                      child: PlatformAvatar(
                                        url: peerAvatar,
                                        size: 34,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Flexible(
                                    child: invite != null
                                        ? KugouInvitationCard(
                                            owner: widget.owner,
                                            invitation: invite,
                                          )
                                        : bikini
                                        ? ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 300,
                                            ),
                                            child: BikiniChatBubble(
                                              mine: own,
                                              child: message,
                                            ),
                                          )
                                        : DecoratedBox(
                                            decoration: BoxDecoration(
                                              color: own
                                                  ? theme.primary
                                                  : theme.surfaceContainerHigh,
                                              borderRadius:
                                                  BorderRadius.circular(17),
                                            ),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 13,
                                                    vertical: 10,
                                                  ),
                                              child: message,
                                            ),
                                          ),
                                  ),
                                  if (own) ...[
                                    const SizedBox(width: 8),
                                    PlatformAvatar(
                                      url: ref.watch(
                                        platformAccountAvatarProvider(
                                          widget.owner.ownerId,
                                        ),
                                      ),
                                      size: 34,
                                    ),
                                  ],
                                ],
                              ),
                            );
                            return Column(
                              key: ValueKey(row.id),
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (time.isNotEmpty)
                                  KugouChatTimeSeparator(time),
                                bubble,
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  if (_target != null)
                    Padding(
                      // PlatformPageFrame already reserves the Windows dock.
                      // Keep the surrounding route's inset on mobile.
                      padding: EdgeInsets.only(
                        bottom: isWindowsDesktop
                            ? 0
                            : BetaContentInsets.bottomOf(context),
                      ),
                      child: KugouChatComposer(
                        key: ValueKey(widget.user.id),
                        controller: _input,
                        sending: _sending,
                        keyboardVisible:
                            MediaQuery.viewInsetsOf(context).bottom > 0,
                        onSend: _send,
                        hintText: '发私信',
                        onVoice: _sendVoice,
                        onPrepareVoice: _prepareVoice,
                        onImage: _sendImage,
                        onSong: _sendSong,
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

class _Retry extends StatelessWidget {
  const _Retry(this.label, this.onRetry);
  final String label;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, textAlign: TextAlign.center),
        TextButton(onPressed: onRetry, child: const Text('重试')),
      ],
    ),
  );
}
