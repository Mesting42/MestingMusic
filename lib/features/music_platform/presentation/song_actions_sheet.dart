import '../../themes/beta_appearance.dart';
import '../../library/presentation/song_favorite_count_badge.dart';
import '../qishui/qishui_song_actions.dart';
import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../player/sharing/song_share_sheet.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../library/favorite_pins_provider.dart';
import '../../library/library_providers.dart';
import '../../library/presentation/library_access.dart';
import '../../library/presentation/favorite_toggle_button.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../playlists/presentation/add_to_playlist_sheet.dart';
import '../data/platform_category_search.dart';
import '../data/song_menu_details.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import '../netease/fallback/netease_source_picker.dart';
import '../netease/netease_creator_link.dart';
import 'platform_catalog_detail_page.dart';
import 'platform_comments_page.dart';
import '../../audiobooks/audiobook_models.dart';
import 'platform_feedback.dart';
import '../../themes/music_typography.dart';

class SongMenuExtraAction {
  const SongMenuExtraAction(
    this.label,
    this.icon,
    this.perform, {
    this.destructive = false,
  });
  final String label;
  final IconData icon;
  final Future<void> Function() perform;
  final bool destructive;
}

class SongActionsButton extends ConsumerWidget {
  const SongActionsButton({
    required this.track,
    this.favorites = false,
    this.enabled = true,
    this.playable = true,
    this.inQueue = false,
    this.extras = const [],
    this.onPressed,
    super.key,
  });
  final Track track;
  final bool favorites, enabled, playable, inQueue;
  final List<SongMenuExtraAction> extras;

  /// Deferred rows resolve their catalogue track before opening the shared sheet.
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final desktop = isWindowsDesktop;
    final netease =
        enabled &&
        !desktop &&
        (track.source == TrackSource.netease ||
            ref.watch(
                  platformAccountProvider.select((s) => s.value?.platform),
                ) ==
                MusicPlatform.netease);
    return IconButton(
      key: ValueKey('song-actions-${track.id}'),
      tooltip: '歌曲操作',
      onPressed: enabled
          ? onPressed ??
                () => showSongActions(
                  context,
                  ref,
                  track,
                  favorites: favorites,
                  playable: playable,
                  inQueue: inQueue,
                  extras: extras,
                )
          : null,
      style: desktop
          ? IconButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size.square(32),
              fixedSize: const Size.square(32),
              maximumSize: const Size.square(32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: Colors.transparent,
              overlayColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? BorderSide(color: Theme.of(context).colorScheme.outline)
                    : BorderSide.none,
              ),
            )
          : null,
      icon: Icon(
        desktop ? CupertinoIcons.ellipsis : Icons.more_vert_rounded,
        size: desktop ? 17 : 23,
        color: netease ? BetaAppearance.neteaseMenuDots : null,
      ),
    );
  }
}

/// Return an intent from the sheet and perform it through the original audio,
/// library and download owners. Never keep a row WidgetRef alive in a new route.
Future<void> showSongActions(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  bool favorites = false,
  bool playable = true,
  bool inQueue = false,
  List<SongMenuExtraAction> extras = const [],
  Future<Track> Function()? prepareForQueue,
}) async {
  if (track.source == TrackSource.qishui) {
    return showQishuiSongActions(
      context,
      ref,
      track,
      extras: extras.map((e) => (e.label, e.icon, e.perform)).toList(),
    );
  }
  final account = ref.read(platformAccountProvider).value;
  final owner = ref.read(activeLibraryOwnerProvider);
  final library = ref.read(libraryRepositoryProvider);
  bool current() =>
      context.mounted &&
      ref.read(activeLibraryOwnerProvider) == owner &&
      identical(ref.read(libraryRepositoryProvider), library) &&
      identical(ref.read(platformAccountProvider).value, account);
  final matching =
      account == null ||
      track.source == TrackSource.local ||
      track.source.name == account.platform.name;
  final remote =
      track.source == TrackSource.netease || track.source == TrackSource.kugou;
  final api = ref.read(musicPlatformApiProvider);
  final music = track.source == TrackSource.netease && matching
      ? ref.read(neteaseMusicRepositoryProvider)
      : null;
  final repository = SongMenuDetailsRepository(
    netease: (path, query) {
      if (!current() || music == null) throw StateError('账号已变化，请重新打开菜单');
      return music.call(path, query);
    },
    kugou: (path, query) {
      if (!current()) throw StateError('账号已变化，请重新打开菜单');
      return api.get(
        path,
        query: query.map((k, v) => MapEntry(k, '$v')),
        expectedSession: account?.platform == MusicPlatform.kugou
            ? account
            : null,
      );
    },
  );
  ModalRoute<dynamic>? sheetRoute;
  final choice = await showLiquidGlassBottomSheet<Object>(
    context: context,
    useRootNavigator: true,
    // SongActionsPanel supplies its own close button in every layout.
    desktopCloseButton: false,
    desktopQueueMotion: inQueue,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    showDecorativeGlow: false,
    builder: (sheet) {
      sheetRoute = ModalRoute.of(sheet);
      return SongActionsPanel(
        track: track,
        favorites: favorites,
        playable: playable,
        libraryAvailable:
            account == null || track.source.name == account.platform.name,
        platformAvailable: remote && matching,
        extras: extras,
        loadDetails: remote && matching ? () => repository.load(track) : null,
        reloadDetails: remote && matching
            ? (previous, part) =>
                  repository.load(track, previous: previous, only: part)
            : null,
        onSelect: (value) => Navigator.pop(sheet, value),
      );
    },
  );
  // ModalRoute.popped resolves when pop starts. Waiting for completed avoids a
  // second sheet/page competing with the outgoing glass layer's reverse path.
  await sheetRoute?.completed;
  if (choice == null || !context.mounted) return;
  if (!current()) {
    showPlatformFailure(context, StateError('账号已变化，请重新打开歌曲菜单'));
    return;
  }
  try {
    if (choice is SongMenuExtraAction) {
      await choice.perform();
      return;
    }
    if (choice is _SongInfoIntent) {
      await _openSongInfo(context, track, choice, current);
      return;
    }
    switch (choice) {
      case 'next':
        final prepared = prepareForQueue == null
            ? track
            : await prepareForQueue();
        if (!current()) return;
        final moved = await ref
            .read(audioHandlerProvider)
            .playNextInQueue(prepared);
        if (context.mounted && current()) {
          showMusicNotice(
            context,
            icon: CupertinoIcons.text_badge_plus,
            title: moved ? '已设为下一首播放' : '这首歌正在播放',
            message: '',
          );
        }
      case 'pin':
        if (!ref.read(favoriteTrackIdsProvider).contains(track.id)) {
          throw StateError('歌曲已不在当前账号的喜欢列表中');
        }
        final pins = ref.read(favoritePinsProvider);
        final pinned = pins.contains(owner, track.id);
        await pins.toggle(owner, track);
        if (context.mounted && current()) {
          showMusicNotice(
            context,
            icon: CupertinoIcons.pin,
            title: pinned ? '已取消置顶' : '已置顶',
            message: '',
          );
        }
      case 'favorite':
        if (await ensureLibraryAccess(
              context,
              ref,
              reason: '登录后管理喜欢的歌曲',
              redirect: '/music',
            ) &&
            context.mounted &&
            current()) {
          final was = ref.read(favoriteTrackIdsProvider).contains(track.id);
          final next = await ref
              .read(favoriteMutationsProvider)
              .toggle(track, wasFavorite: was);
          if (context.mounted && current() && next != null) {
            showMusicNotice(
              context,
              icon: next ? Icons.favorite_rounded : Icons.heart_broken_outlined,
              title: was ? '已取消喜欢' : '已添加到喜欢',
              message: '',
              iconColor: favoriteFeedbackColor(context),
            );
          }
        }
      case 'playlist':
        await showAddToPlaylistSheet(context, ref, track);
      case 'download':
        await enqueueAudioDownload(context, ref, track);
      case 'comments':
        if (await ensureLibraryAccess(
              context,
              ref,
              reason: '登录对应音乐平台查看评论',
              redirect: '/music',
            ) &&
            context.mounted &&
            current()) {
          await openPlatformSongComments(context, ref, track);
        }
      case 'share':
        await showSongShareSheet(context, track);
      case 'source':
        await showNeteaseTrackSources(context, ref, track);
    }
  } catch (error) {
    if (context.mounted) showPlatformFailure(context, error);
  }
}

/// Kept independently injectable for host render/interaction tests. Metadata
/// failure leaves the real song operations usable and exposes a local retry.
class SongActionsPanel extends ConsumerStatefulWidget {
  const SongActionsPanel({
    required this.track,
    required this.onSelect,
    this.favorites = false,
    this.playable = true,
    this.libraryAvailable = true,
    this.platformAvailable = true,
    this.extras = const [],
    this.loadDetails,
    this.reloadDetails,
    super.key,
  });
  final Track track;
  final ValueChanged<Object> onSelect;
  final bool favorites, playable, libraryAvailable, platformAvailable;
  final List<SongMenuExtraAction> extras;
  final Future<SongMenuDetails> Function()? loadDetails;
  final Future<SongMenuDetails> Function(SongMenuDetails, SongDetailsSection)?
  reloadDetails;
  @override
  ConsumerState<SongActionsPanel> createState() => _SongActionsPanelState();
}

class _SongActionsPanelState extends ConsumerState<SongActionsPanel> {
  late Future<SongMenuDetails> _details = _load();
  Future<SongMenuDetails> _load() =>
      widget.loadDetails?.call() ??
      Future.value(SongMenuDetails.local(widget.track));
  void _retry(SongMenuDetails data, SongDetailsSection section) => setState(() {
    // FutureBuilder 保留上一个已取得的值，只更新失败部分的结果。
    _details = widget.reloadDetails?.call(data, section) ?? _load();
  });
  Widget _action(
    String label,
    IconData icon,
    Object intent, {
    Color? color,
    bool? heartFavorite,
  }) => ListTile(
    key: intent is String ? ValueKey('song-menu-$intent') : null,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
    minVerticalPadding: 9,
    leading: intent == 'favorite'
        ? SongFavoriteCountBadge(
            track: widget.track,
            color: color,
            inline: true,
            heartFavorite: heartFavorite,
            child: Icon(icon, size: 25, color: color),
          )
        : Icon(icon, size: 25, color: color),
    title: Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: MusicTypography.calloutSize, color: color),
    ),
    onTap: () => widget.onSelect(intent),
  );

  Widget _group(BuildContext context, List<Widget> rows) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Material(
        color: scheme.onSurface.withValues(alpha: .055),
        child: Column(
          children: [
            for (var index = 0; index < rows.length; index++) ...[
              if (index != 0)
                const Divider(height: 1, indent: 54, endIndent: 14),
              rows[index],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final owner = ref.watch(activeLibraryOwnerProvider);
    final pins = ref.watch(favoritePinsProvider);
    final favorite = ref.watch(favoriteTrackIdsProvider).contains(track.id);
    final netease = track.source == TrackSource.netease;
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      key: ValueKey('song-actions-panel-${track.source.name}'),
      height: MediaQuery.sizeOf(context).height * .78,
      child: Material(
        color: Colors.transparent,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 8, 16),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(netease ? 6 : 10),
                      child: TrackArtwork(track: track, width: 50, height: 50),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '歌曲：${track.title}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: MusicTypography.bodySize,
                              fontWeight: MusicTypography.titleWeight,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: MusicTypography.footnoteSize,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Tooltip(
                      message: '关闭歌曲菜单',
                      excludeFromSemantics: true,
                      child: BetaGlassButton(
                        label: '关闭歌曲菜单',
                        height: 40,
                        width: 40,
                        horizontalPadding: 0,
                        onPressed: () => Navigator.maybePop(context),
                        child: const Icon(CupertinoIcons.xmark, size: 17),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  children: [
                    _group(context, [
                      if (widget.favorites && favorite)
                        _action(
                          pins.contains(owner, track.id) ? '取消置顶' : '置顶',
                          CupertinoIcons.pin,
                          'pin',
                        ),
                      if (widget.playable)
                        _action(
                          '下一首播放',
                          CupertinoIcons.text_badge_plus,
                          'next',
                        ),
                      if (widget.libraryAvailable) ...[
                        _action(
                          favorite ? '取消喜欢' : '喜欢',
                          favorite
                              ? CupertinoIcons.heart_fill
                              : CupertinoIcons.heart,
                          'favorite',
                          color: favorite
                              ? favoriteFeedbackColor(context)
                              : null,
                          heartFavorite: favorite,
                        ),
                        _action(
                          netease ? '收藏到歌单' : '加入歌单',
                          CupertinoIcons.add_circled,
                          'playlist',
                        ),
                      ],
                      if (track.isRemote)
                        _action(
                          '下载',
                          CupertinoIcons.arrow_down_to_line,
                          'download',
                        ),
                      if (widget.platformAvailable)
                        _action(
                          bookIdentity(track) != null ? '听书评论' : '评论',
                          Icons.chat_bubble_outline,
                          'comments',
                        ),
                      _action('分享', CupertinoIcons.share, 'share'),
                    ]),
                    const SizedBox(height: 12),
                    FutureBuilder<SongMenuDetails>(
                      future: _details,
                      builder: (context, result) {
                        final data =
                            result.data ?? SongMenuDetails.local(track);
                        final rows = <Widget>[
                          if (data.artists.isNotEmpty)
                            _action(
                              '歌手：${data.artists.map((p) => p.name).join(' / ')}',
                              CupertinoIcons.person,
                              _SongInfoIntent('artist', data),
                            ),
                          if (data.creators.isNotEmpty)
                            _action(
                              '创作者：${data.creators.map((p) => p.name).join(' / ')}',
                              CupertinoIcons.person_2,
                              _SongInfoIntent('creators', data),
                            ),
                          if (data.album.isNotEmpty)
                            _action(
                              '专辑：${data.album}',
                              CupertinoIcons.square_stack,
                              _SongInfoIntent('album', data),
                            ),
                          if (result.connectionState != ConnectionState.done)
                            const Padding(
                              padding: EdgeInsets.all(16),
                              child: BetaActivityIndicator(),
                            ),
                          if (result.hasError)
                            TextButton.icon(
                              onPressed: () => setState(() {
                                _details = _load();
                              }),
                              icon: const Icon(CupertinoIcons.arrow_clockwise),
                              label: const Text('歌手、专辑资料读取失败，重试'),
                            ),
                          for (final section in data.failed)
                            TextButton.icon(
                              onPressed:
                                  result.connectionState == ConnectionState.done
                                  ? () => _retry(data, section)
                                  : null,
                              icon: const Icon(CupertinoIcons.arrow_clockwise),
                              label: Text('${section.label}读取失败，重试'),
                            ),
                        ];
                        return rows.isEmpty
                            ? const SizedBox.shrink()
                            : _group(context, rows);
                      },
                    ),
                    if (track.source == TrackSource.netease &&
                            !track.hasLocalAudio &&
                            widget.platformAvailable ||
                        widget.extras.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _group(context, [
                        if (track.source == TrackSource.netease &&
                            !track.hasLocalAudio &&
                            widget.platformAvailable)
                          _action(
                            '选择音乐来源',
                            CupertinoIcons.antenna_radiowaves_left_right,
                            'source',
                          ),
                        for (final extra in widget.extras)
                          _action(
                            extra.label,
                            extra.icon,
                            extra,
                            color: extra.destructive ? scheme.error : null,
                          ),
                      ]),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SongInfoIntent {
  const _SongInfoIntent(this.kind, this.details);
  final String kind;
  final SongMenuDetails details;
}

Future<void> _openSongInfo(
  BuildContext context,
  Track track,
  _SongInfoIntent intent,
  bool Function() current,
) async {
  final details = intent.details;
  final officialCreator = intent.kind == 'creators'
      ? details.creators
            .where((person) => person.officialCreatorSongId.isNotEmpty)
            .firstOrNull
      : null;
  Future<void> open(PlatformSearchKind kind, String id, String title) async {
    if (!context.mounted || !current()) return;
    await Navigator.of(context, rootNavigator: true).push(
      MestingPageRoute<void>(
        builder: (_) => PlatformCatalogDetailPage(
          hit: PlatformSearchHit(
            kind: kind,
            id: id,
            title: title,
            cover: details.cover,
          ),
        ),
      ),
    );
  }

  if (intent.kind == 'album' && details.albumId.isNotEmpty) {
    await open(PlatformSearchKind.albums, details.albumId, details.album);
    return;
  }
  if (intent.kind == 'artist' &&
      details.artists.length == 1 &&
      details.artists.first.id.isNotEmpty) {
    await open(
      PlatformSearchKind.artists,
      details.artists.first.id,
      details.artists.first.name,
    );
    return;
  }
  ModalRoute<dynamic>? infoRoute;
  final selected = await showLiquidGlassBottomSheet<SongMenuPerson>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) {
      infoRoute = ModalRoute.of(sheet);
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * .65,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                intent.kind == 'creators'
                    ? '创作者'
                    : intent.kind == 'artist'
                    ? '歌手'
                    : '专辑',
                style: const TextStyle(
                  fontSize: MusicTypography.sectionTitleSize,
                  fontWeight: MusicTypography.titleWeight,
                ),
              ),
              const SizedBox(height: 16),
              if (intent.kind == 'album') Text(details.album),
              for (final person
                  in intent.kind == 'creators'
                      ? details.creators
                      : intent.kind == 'artist'
                      ? details.artists
                      : const <SongMenuPerson>[])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(person.name),
                  subtitle: person.role.isEmpty ? null : Text(person.role),
                  trailing: intent.kind == 'artist' && person.id.isNotEmpty
                      ? const Icon(CupertinoIcons.chevron_right, size: 18)
                      : null,
                  onTap: intent.kind == 'artist' && person.id.isNotEmpty
                      ? () => Navigator.pop(sheet, person)
                      : null,
                ),
              if (officialCreator != null) ...[
                const SizedBox(height: 12),
                BetaGlassButton(
                  onPressed: () async {
                    if (!current()) return;
                    final opened = await openNeteaseCreatorPage(
                      officialCreator.officialCreatorSongId,
                    );
                    if (!opened && sheet.mounted) {
                      showMusicNotice(
                        sheet,
                        icon: CupertinoIcons.info_circle,
                        title: '请在网易云音乐查看完整署名',
                        message: '',
                      );
                    }
                  },
                  child: const Text('在网易云音乐查看完整署名'),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
  await infoRoute?.completed;
  if (selected != null && context.mounted) {
    await open(PlatformSearchKind.artists, selected.id, selected.name);
  }
}
