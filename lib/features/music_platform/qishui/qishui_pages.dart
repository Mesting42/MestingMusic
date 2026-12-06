import '../../../shared/widgets/beta_popup_menu_button.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import '../../../app/windows/desktop_profile_layout.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../experience/presentation/music_library_page.dart';
import '../../themes/theme_pack/bikini_heading.dart';
import '../../themes/theme_pack/bikini_scene.dart';
import 'qishui_lyrics_page.dart';
import 'qishui_lyrics_back_scope.dart';
import '../../themes/music_typography.dart';
import 'dart:async';
import 'qishui_playlist_grid.dart';
import 'qishui_desktop_playlist_rail.dart';
import 'qishui_desktop_sections.dart';
import '../../auth/beta_account_choice.dart';
import 'qishui_login_page.dart';
import 'qishui_now_playing.dart';
import 'qishui_player_navigation.dart';
import 'qishui_feed_mode_menu.dart';
import 'qishui_mine_widgets.dart';
import 'qishui_mine_downloads.dart';
import 'qishui_account_page.dart';
import 'qishui_playlist_page.dart';
import 'qishui_playlist_dialogs.dart';
import '../presentation/platform_display_snapshots.dart';
import '../presentation/platform_home_visit.dart';
import 'qishui_effects_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/cache/browse_response_cache.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_entrance_readiness.dart';
import '../../../shared/widgets/beta_root_tab_viewport.dart';
import '../../../shared/widgets/music_activity_indicator.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../music_platform_providers.dart';
import '../presentation/platform_login_options_page.dart';
import 'qishui_models.dart';
import 'qishui_providers.dart';
import '../guest_platform.dart';
import '../guest_catalogue.dart';
import '../domain/platform_session.dart';
import '../presentation/guest_music_pages.dart';
import 'qishui_repository.dart';
import 'qishui_history_providers.dart';
import 'qishui_browse_providers.dart';
import 'qishui_discovery_sections.dart';
import 'qishui_welfare_page.dart';
import 'qishui_search_page.dart';
import 'qishui_social_models.dart';
import 'qishui_social_providers.dart';
import 'qishui_social_pages.dart';
import 'qishui_listening_providers.dart';
import 'qishui_listening_page.dart';
import 'qishui_track_widgets.dart';

// Keep historical imports source-compatible after separating catalog pages.
export 'qishui_search_page.dart';
export 'qishui_track_widgets.dart';

enum QishuiRoot { discover, music, mine }

/// Keep the existing four retained Navigator branches (and their historical
/// indices) stable. Soda maps its mobile destinations onto 0/1/3. The Windows library
/// keeps its own existing route and account boundary.
class QishuiRootSwitch extends ConsumerStatefulWidget {
  const QishuiRootSwitch({
    required this.root,
    required this.child,
    this.library = false,
    super.key,
  });
  final QishuiRoot root;
  final Widget child;
  final bool library;

  @override
  ConsumerState<QishuiRootSwitch> createState() => _QishuiRootSwitchState();
}

class _QishuiRootSwitchState extends ConsumerState<QishuiRootSwitch> {
  (PlatformDisplayOwner, int, QishuiRoot, MusicPlatform?)? _mountedVisit;

  @override
  Widget build(BuildContext context) {
    final root = widget.root;
    // The real, opaque selector remains above this root until preparation and
    // the destination's first frame finish. Do not mount the next catalog once
    // for credential publication and a second time for its final visit key.
    Widget covered() =>
        ColoredBox(color: Theme.of(context).colorScheme.surface);
    if (ref.watch(platformPresentationSwitchProvider)) {
      _mountedVisit = null;
      return covered();
    }
    final account = ref.watch(platformAccountProvider);
    final visit = ref.watch(platformHomeVisitProvider);
    final guest = ref.watch(activeGuestPlatformProvider);
    final identity = (platformDisplayOwner(account.value), visit, root, guest);
    if (_mountedVisit != identity && !BetaTabVisibility.selectedOf(context)) {
      // Navigation retains the branch, but its next owner's page has never
      // been visited. Mounting all previously visited roots here competes
      // with the destination's first visible frame and starts hidden reads.
      return covered();
    }
    _mountedVisit = identity;
    Widget surface(Widget child) => PlatformRootSurface(
      key: ValueKey(identity),
      home: root == QishuiRoot.discover,
      child: child,
    );
    if (guest != null) {
      return surface(
        guest == MusicPlatform.qishui && root != QishuiRoot.mine
            ? QishuiRootPage(root, guest: true)
            : widget.child,
      );
    }
    if (ref.watch(usesQishuiProvider)) {
      return surface(
        isWindowsDesktop && widget.library
            ? widget.child
            : QishuiRootPage(root),
      );
    }
    if (ref.watch(betaAccountChoiceProvider) != BetaAccountChoice.qishui) {
      return surface(widget.child);
    }
    // A pending/broken Soda restore must not mount legacy providers, flash
    // another platform's catalog or silently create a guest Kugou transport.
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (account.isLoading) ...[
                  const MusicActivityIndicator(),
                  const SizedBox(height: 20),
                  const Text('正在恢复汽水账号'),
                ] else ...[
                  Text(account.hasError ? '汽水登录资料未能恢复，原有资料已保留。' : '请登录汽水账号'),
                  const SizedBox(height: 20),
                  if (account.hasError)
                    BetaGlassButton(
                      onPressed: () => ref.invalidate(platformAccountProvider),
                      child: const Text('重试恢复'),
                    ),
                  const SizedBox(height: 12),
                  BetaGlassButton(
                    onPressed: () => Navigator.of(context).push(
                      betaContentRoute<bool>(
                        const QishuiLoginPage(),
                        desktopFullBleed: true,
                      ),
                    ),
                    child: const Text('汽水音乐扫码登录'),
                  ),
                  const SizedBox(height: 12),
                  BetaGlassButton(
                    onPressed: () => openMusicPlatformSwitch(context),
                    child: const Text('切换音乐平台'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Each owner/credential gets a fresh page state. Pages never mount the old
/// two-platform providers or retain a previous user's recommendations.
class QishuiRootPage extends ConsumerWidget {
  const QishuiRootPage(this.root, {this.guest = false, super.key});
  final QishuiRoot root;
  final bool guest;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(platformAccountProvider).value;
    return _QishuiContent(
      root: root,
      guest: guest,
      key: ValueKey(
        'qishui:${account?.ownerId}:${account?.token}:${root.name}',
      ),
    );
  }
}

class _QishuiContent extends ConsumerStatefulWidget {
  const _QishuiContent({required this.root, required this.guest, super.key});
  final QishuiRoot root;
  final bool guest;
  @override
  ConsumerState<_QishuiContent> createState() => _QishuiContentState();
}

class _QishuiContentState extends ConsumerState<_QishuiContent> {
  final _abort = Completer<void>();
  late final QishuiRepository _music = ref.read(
    widget.guest ? guestQishuiRepositoryProvider : qishuiRepositoryProvider,
  );
  FutureProvider<Object> get _browseProvider => widget.guest
      ? guestQishuiBrowseProvider(_browsePage)
      : qishuiBrowseProvider(_browsePage);
  late Future<Object> _content = _load();
  Object? _lastContent;
  late final _displayOwner = platformDisplayOwner(
    ref.read(platformAccountProvider).value,
    guest: widget.guest ? MusicPlatform.qishui : null,
  );
  late final _snapshots = ref.read(platformDisplaySnapshotsProvider);
  Object? _homeCandidate;
  int _homeGeneration = 0;

  Iterable<String> _homeCovers(Object value) => value is List<QishuiPlaylist>
      ? value.map((v) => v.cover)
      : value is List<Track>
      ? value.map((v) => v.coverAsset)
      : const <String>[];

  void _rememberHome(Object value) => _snapshots.remember(
    _displayOwner,
    'qishui-home',
    value,
    _homeCovers(value),
  );

  Object? _homeValue(Object? incoming) {
    if (incoming == null) return _lastContent;
    if (_lastContent == null) {
      _lastContent = incoming;
      _rememberHome(incoming);
    } else if (!identical(_lastContent, incoming) &&
        !identical(_homeCandidate, incoming) &&
        TickerMode.valuesOf(context).enabled &&
        BetaEntranceReadiness.of(context) &&
        BetaTabVisibility.settledOf(context)) {
      _homeCandidate = incoming;
      unawaited(_prepareHome(incoming, ++_homeGeneration));
    }
    return _lastContent;
  }

  Future<void> _prepareHome(Object incoming, int generation) async {
    bool ready;
    try {
      ready = await _snapshots.prepareReplacement(
        _homeCovers(_lastContent!),
        _homeCovers(incoming),
      );
    } on Object {
      ready = false;
    }
    if (!mounted ||
        !_music.current ||
        generation != _homeGeneration ||
        !ready) {
      return;
    }
    _rememberHome(incoming);
    setState(() => _lastContent = incoming);
  }

  @override
  void initState() {
    super.initState();
    if (widget.root == QishuiRoot.discover) {
      _lastContent = _snapshots.read<Object>(_displayOwner, 'qishui-home');
      _snapshots.seedArtwork(_displayOwner, 'qishui-home');
    }
  }

  QishuiMineTab _mineTab = QishuiMineTab.playlists;
  late Future<Object> _profile = ref.read(
    qishuiBrowseProvider('profile').future,
  );
  List<QishuiPlaylist> _mineLists = const [];
  String get _browsePage => switch (widget.root) {
    QishuiRoot.discover => 'discover',
    QishuiRoot.music => 'music',
    QishuiRoot.mine =>
      _mineTab == QishuiMineTab.history ? 'history' : 'playlists',
  };
  Future<Object> _load() =>
      _mineTab == QishuiMineTab.downloads && widget.root == QishuiRoot.mine
      ? Future.value(_mineLists)
      : ref.read(_browseProvider.future);
  @override
  void dispose() {
    _homeGeneration++;
    if (!_abort.isCompleted) _abort.complete();
    super.dispose();
  }

  Future<void> _refresh() async {
    final scope = _music.api.browseScope;
    if (scope != null) _music.api.browseCache.revalidateScope(scope);
    ref.invalidate(_browseProvider);
    if (isWindowsDesktop && widget.root == QishuiRoot.discover) {
      refreshQishuiDiscoverySections(ref, widget.guest);
    }
    if (widget.root == QishuiRoot.mine) {
      ref.invalidate(qishuiBrowseProvider('profile'));
      if (isWindowsDesktop) ref.invalidate(qishuiBrowseProvider('history'));
      ref.invalidate(qishuiSocialStatsProvider);
      ref.invalidate(qishuiOfficialListeningProvider);
    }
    final next = _load();
    setState(() {
      _content = next;
      if (widget.root == QishuiRoot.mine) {
        _profile = ref.read(qishuiBrowseProvider('profile').future);
      }
    });
    try {
      await next;
    } on Object {
      /* FutureBuilder owns the visible error. */
    }
  }

  Widget _dataSliver(Object value) {
    if (value is List<Track>) {
      if (isWindowsDesktop && widget.root == QishuiRoot.music) {
        return SliverToBoxAdapter(child: _desktopMusicRecommendations(value));
      }
      if (value.isEmpty) {
        return const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('汽水暂未返回歌曲，下拉重试。'),
          ),
        );
      }
      return SliverList.builder(
        itemCount: value.length,
        itemBuilder: (context, i) =>
            QishuiTrackTile(track: value[i], queue: value),
      );
    }
    final lists = value as List<QishuiPlaylist>;
    if (widget.root == QishuiRoot.mine) {
      _mineLists = lists;
      if (isWindowsDesktop && lists.isNotEmpty) {
        return QishuiPlaylistGrid(lists: lists, open: _openPlaylist);
      }
      return QishuiMinePlaylistList(playlists: lists, open: _openPlaylist);
    }
    if (lists.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('暂无歌单，下拉可重新读取。'),
        ),
      );
    }
    if (isWindowsDesktop && widget.root == QishuiRoot.discover) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              const QishuiDesktopHeading('推荐歌单'),
              QishuiDesktopPlaylistRail(playlists: lists, open: _openPlaylist),
            ],
          ),
        ),
      );
    }
    return QishuiPlaylistGrid(lists: lists, open: _openPlaylist);
  }

  Future<void> _openPlaylist(QishuiPlaylist list) async {
    await Navigator.of(context).push(
      betaContentRoute<void>(
        widget.guest
            ? GuestCollectionPage(
                platform: MusicPlatform.qishui,
                collection: GuestCollection(
                  list.name,
                  () async => (await _music.playlistPage(list.id)).items,
                ),
              )
            : QishuiPlaylistPage(
                playlist: list,
                owned:
                    list.kind == 1 ||
                    list.ownerId == _music.api.session?.userId,
                navigationIndex: widget.root == QishuiRoot.mine ? 3 : 0,
              ),
      ),
    );
    if (mounted && _music.current && widget.root == QishuiRoot.mine) {
      await _refresh();
    }
  }

  void _selectMode(QishuiFeedMode selected) {
    if (!_music.current) return;
    ref.read(qishuiModeProvider.notifier).select(selected);
    final next = _load();
    setState(() {
      _content = next;
    });
  }

  void _selectMineTab(QishuiMineTab tab) {
    if (_mineTab == tab) return;
    setState(() {
      _mineTab = tab;
      _lastContent = null;
      _content = _load();
    });
  }

  void _open(Widget page) =>
      Navigator.of(context).push(betaContentRoute<void>(page));

  Future<void> _openAccountDetail(Widget page) async {
    await Navigator.of(context).push(betaContentRoute<void>(page));
    if (mounted && _music.current) await _refresh();
  }

  Widget _mineHeader() => FutureBuilder<Object>(
    future: _profile,
    builder: (context, profile) {
      final account = ref.watch(platformAccountProvider).value;
      final profileState = ref.watch(qishuiBrowseProvider('profile'));
      // Dependency reloads can retain an older owner's AsyncData internally.
      // This page has a fresh owner key; do not unwrap that previous payload.
      final cachedProfile = profileState.isReloading
          ? null
          : profileState.value;
      final profileError = profileState.isReloading ? null : profileState.error;
      final social = ref.watch(qishuiSocialStatsProvider);
      final counts = social.isReloading ? null : social.value;
      final listening = ref.watch(qishuiOfficialListeningProvider);
      final duration = listening.isReloading ? null : listening.value;
      final user = qishuiProfileUser(cachedProfile ?? profile.data);
      final name = '${user['nickname'] ?? account?.nickname ?? ''}';
      final alternatives = isWindowsDesktop
          ? ref.watch(qishuiAvatarUrlsProvider)
          : qishuiAvatarUrls(user, account?.avatarUrl ?? '');
      final picture = alternatives.firstOrNull ?? '';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FutureBuilder<Object>(
            future: isWindowsDesktop ? null : _content,
            builder: (context, content) => QishuiMineHeader(
              nickname: name,
              avatar: picture.isEmpty ? account?.avatarUrl ?? '' : picture,
              avatarOwner: account?.ownerId,
              avatarAlternatives: alternatives,
              recent: isWindowsDesktop
                  ? QishuiDesktopRecent(
                      onOpen: () => context.push('/music/library?view=recent'),
                    )
                  : null,
              avatarFallback: account?.avatarUrl ?? '',
              playlists: content.data is List<QishuiPlaylist>
                  ? content.data! as List<QishuiPlaylist>
                  : _mineLists,
              onAccount: () => _open(const QishuiAccountPage()),
              onMembership: () => _open(const QishuiWelfarePage()),
              onEffects: () => _open(const QishuiEffectsPage()),
              onSwitchPlatform: () => openMusicPlatformSwitch(context),
              onSettings: () => context.push('/music/settings'),
              following: counts?.following,
              followers: counts?.followers,
              likes: counts?.likes,
              onRetrySocialStats: social.hasError && counts == null
                  ? () => ref.invalidate(qishuiSocialStatsProvider)
                  : null,
              listeningLabel: qishuiListeningLabel(duration?.totalSeconds),
              onFollowing: () => _openAccountDetail(
                const QishuiFollowListPage(
                  kind: QishuiFollowListKind.following,
                ),
              ),
              onFollowers: () => _openAccountDetail(
                const QishuiFollowListPage(
                  kind: QishuiFollowListKind.followers,
                ),
              ),
              onLikes: () => _openAccountDetail(const QishuiLikesPage()),
              onListening: () =>
                  _openAccountDetail(const QishuiListeningPage()),
            ),
          ),
          if (profileError != null &&
              profileError is! BrowseSnapshotUnavailable)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: TextButton(
                onPressed: () {
                  ref.invalidate(qishuiBrowseProvider('profile'));
                  final next = ref.read(qishuiBrowseProvider('profile').future);
                  setState(() {
                    _profile = next;
                  });
                },
                child: const Text('资料暂未更新，点击重试'),
              ),
            ),
        ],
      );
    },
  );
  Widget _rootHeading(BuildContext context, String title, bool themed) {
    final mine = widget.root == QishuiRoot.mine;
    final discover = widget.root == QishuiRoot.discover;
    final desktopModes =
        isWindowsDesktop && !widget.guest && widget.root == QishuiRoot.music
        ? ref.watch(qishuiDesktopModesProvider(false))
        : null;
    final heading = Padding(
      padding: EdgeInsets.fromLTRB(24, themed ? 8 : 24, 24, themed ? 8 : 20),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                    fontWeight: MusicTypography.titleWeight,
                  ),
                ),
                if (widget.root == QishuiRoot.music) ...[
                  const SizedBox(width: 14),
                  Flexible(
                    child: widget.guest
                        ? Semantics(
                            label: '听歌模式',
                            child: const BetaGlassButton(
                              height: 46,
                              onPressed: null,
                              child: Text('请先登录'),
                            ),
                          )
                        : QishuiFeedModeMenu(
                            readyOptions: desktopModes?.isReloading == false
                                ? desktopModes?.value
                                : null,
                            load: isWindowsDesktop
                                ? () => ref.read(
                                    qishuiDesktopModesProvider(false).future,
                                  )
                                : _music.modes,
                            reload: isWindowsDesktop
                                ? () => ref.refresh(
                                    qishuiDesktopModesProvider(false).future,
                                  )
                                : null,
                            selected: ref.watch(qishuiModeProvider),
                            isCurrent: () => mounted && _music.current,
                            onSelected: _selectMode,
                          ),
                  ),
                ],
              ],
            ),
          ),
          if (widget.guest &&
              (!isWindowsDesktop || widget.root != QishuiRoot.discover))
            IconButton(
              tooltip: '切换音乐平台',
              onPressed: () => openMusicPlatformSwitch(context),
              icon: const Icon(Icons.swap_horiz_rounded),
            ),
          if (isWindowsDesktop && discover)
            IconButton(
              tooltip: '刷新发现',
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
            ),
          IconButton(
            tooltip: mine ? '设置' : '搜索汽水音乐',
            onPressed: mine
                ? () => context.push('/music/settings')
                : () {
                    final router = GoRouter.maybeOf(context);
                    if (isWindowsDesktop && router != null) {
                      router.push('/music/search');
                      return;
                    }
                    _open(
                      widget.guest
                          ? const GuestMusicSearchPage(
                              platform: MusicPlatform.qishui,
                            )
                          : const QishuiSearchPage(),
                    );
                  },
            icon: Icon(mine ? Icons.settings_outlined : Icons.search),
          ),
        ],
      ),
    );
    return themed
        ? BikiniHeading(
            scene: mine ? BikiniScene.profile : BikiniScene.discover,
            child: heading,
          )
        : heading;
  }

  Widget _browseSliver() =>
      widget.root == QishuiRoot.mine && _mineTab == QishuiMineTab.downloads
      ? const QishuiMineDownloads()
      : FutureBuilder<Object>(
          key: ValueKey('qishui-browse-$_browsePage'),
          future: _content,
          builder: (context, snapshot) {
            // Read the same hydrated provider used during startup.
            // Riverpod keeps its previous value while revalidating;
            // the completed FutureBuilder must not paint older data
            // over a newly published cache snapshot.
            final cached = ref.watch(_browseProvider);
            // Reloading a dependency (notifying a different identity)
            // retains AsyncData in Riverpod. The new keyed page may
            // only use its own Future/local snapshot until it finishes.
            // Same-owner cache invalidations are refreshes and continue
            // showing their existing content while work is pending.
            final currentValue = cached.isReloading ? null : cached.value;
            final incoming = currentValue ?? snapshot.data;
            final value = widget.root == QishuiRoot.discover
                ? _homeValue(incoming)
                : incoming ?? _lastContent;
            // The startup Future may have completed with a disk miss
            // before the same provider starts its normal live read.
            // Only the provider's current error is authoritative;
            // a restore-only miss is internal control flow, not a
            // server refusal or a persistent banner over fresh data.
            final error =
                cached.isReloading || cached.error is BrowseSnapshotUnavailable
                ? null
                : cached.error;
            if (value != null && widget.root != QishuiRoot.discover) {
              _lastContent = value;
            }
            if (value == null) {
              if (error != null) {
                return SliverToBoxAdapter(
                  child: QishuiError(
                    error: error,
                    retry: () => unawaited(_refresh()),
                  ),
                );
              }
              return SliverToBoxAdapter(
                child: MusicSkeletonLoading(
                  label: '正在加载汽水音乐',
                  onRetry: () => unawaited(_refresh()),
                  child: isWindowsDesktop && widget.root == QishuiRoot.discover
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: QishuiDesktopPlaylistRail(
                            playlists: const [],
                            open: _openPlaylist,
                            loading: true,
                          ),
                        )
                      : const MusicSkeletonRows(count: 5),
                ),
              );
            }
            final body = _dataSliver(value);
            if (error != null) {
              return SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: QishuiError(
                      error: error,
                      retry: () => unawaited(_refresh()),
                    ),
                  ),
                  body,
                ],
              );
            }
            return body;
          },
        );

  Widget _mineActions() => QishuiMinePlaylistToolbar(
    onCreate: () async {
      await showQishuiCreatePlaylist(context, ref);
      if (mounted && _music.current) await _refresh();
    },
    onImport: () async {
      await showQishuiImportPlaylist(context, ref);
      if (mounted && _music.current) await _refresh();
    },
  );

  Widget _desktopMine() => MusicRefreshIndicator(
    windowsOnly: true,
    onRefresh: _refresh,
    child: CustomScrollView(
      key: const PageStorageKey('qishui-mine'),
      slivers: [
        SliverToBoxAdapter(
          child: DesktopProfileHeading(
            actions: [
              DesktopProfileAction(
                icon: Icons.swap_horiz_rounded,
                label: '汽水音乐',
                onPressed: () => openMusicPlatformSwitch(context),
              ),
              const SizedBox(width: 9),
              BetaPopupMenuButton<String>(
                tooltip: '更多选项',
                desktopMenuWidth: 160,
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'settings', child: Text('设置')),
                ],
                onSelected: (_) => context.push('/music/settings'),
              ),
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _mineHeader(),
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerRight,
                  child: DesktopProfileAction(
                    icon: Icons.library_music_outlined,
                    label: '打开音乐库',
                    onPressed: () => context.go('/music/library'),
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: SizedBox(height: BetaContentInsets.musicBottomOf(context, 18)),
        ),
      ],
    ),
  );

  void _openDesktopTracks(
    String title,
    Future<List<Track>> Function(Future<void>?) load,
  ) {
    _open(
      widget.guest
          ? GuestCollectionPage(
              platform: MusicPlatform.qishui,
              collection: GuestCollection(title, () => load(null)),
            )
          : QishuiTrackPage(title: title, load: load),
    );
  }

  Widget _desktopMusicRecommendations(List<Track> tracks) {
    final mode = ref.watch(qishuiModeProvider);
    final title = mode == null ? '推荐歌曲' : '${mode.name}推荐';
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
      child: QishuiDesktopPair(
        firstFlex: 1,
        secondFlex: 1,
        first: const QishuiDesktopUpcoming(),
        second: QishuiDesktopCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              QishuiDesktopHeading(
                title,
                action: tracks.length > 3
                    ? TextButton(
                        onPressed: () =>
                            _openDesktopTracks(title, (_) async => tracks),
                        child: const Text('查看全部'),
                      )
                    : null,
              ),
              if (tracks.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('汽水暂未返回歌曲，下拉重试'),
                ),
              for (final track in tracks.take(3))
                QishuiTrackTile(track: track, compact: true),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (isWindowsDesktop && widget.root == QishuiRoot.mine) {
      return _desktopMine();
    }
    final title = switch (widget.root) {
      QishuiRoot.discover => '发现',
      QishuiRoot.music => '音乐',
      QishuiRoot.mine => '我的',
    };
    if (widget.root == QishuiRoot.music &&
        ref.watch(qishuiMusicLyricsProvider)) {
      return const QishuiLyricsBackScope(child: QishuiLyricsPage());
    }
    final themed =
        BikiniHeading.enabled(context) &&
        widget.root != QishuiRoot.music &&
        (!isWindowsDesktop || widget.root != QishuiRoot.discover);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        top: !themed,
        bottom: false,
        child: MusicRefreshIndicator(
          windowsOnly: true,
          onRefresh: _refresh,
          child: CustomScrollView(
            key: PageStorageKey('qishui-${widget.root.name}'),
            slivers: [
              if (widget.root != QishuiRoot.mine || themed)
                SliverToBoxAdapter(child: _rootHeading(context, title, themed)),
              if (widget.root == QishuiRoot.music) ...[
                const SliverToBoxAdapter(child: QishuiNowPlaying()),
              ],
              if (widget.root == QishuiRoot.mine) ...[
                SliverToBoxAdapter(child: _mineHeader()),
                SliverToBoxAdapter(
                  child: ListTile(
                    leading: const Icon(Icons.library_music_outlined),
                    title: const Text('音乐库'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      betaContentRoute<void>(
                        const Scaffold(body: MusicLibraryPage(showBack: true)),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: QishuiMineTabs(
                    selected: _mineTab,
                    onSelected: _selectMineTab,
                  ),
                ),
                if (_mineTab == QishuiMineTab.playlists)
                  SliverToBoxAdapter(child: _mineActions()),
                if (_mineTab == QishuiMineTab.history)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '历史播放',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 6),
                          Consumer(
                            builder: (context, ref, _) => Text(
                              ref.watch(qishuiHistoryStatusProvider).message,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              _browseSliver(),
              if (isWindowsDesktop && widget.root == QishuiRoot.music)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  sliver: SliverToBoxAdapter(
                    child: QishuiDesktopScenes(
                      guest: widget.guest,
                      open: _openDesktopTracks,
                    ),
                  ),
                ),
              if (isWindowsDesktop && widget.root == QishuiRoot.discover)
                SliverToBoxAdapter(
                  child: QishuiDiscoverySections(guest: widget.guest),
                ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: BetaContentInsets.musicBottomOf(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
