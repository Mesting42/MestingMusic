import '../../../shared/widgets/playlist_play_count_badge.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/artwork_reveal_boundary.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/music_glass_segments.dart';
import '../domain/platform_search_user.dart';
import '../music_platform_providers.dart';
import '../presentation/platform_design.dart';
import '../presentation/platform_feedback.dart';
import 'netease_features_page.dart';
import 'netease_features_repository.dart';
import 'netease_user_providers.dart';
import 'netease_user_repository.dart';
import 'netease_profile_status.dart';
import 'messages/netease_messages_page.dart';
import 'messages/netease_messages_repository.dart';
import '../../themes/music_typography.dart';

void openNeteaseUser(BuildContext context, PlatformSearchUser user) =>
    Navigator.of(context).push(
      MestingPageRoute<void>(
        builder: (_) => NeteaseUserProfilePage(user: user),
      ),
    );

/// Relationship controls are shared across search, profiles and connection
/// lists. Glass press/drag cancellation remains in the common implementation.
class NeteaseFollowButton extends ConsumerWidget {
  const NeteaseFollowButton({
    required this.user,
    this.cupertino = false,
    super.key,
  });
  final PlatformSearchUser user;
  final bool cupertino;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(platformAccountProvider).value?.userId == user.id) {
      return const Text('我自己');
    }
    final relation = ref.watch(neteaseUserRelationsProvider)[user.id];
    final followed = relation?.followed ?? user.followed;
    final label = followed ? (user.followsMe ? '互相关注' : '已关注') : '关注';
    Future<void> toggle() async {
      final identity = ref.read(platformAccountProvider).value;
      if (followed) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => cupertino
              ? CupertinoAlertDialog(
                  title: const Text(
                    '取消关注？',
                    style: MusicTypography.titleEmphasis,
                  ),
                  content: Text('将不再关注${user.nickname}。'),
                  actions: [
                    CupertinoDialogAction(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text(
                        '保留关注',
                        style: MusicTypography.regularText,
                      ),
                    ),
                    CupertinoDialogAction(
                      isDestructiveAction: true,
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text(
                        '取消关注',
                        style: MusicTypography.regularText,
                      ),
                    ),
                  ],
                )
              : AlertDialog(
                  title: const Text('取消关注？'),
                  content: Text('将不再关注${user.nickname}。'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('保留关注'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('取消关注'),
                    ),
                  ],
                ),
        );
        if (confirmed != true || !context.mounted) return;
      }
      if (!context.mounted ||
          ref.read(platformAccountProvider).value?.ownerId !=
              identity?.ownerId ||
          ref.read(platformAccountProvider).value?.token != identity?.token) {
        return;
      }
      try {
        await ref
            .read(neteaseUserRelationsProvider.notifier)
            .setFollowed(user.id, !followed, previous: followed);
      } catch (error) {
        if (context.mounted &&
            ref.read(platformAccountProvider).value?.ownerId ==
                identity?.ownerId &&
            ref.read(platformAccountProvider).value?.token == identity?.token) {
          showPlatformFailure(context, error);
        }
      }
    }

    if (cupertino) {
      final colors = Theme.of(context).colorScheme;
      return Semantics(
        label: '$label ${user.nickname}',
        button: true,
        child: CupertinoButton(
          key: ValueKey('netease-follow-${user.id}'),
          onPressed: relation?.busy == true ? null : toggle,
          minimumSize: const Size(84, 38),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          borderRadius: BorderRadius.circular(22),
          color: followed ? colors.surfaceContainerHighest : colors.primary,
          disabledColor: colors.surfaceContainerHighest,
          child: relation?.busy == true
              ? const CupertinoActivityIndicator(radius: 9)
              : Text(
                  label,
                  style: TextStyle(
                    fontSize: MusicTypography.footnoteSize,
                    fontWeight: MusicTypography.bodyWeight,
                    color: followed ? colors.onSurface : colors.onPrimary,
                  ),
                ),
        ),
      );
    }
    return BetaGlassButton(
      key: ValueKey('netease-follow-${user.id}'),
      label: '$label ${user.nickname}',
      height: 48,
      horizontalPadding: 14,
      fontSize: 13,
      accent: !followed,
      loading: relation?.busy == true,
      onPressed: toggle,
      child: Text(label),
    );
  }
}

class NeteaseSearchUserRow extends StatelessWidget {
  const NeteaseSearchUserRow({required this.user, super.key});
  final PlatformSearchUser user;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
    child: Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () => openNeteaseUser(context, user),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  _Avatar(user: user, size: 52),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.nickname,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: MusicTypography.calloutSize,
                            fontWeight: MusicTypography.bodyWeight,
                          ),
                        ),
                        if (user.signature.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            user.signature,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: MusicTypography.footnoteSize,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        NeteaseFollowButton(user: user),
      ],
    ),
  );
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.user, required this.size});
  final PlatformSearchUser user;
  final double size;
  @override
  Widget build(BuildContext context) => ClipOval(
    child: user.avatar.isEmpty
        ? SizedBox.square(
            dimension: size,
            child: ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const Icon(Icons.person_outline),
            ),
          )
        : ArtworkImage(uri: user.avatar, width: size, height: size),
  );
}

class NeteaseUserProfilePage extends ConsumerStatefulWidget {
  const NeteaseUserProfilePage({required this.user, super.key});
  final PlatformSearchUser user;
  @override
  ConsumerState<NeteaseUserProfilePage> createState() =>
      _NeteaseUserProfilePageState();
}

class _NeteaseUserProfilePageState
    extends ConsumerState<NeteaseUserProfilePage> {
  late final repository = ref.read(neteaseUserRepositoryProvider);
  late PlatformSearchUser user = widget.user;
  final _playlists = <NeteasePublicPlaylist>[];
  bool _busy = false, _more = true;
  int _offset = 0;
  NeteaseProfileSection _section = NeteaseProfileSection.music;
  NeteaseProfilePresentation? _presentation;
  Future<List<NeteaseItem>>? _podcasts;
  Future<List<String>>? _notes;

  Map<NeteaseProfileSection, int?> get _sections => switch (_presentation) {
    null => const {NeteaseProfileSection.music: null},
    NeteaseProfilePresentation(:final sections) =>
      sections ??
          {for (final value in NeteaseProfileSection.values) value: null},
  };
  String? _profileError, _playlistError;
  bool get current =>
      mounted && identical(repository, ref.read(neteaseUserRepositoryProvider));

  @override
  void initState() {
    super.initState();
    unawaited(Future<void>.microtask(_profile));
    unawaited(Future<void>.microtask(_loadPresentation));
    unawaited(Future<void>.microtask(_loadMore));
  }

  Future<void> _loadPresentation() async {
    try {
      final presentation = await repository.profilePresentation(widget.user.id);
      if (!current) return;
      setState(() {
        _presentation = presentation;
        if (!_sections.containsKey(_section)) {
          _section = NeteaseProfileSection.music;
        }
      });
    } catch (_) {
      // Optional decoration and availability metadata can be absent on older
      // responses. The basic profile and the explicit section reads still work.
      if (current) {
        setState(() => _presentation = const NeteaseProfilePresentation());
      }
    }
  }

  Future<void> _profile() async {
    try {
      final value = await repository.profile(widget.user.id);
      if (current) {
        setState(() {
          user = value;
          _profileError = null;
        });
      }
    } catch (_) {
      if (current) setState(() => _profileError = '资料暂时无法更新');
    }
  }

  Future<void> _loadMore() async {
    if (_busy || !_more || !current) return;
    setState(() {
      _busy = true;
      _playlistError = null;
    });
    try {
      final page = await repository.playlists(widget.user.id, _offset);
      if (!current) return;
      setState(() {
        final ids = _playlists.map((v) => v.id).toSet();
        _playlists.addAll(page.items.where((v) => ids.add(v.id)));
        _offset += page.consumed;
        _more = page.more;
      });
    } catch (_) {
      if (current) setState(() => _playlistError = '歌单暂时无法加载，点此重试');
    } finally {
      if (current) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(neteaseUserRepositoryProvider);
    if (!current) {
      return const PlatformPageFrame(
        title: '用户主页',
        child: Center(child: Text('账号已变化，请返回后重新打开')),
      );
    }
    final relation = ref.watch(neteaseUserRelationsProvider)[user.id];
    final followers =
        user.followers +
        (relation == null
            ? 0
            : (relation.followed ? 1 : 0) - (user.followed ? 1 : 0));
    final created = _playlists.where((v) => v.creator == user.id).toList();
    final collected = _playlists.where((v) => v.creator != user.id).toList();
    final account = ref.watch(platformAccountProvider).value;
    final publicStatus = account == null
        ? null
        : ref.watch(neteaseProfileStatusProvider(user.id)).value;
    final cover = _presentation?.background ?? '';
    final insets = BetaContentInsets.musicPaddingOf(
      context,
      const EdgeInsets.fromLTRB(20, 0, 20, 180),
    );
    final profile = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _Avatar(user: user, size: 80),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user.nickname,
                    style: const TextStyle(
                      fontSize: MusicTypography.sectionTitleSize,
                      fontWeight: MusicTypography.titleWeight,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (publicStatus != null)
                    Text(
                      publicStatus.title,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (user.ipLocation.isNotEmpty)
                    Text('IP 属地 ${user.ipLocation}'),
                  if (user.level != null) Text('Lv.${user.level}'),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 18,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            NeteaseFollowButton(user: user),
            if (account != null && account.userId != user.id)
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MestingPageRoute<void>(
                    builder: (_) => NeteaseChatPage(
                      peer: NeteasePerson(user.id, user.nickname, user.avatar),
                    ),
                  ),
                ),
                child: const Text('聊天'),
              ),
            TextButton(
              onPressed: () => _connections(false),
              child: Text('${user.following} 关注'),
            ),
            TextButton(
              onPressed: () => _connections(true),
              child: Text('${followers.clamp(0, 1 << 40)} 粉丝'),
            ),
          ],
        ),
        if (user.signature.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(user.signature),
        ],
        if (user.description.isNotEmpty && user.description != user.signature)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(user.description),
          ),
      ],
    );
    return PlatformPageFrame(
      title: '用户主页',
      headerInScroll: true,
      child: ListView(
        padding: EdgeInsets.only(bottom: insets.bottom),
        children: [
          _UserProfileMasthead(
            background: cover.isNotEmpty ? cover : user.background,
            profile: profile,
          ),
          for (final child in <Widget>[
            if (_profileError != null)
              TextButton(onPressed: _profile, child: Text('$_profileError，重试')),
            const SizedBox(height: 20),
            if (_sections.length > 1)
              MusicGlassSegments<NeteaseProfileSection>(
                expand: true,
                groupValue: _section,
                children: {
                  for (final section in _sections.keys)
                    section: Text(switch (section) {
                      NeteaseProfileSection.music => '音乐',
                      NeteaseProfileSection.podcasts => '播客',
                      NeteaseProfileSection.notes => '笔记',
                    }),
                },
                onValueChanged: (section) {
                  if (section != null) setState(() => _section = section);
                },
              ),
            const SizedBox(height: 12),
            if (_section == NeteaseProfileSection.music) ...[
              if (created.isNotEmpty) _playlistSection('创建的歌单', created),
              if (collected.isNotEmpty) _playlistSection('收藏的歌单', collected),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: ArtworkPendingContent(
                    child: Center(child: BetaActivityIndicator()),
                  ),
                ),
              if (_playlistError != null)
                TextButton(onPressed: _loadMore, child: Text(_playlistError!))
              else if (_more && !_busy)
                Center(
                  child: BetaGlassButton(
                    onPressed: _loadMore,
                    child: const Text('加载更多歌单'),
                  ),
                )
              else if (!_busy && _playlists.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('暂无可查看的公开歌单'),
                ),
            ] else if (_section == NeteaseProfileSection.podcasts)
              _PublicProfileList<NeteaseItem>(
                items: _sections[_section] == 0
                    ? null
                    : _podcasts ??= repository.publicPodcasts(user.id),
                empty: '暂无公开播客',
                onRetry: () => setState(() => _podcasts = null),
                row: (item) => ListTile(
                  leading: ArtworkImage(uri: item.cover, width: 44, height: 44),
                  title: Text(item.name),
                  subtitle: item.subtitle.isEmpty
                      ? null
                      : Text(
                          item.subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                  onTap: () => openNeteaseItem(context, item),
                ),
              )
            else
              _PublicProfileList<String>(
                items: _sections[_section] == 0
                    ? null
                    : _notes ??= repository.publicNotes(user.id),
                empty: '暂无公开笔记',
                onRetry: () => setState(() => _notes = null),
                row: (text) => ListTile(title: Text(text)),
              ),
          ])
            Padding(
              padding: EdgeInsets.only(left: insets.left, right: insets.right),
              child: child,
            ),
        ],
      ),
    );
  }

  void _connections(bool followers) => Navigator.of(context).push(
    MestingPageRoute<void>(
      builder: (_) =>
          NeteaseUserConnectionsPage(user: user, followers: followers),
    ),
  );

  Widget _playlistSection(String title, List<NeteasePublicPlaylist> values) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: MusicTypography.headingSize,
                fontWeight: MusicTypography.titleWeight,
              ),
            ),
          ),
          for (final value in values)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: !value.visible
                  ? const SizedBox(
                      width: 52,
                      height: 52,
                      child: Icon(Icons.lock_outline_rounded),
                    )
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: PlaylistPlayCountOverlay(
                        count: value.playCount,
                        compact: true,
                        child: ArtworkImage(
                          uri: value.cover,
                          width: 52,
                          height: 52,
                        ),
                      ),
                    ),
              title: Text(
                value.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(value.visible ? '${value.trackCount} 首' : '暂不可见'),
              onTap: !value.visible
                  ? null
                  : () => openNeteaseItem(
                      context,
                      NeteaseItem(
                        id: value.id,
                        name: value.name,
                        kind: NeteaseEntity.playlist,
                        cover: value.cover,
                      ),
                    ),
            ),
        ],
      );
}

/// The cover belongs to the whole top section, including the back control and
/// profile identity. Reserve its shape before the network artwork arrives.
class _UserProfileMasthead extends StatelessWidget {
  const _UserProfileMasthead({required this.background, required this.profile});

  final String background;
  final Widget profile;

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    final cover = background.isNotEmpty;
    final height = (MediaQuery.sizeOf(context).height * .40).clamp(
      210.0,
      420.0,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: cover ? height : 0),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          if (cover) ...[
            Positioned.fill(
              child: ArtworkImage(
                key: const ValueKey('netease-profile-cover'),
                uri: background,
                fit: BoxFit.cover,
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, .24, .58, .79, 1],
                    colors: [
                      Colors.black54,
                      Colors.black12,
                      palette.surface.withValues(alpha: .58),
                      palette.surface.withValues(alpha: .96),
                      palette.surface,
                    ],
                  ),
                ),
              ),
            ),
          ],
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              MediaQuery.paddingOf(context).top + 12,
              20,
              16,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    BetaGlassBackButton(overArtwork: cover),
                    const SizedBox(width: 14),
                    Flexible(
                      child: Text(
                        '用户主页',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: cover ? Colors.white : palette.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: cover ? 66 : 16),
                profile,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PublicProfileList<T> extends StatelessWidget {
  const _PublicProfileList({
    required this.items,
    required this.empty,
    required this.row,
    required this.onRetry,
  });

  final Future<List<T>>? items;
  final String empty;
  final Widget Function(T) row;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => items == null
      ? _emptyMessage()
      : FutureBuilder(
          future: items,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: BetaActivityIndicator());
            }
            if (snapshot.hasError) {
              return TextButton(
                onPressed: onRetry,
                child: const Text('内容暂时无法加载，点击重试'),
              );
            }
            final visible = snapshot.data ?? const [];
            return visible.isEmpty
                ? _emptyMessage()
                : Column(children: visible.map(row).toList());
          },
        );

  Widget _emptyMessage() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32),
    child: Center(child: Text(empty)),
  );
}

class NeteaseUserConnectionsPage extends ConsumerStatefulWidget {
  const NeteaseUserConnectionsPage({
    required this.user,
    required this.followers,
    super.key,
  });
  final PlatformSearchUser user;
  final bool followers;
  @override
  ConsumerState<NeteaseUserConnectionsPage> createState() =>
      _NeteaseUserConnectionsPageState();
}

class _NeteaseUserConnectionsPageState
    extends ConsumerState<NeteaseUserConnectionsPage> {
  late final repository = ref.read(neteaseUserRepositoryProvider);
  final _users = <PlatformSearchUser>[];
  int _offset = 0;
  bool _busy = false, _more = true;
  String? _error;
  bool get current =>
      mounted && identical(repository, ref.read(neteaseUserRepositoryProvider));
  @override
  void initState() {
    super.initState();
    unawaited(Future<void>.microtask(_load));
  }

  Future<void> _load() async {
    if (_busy || !_more || !current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final page = await repository.connections(
        widget.user.id,
        followers: widget.followers,
        offset: _offset,
      );
      if (!current) return;
      setState(() {
        final ids = _users.map((v) => v.id).toSet();
        _users.addAll(page.items.where((v) => ids.add(v.id)));
        _offset += page.consumed;
        _more = page.more;
      });
    } catch (_) {
      if (current) setState(() => _error = '暂时无法加载，点此重试');
    } finally {
      if (current) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(neteaseUserRepositoryProvider);
    return PlatformPageFrame(
      title: widget.followers ? '粉丝' : '关注',
      child: !current
          ? const Center(child: Text('账号已变化，请返回后重新打开'))
          : NotificationListener<ScrollNotification>(
              onNotification: (event) {
                if (event.metrics.extentAfter < 240 && _error == null) {
                  unawaited(_load());
                }
                return false;
              },
              child: ListView.builder(
                padding: BetaContentInsets.musicPaddingOf(
                  context,
                  EdgeInsets.only(top: 8, bottom: 180),
                ),
                itemCount: _users.length + 1,
                itemBuilder: (context, index) {
                  if (index < _users.length) {
                    return NeteaseSearchUserRow(user: _users[index]);
                  }
                  if (_busy) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: ArtworkPendingContent(
                        child: Center(child: BetaActivityIndicator()),
                      ),
                    );
                  }
                  if (_error != null) {
                    return TextButton(onPressed: _load, child: Text(_error!));
                  }
                  if (_more) {
                    return Center(
                      child: BetaGlassButton(
                        onPressed: _load,
                        child: const Text('加载更多用户'),
                      ),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(_users.isEmpty ? '暂无可查看的用户' : '已显示全部用户'),
                    ),
                  );
                },
              ),
            ),
    );
  }
}
