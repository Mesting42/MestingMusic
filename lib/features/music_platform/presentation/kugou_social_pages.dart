import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../kugou_together/kugou_friend_listen_page.dart';
import '../../notifications/kugou_notice_history.dart';
import '../../notifications/notification_models.dart';
import '../../notifications/notification_target.dart';
import '../data/kugou_official_api.dart';
import '../data/kugou_social_repository.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import 'platform_avatar.dart';
import 'platform_comment_composer.dart';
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
      current?.kugouStandardToken == owner.kugouStandardToken;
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
        for (final (label, icon, page) in [
          ('好友', CupertinoIcons.person_2, KugouContactsScreen(owner: owner)),
          (
            '访客',
            CupertinoIcons.person_crop_circle,
            KugouContactsScreen(owner: owner, initial: KugouContacts.visitors),
          ),
          (
            '消息中心',
            CupertinoIcons.bubble_left_bubble_right,
            KugouMessageCenter(owner),
          ),
        ])
          BetaGlassButton(
            height: 44,
            label: label,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17),
                const SizedBox(width: 6),
                Text(label),
              ],
            ),
            onPressed: () => openKugouSocialPage(context, page),
          ),
      ],
    ),
  );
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
    this.onCount,
    this.onAction,
    this.actionLabel,
    super.key,
  });

  final PlatformSession owner;
  final KugouContacts group;
  final ValueChanged<int?>? onCount;
  final ValueChanged<KugouContact>? onAction;
  final String? actionLabel;

  @override
  ConsumerState<KugouContactList> createState() => _KugouContactListState();
}

class _KugouContactListState extends ConsumerState<KugouContactList> {
  final _rows = <String, KugouContact>{};
  final _recommended = <String, KugouContact>{};
  KugouFollowingKind _kind = KugouFollowingKind.all;
  String _query = '', _error = '', _recommendationError = '';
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

  Future<void> _load({bool first = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    final page = first ? 1 : _page + 1;
    try {
      final result = await ref
          .read(kugouSocialRepositoryProvider)
          .contacts(widget.owner, widget.group, page: page);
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
          result.contacts.isEmpty) {
        unawaited(_loadRecommendations());
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadRecommendations() async {
    if (_recommendationBusy || !_recommendationsEnabled) return;
    setState(() {
      _recommendationBusy = true;
      _recommendationError = '';
    });
    try {
      final result = await ref
          .read(kugouSocialRepositoryProvider)
          .recommendations(widget.owner);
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
    try {
      await ref
          .read(kugouSocialRepositoryProvider)
          .setFollowing(widget.owner, user.id, true);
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
    return ListTile(
      key: ValueKey(user.id),
      leading: GestureDetector(
        onTap: () => openKugouSocialPage(
          context,
          KugouUserProfilePage(widget.owner, user),
        ),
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
      onTap: () => openKugouSocialPage(
        context,
        KugouUserProfilePage(widget.owner, user),
      ),
      trailing: widget.actionLabel == null
          ? null
          : TextButton(
              onPressed: widget.onAction == null
                  ? null
                  : () => widget.onAction!(user),
              child: Text(widget.actionLabel!),
            ),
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
                Switch.adaptive(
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
            for (final user in recommended)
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
    if (!kugouSocialOwnerIsCurrent(ref, widget.owner)) {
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
          child: RefreshIndicator(
            onRefresh: () => _load(first: true),
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 36),
              itemCount: rows.length + 1,
              itemBuilder: (context, index) {
                if (index < rows.length) return _row(rows[index]);
                if (_busy) {
                  return const Center(child: CupertinoActivityIndicator());
                }
                if (_error.isNotEmpty) {
                  return _Retry(
                    _error,
                    () => _load(first: _page == 0 || !_more),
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
                          _query.isNotEmpty ? '没有匹配的人' : '还没有关注${_kind.label}',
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

  bool _changingFollow = false;
  int _section = 0;

  String _fieldText(Map<String, dynamic> fields, List<String> keys) {
    for (final key in keys) {
      final value = noticeText(fields[key], 160);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  List<Map<String, dynamic>> _fieldRows(
    Map<String, dynamic> fields,
    List<String> keys,
  ) {
    for (final key in keys) {
      final value = fields[key];
      if (value is List) {
        return value
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList(growable: false);
      }
    }
    return const [];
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
      await ref
          .read(kugouSocialRepositoryProvider)
          .setFollowing(widget.owner, widget.user.id, follow);
      if (mounted) setState(() => _profile = _load());
    } on Object catch (error) {
      if (mounted) {
        showMusicNotice(
          context,
          icon: CupertinoIcons.info_circle,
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
      centerTitle: true,
      title: widget.user.displayName,
      child: !current
          ? const Center(child: Text('酷狗账号已变化，请重新打开页面'))
          : FutureBuilder<KugouSocialProfile>(
              future: _profile,
              builder: (context, snapshot) {
                final user = snapshot.data?.contact ?? widget.user;
                final fields =
                    snapshot.data?.fields ?? const <String, dynamic>{};
                final relation = snapshot.data?.relation;
                final signature = _fieldText(fields, [
                  'descri',
                  'signature',
                  'intro',
                  'personal_signature',
                ]);
                final location = _fieldText(fields, [
                  'location',
                  'address',
                  'city',
                  'province',
                ]);
                final listenTime = _fieldText(fields, [
                  'listen_time',
                  'listen_duration',
                  'play_time',
                ]);
                final detailRows = _fieldRows(fields, [
                  'playlists',
                  'playlist',
                  'song_list',
                  'works',
                  'opus_list',
                ]);
                final dynamicRows = _fieldRows(fields, [
                  'dynamic_list',
                  'dynamics',
                  'feed',
                  'activity',
                ]);
                return ListView(
                  padding: const EdgeInsets.all(22),
                  children: [
                    Center(child: PlatformAvatar(url: user.avatar, size: 92)),
                    const SizedBox(height: 16),
                    Text(
                      user.displayName,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    if (user.subtitle.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(user.subtitle, textAlign: TextAlign.center),
                      ),
                    if (signature.isNotEmpty && signature != user.subtitle)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(signature, textAlign: TextAlign.center),
                      ),
                    if (snapshot.hasData)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 10,
                          runSpacing: 6,
                          children: [
                            if (int.tryParse('${fields['p_grade']}')
                                case final grade? when grade > 0)
                              Text('Lv.$grade'),
                            if (fields['gender'] == 0) const Text('男'),
                            if (fields['gender'] == 1) const Text('女'),
                            for (final key in [
                              'province',
                              'city',
                              'occupation',
                            ])
                              if (fields[key] is String &&
                                  (fields[key] as String).isNotEmpty)
                                Text(fields[key] as String),
                            if (fields['hobby'] is String &&
                                (fields['hobby'] as String).isNotEmpty)
                              Text(fields['hobby'] as String),
                            if (location.isNotEmpty) Text(location),
                            if (listenTime.isNotEmpty) Text(listenTime),
                          ],
                        ),
                      ),
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 14,
                      runSpacing: 8,
                      children: [
                        for (final (key, label) in [
                          ('follows', '关注'),
                          ('fans', '粉丝'),
                          ('friends', '好友'),
                        ])
                          if (int.tryParse('${fields[key]}') case final count?)
                            Text('$count $label'),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (user.id != widget.owner.userId)
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          BetaGlassButton(
                            label: '私信',
                            child: const Text('私信'),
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
                              label: relation.isOdd ? '取消关注' : '关注',
                              onPressed: _changingFollow
                                  ? null
                                  : () => _setFollowing(!relation.isOdd),
                              child: Text(switch (relation) {
                                3 => '互相关注',
                                1 => '已关注',
                                2 => '回关',
                                _ => '关注',
                              }),
                            ),
                        ],
                      ),
                    if (snapshot.hasData) ...[
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          Expanded(
                            child: TextButton(
                              onPressed: () => setState(() => _section = 0),
                              style: TextButton.styleFrom(
                                foregroundColor: _section == 0
                                    ? Theme.of(context).colorScheme.primary
                                    : null,
                              ),
                              child: const Text('主页'),
                            ),
                          ),
                          Expanded(
                            child: TextButton(
                              onPressed: () => setState(() => _section = 1),
                              style: TextButton.styleFrom(
                                foregroundColor: _section == 1
                                    ? Theme.of(context).colorScheme.primary
                                    : null,
                              ),
                              child: const Text('动态'),
                            ),
                          ),
                        ],
                      ),
                      if (_section == 0 && detailRows.isNotEmpty)
                        _profileSection(context, '歌单与作品', detailRows),
                      if (_section == 1 && dynamicRows.isNotEmpty)
                        _profileSection(context, '动态', dynamicRows),
                      if ((_section == 0 && detailRows.isEmpty) ||
                          (_section == 1 && dynamicRows.isEmpty))
                        Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: Center(
                            child: Text(
                              _section == 0 ? '暂无公开歌单或作品' : '暂无公开动态',
                              style: TextStyle(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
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
  String _cursor = '', _error = '';
  bool _initial = true, _loading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh(reset: true));
  }

  Future<void> _refresh({bool reset = false}) async {
    if (_loading) return;
    if (reset) {
      _cursor = '';
      _notices.clear();
    }
    _loading = true;
    try {
      final feed = await ref
          .read(kugouSocialRepositoryProvider)
          .messages(widget.owner, _cursor);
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
    final seenTags = <String>{};
    final rows = [
      for (final event in ordered)
        if (event.target?.kind != NoticeTargetKind.conversation ||
            seenTags.add(event.target!.tag))
          event,
    ];
    return PlatformPageFrame(
      title: '消息中心',
      child: RefreshIndicator(
        onRefresh: () => _refresh(reset: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: ListTile(
                    dense: true,
                    title: Text(
                      '关注公众号，可得勋章及活动福利',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: TextButton(
                      onPressed: () => showMusicNotice(
                        context,
                        icon: CupertinoIcons.person_crop_circle_badge_plus,
                        title: '关注入口待酷狗确认',
                        message: '当前版本不会伪造关注成功状态。',
                      ),
                      child: const Text('去关注'),
                    ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                child: Wrap(
                  alignment: WrapAlignment.spaceAround,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    _shortcut(
                      '点赞',
                      CupertinoIcons.hand_thumbsup,
                      () => _openNotices('点赞', 'likes'),
                    ),
                    _shortcut(
                      '评论和@',
                      CupertinoIcons.chat_bubble,
                      () => _openNotices('评论和@', 'comments'),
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
                    trailing: const Icon(
                      CupertinoIcons.chevron_right,
                      size: 16,
                    ),
                    onTap: () => openKugouSocialPage(
                      context,
                      KugouFriendListenInvitesPage(widget.owner),
                    ),
                  ),
                ),
              ),
            ),
            if (_initial || _error.isNotEmpty || rows.isEmpty)
              SliverToBoxAdapter(
                child: _initial
                    ? const Center(child: CupertinoActivityIndicator())
                    : _error.isNotEmpty
                    ? _Retry(_error, () => unawaited(_refresh()))
                    : const Center(child: Text('暂时没有新消息')),
              ),
            SliverList.builder(
              itemCount: rows.length + (_cursor.isEmpty ? 0 : 1),
              itemBuilder: (context, index) {
                if (index == rows.length) {
                  return Center(
                    child: TextButton(
                      onPressed: _loading ? null : () => unawaited(_refresh()),
                      child: const Text('查看更早消息'),
                    ),
                  );
                }
                final item = rows[index];
                final target = item.target;
                return ListTile(
                  leading: CircleAvatar(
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
                  onTap: () {
                    if (target?.kind == NoticeTargetKind.conversation) {
                      openKugouSocialPage(
                        context,
                        KugouPrivateChat(
                          widget.owner,
                          KugouContact(id: target!.id, name: target.name),
                          target: target,
                        ),
                      );
                    } else {
                      _showNotice(item);
                    }
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _shortcut(String label, IconData icon, VoidCallback action) =>
      TextButton(
        onPressed: action,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(radius: 22, child: Icon(icon, size: 21)),
            const SizedBox(height: 5),
            Text(label),
          ],
        ),
      );

  void _openNotices(String label, String section) {
    final rows = _notices.values
        .where(
          (event) =>
              event.target?.section == section ||
              (section == 'comments' && event.target?.section == 'mentions'),
        )
        .toList();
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
  final _messages = <String, KugouNoticeChatMessage>{};
  NoticeTarget? _target;
  String _error = '';
  bool _busy = false, _sending = false, _older = false;
  Timer? _updates;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _updates = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted &&
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_load());
      }
    });
  }

  List<KugouNoticeChatMessage> get _ordered =>
      _messages.values.toList()..sort((a, b) => a.time.compareTo(b.time));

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
      final before = older ? _ordered.firstOrNull?.id ?? '' : '';
      final rows = await repository.chat(widget.owner, target, before: before);
      if (!mounted) return;
      setState(() {
        _target = target;
        for (final row in rows) {
          _messages[row.id] = row;
        }
        _older = rows.length == 30;
        _error = '';
      });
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
        type: 801,
      );
      if (_input.text == text) _input.clear();
      setState(() {});
      await _load();
    } on Object catch (error) {
      if (mounted) {
        showMusicNotice(
          context,
          icon: CupertinoIcons.info_circle,
          title: '发送未确认',
          message: _failure(error),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    _updates?.cancel();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = kugouSocialOwnerIsCurrent(ref, widget.owner);
    final theme = Theme.of(context).colorScheme;
    final rows = _ordered.reversed.toList(growable: false);
    return PlatformPageFrame(
      title: widget.user.displayName,
      musicChrome: false,
      actions: [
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
          : Column(
              children: [
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.builder(
                      reverse: true,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                      itemCount: rows.length + 1,
                      itemBuilder: (context, index) {
                        if (index == rows.length) {
                          if (_error.isNotEmpty) return _Retry(_error, _load);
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
                        return Padding(
                          key: ValueKey(row.id),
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
                                    url: widget.user.avatar,
                                    size: 34,
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Flexible(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: own
                                        ? theme.primary
                                        : theme.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(17),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 13,
                                      vertical: 10,
                                    ),
                                    child: SelectableText(
                                      row.text,
                                      style: TextStyle(
                                        color: own
                                            ? theme.onPrimary
                                            : theme.onSurface,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (own) ...[
                                const SizedBox(width: 8),
                                PlatformAvatar(
                                  url: widget.owner.avatarUrl,
                                  size: 34,
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
                if (_target != null)
                  PlatformCommentComposer(
                    controller: _input,
                    sending: _sending,
                    keyboardVisible:
                        MediaQuery.viewInsetsOf(context).bottom > 0,
                    onSend: _send,
                    sendLabel: '发送消息',
                    hintText: '发私信',
                    singleLine: true,
                  ),
              ],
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
