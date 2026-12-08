import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/persistence/app_preferences.dart';
import '../../features/experience/presentation/immersive_lyrics.dart';
import '../../features/music_platform/domain/platform_session.dart';
import '../../features/music_platform/qishui/qishui_browse_providers.dart';
import '../../features/music_platform/music_platform_providers.dart';
import '../../features/music_platform/platform_profile_provider.dart';
import '../../features/music_platform/presentation/platform_avatar.dart';
import '../../features/auth/presentation/beta_login_navigation.dart';
import '../../features/queue/presentation/queue_page.dart';
import '../../features/themes/desktop_music_typography.dart';
import '../../features/themes/music_theme_background.dart';
import '../../shared/widgets/beta_content_insets.dart';
import '../../shared/widgets/beta_glass_controls.dart';
import '../../shared/widgets/desktop_back_shortcuts.dart';
import 'desktop_glass.dart';
import 'desktop_window_chrome.dart';
import 'windows_playback_bar.dart';
import 'windows_playback_dock_material.dart';
import 'windows_qishui_colors.dart';
import 'windows_sidebar_preferences.dart';

enum _Inspector { lyrics, queue }

/// The Windows shell owns window layout and desktop navigation. The routed
/// pages, playback state and audio commands remain shared with stable Android.
class WindowsMusicShell extends ConsumerStatefulWidget {
  const WindowsMusicShell({
    required this.location,
    required this.child,
    super.key,
  });

  final String location;
  final Widget child;

  @override
  ConsumerState<WindowsMusicShell> createState() => _WindowsMusicShellState();
}

class _WindowsMusicShellState extends ConsumerState<WindowsMusicShell> {
  static const _inspectorKey = 'windows.desktop.inspector';
  double _sidebarWidth = 210;
  late _Inspector? _inspector = switch (ref
      .read(sharedPreferencesProvider)
      .getString(_inspectorKey)) {
    'lyrics' => _Inspector.lyrics,
    'queue' => _Inspector.queue,
    _ => null,
  };

  void _setInspector(_Inspector? panel) {
    setState(() => _inspector = panel);
    unawaited(
      ref
          .read(sharedPreferencesProvider)
          .setString(_inspectorKey, panel?.name ?? ''),
    );
  }

  void _toggleInspector(_Inspector panel) =>
      _setInspector(_inspector == panel ? null : panel);

  void _back() {
    final router = GoRouter.maybeOf(context);
    if (router?.canPop() == true) {
      unawaited(router!.routerDelegate.popRoute());
    } else if (Uri.parse(widget.location).path == '/music/settings') {
      router?.go('/profile');
    }
  }

  double _contentWidth(String path) {
    if (path.startsWith('/music/settings')) return 1040;
    if (path.startsWith('/legal')) return 880;
    if (path == '/profile' || path == '/music/search') return double.infinity;
    if (path.startsWith('/profile')) return 1170;
    if (path.startsWith('/music/playlists/') ||
        path.startsWith('/music/catalog/')) {
      return 1240;
    }
    return 1580;
  }

  @override
  Widget build(BuildContext context) {
    final uri = Uri.parse(widget.location);
    // The retained tab router moves query views such as favorites to a
    // secondary /view route. They use the same desktop layout and selection.
    const viewSuffix = '/view';
    final path = uri.path.endsWith(viewSuffix)
        ? uri.path.substring(0, uri.path.length - viewSuffix.length)
        : uri.path;
    if (path == '/player' ||
        path.startsWith('/social/chat/') ||
        path == '/profile/avatar' ||
        path == '/profile/background') {
      // Keep the established full-window media and sensitive flows.
      return widget.child;
    }

    final router = GoRouter.maybeOf(context);
    return DesktopBackShortcuts(
      onBack: _back,
      onEscape: () => _inspector == null ? _back() : _setInspector(null),
      onFind: router == null || path == '/music/search'
          ? null
          : () => router.push('/music/search'),
      child: MusicThemeBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final showBack =
                  path == '/music/settings' || router?.canPop() == true;
              final width = constraints.maxWidth;
              final compact = width < 900;
              final dockInspector = width >= 1050;
              final sidebarWidth = compact ? 74.0 : _sidebarWidth;
              final inspectorWidth = dockInspector
                  ? 326.0
                  : (width - sidebarWidth - 34).clamp(0.0, 326.0);
              final inspector = _inspectorPanel(context, inspectorWidth);
              final contentWidth = _contentWidth(path);
              const capsuleGutter = 10.0;
              const capsuleOverhang = 12.0;
              final captionClearance = DesktopWindowChrome.cornerBottomOf(
                context,
              );
              // These scroll views consume the published clearance. Leave
              // other routes' fixed bottom actions above the dock.
              final floatingDock =
                  const {
                    '/music',
                    '/music/recommend',
                    '/music/library',
                    '/music/local',
                    '/music/downloads',
                    '/music/search',
                    '/music/settings',
                    '/profile',
                  }.contains(path) ||
                  path.startsWith('/music/playlists/') ||
                  path.startsWith('/music/sidebar/') ||
                  path == '/music/settings/sidebar';
              final dockClearance =
                  WindowsPlaybackBar.heightOf(context) +
                  WindowsPlaybackBar.bottomMargin +
                  10;
              final dock = Padding(
                padding: const EdgeInsets.fromLTRB(
                  capsuleGutter,
                  0,
                  capsuleGutter,
                  WindowsPlaybackBar.bottomMargin,
                ),
                child: WindowsPlaybackBar(
                  lyricsSelected: _inspector == _Inspector.lyrics,
                  queueSelected: _inspector == _Inspector.queue,
                  onLyrics: () => _toggleInspector(_Inspector.lyrics),
                  onQueue: () => _toggleInspector(_Inspector.queue),
                  sampleBackdrop: floatingDock,
                ),
              );
              final body = Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: sidebarWidth,
                    child: _DesktopSidebar(
                      location: uri.replace(path: path).toString(),
                      compact: compact,
                    ),
                  ),
                  if (compact)
                    const SizedBox(width: 8)
                  else
                    MouseRegion(
                      cursor: SystemMouseCursors.resizeLeftRight,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragUpdate: (event) => setState(() {
                          _sidebarWidth = (_sidebarWidth + event.delta.dx)
                              .clamp(176.0, 284.0);
                        }),
                        child: const SizedBox(width: 10),
                      ),
                    ),
                  Expanded(
                    child: ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            // Reserve extra room for the capsule in the shell.
                            // The same page cap still controls scroll and grids.
                            maxWidth:
                                contentWidth +
                                2 * (capsuleGutter + capsuleOverhang),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (showBack)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      4,
                                      0,
                                      0,
                                    ),
                                    child: BetaGlassBackButton(
                                      key: const ValueKey('desktop-shell-back'),
                                      onPressed: _back,
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, viewport) => WindowsPlaybackDockScene(
                                    dockClearance: dockClearance,
                                    background: Center(
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxWidth: contentWidth,
                                        ),
                                        child: Padding(
                                          padding: EdgeInsets.only(
                                            // The settings header only uses
                                            // the left end of this row.
                                            top:
                                                path != '/music/settings' &&
                                                    captionClearance > 0 &&
                                                    (!dockInspector ||
                                                        _inspector == null) &&
                                                    viewport.maxWidth -
                                                            contentWidth <
                                                        DesktopWindowChrome.toolbarTrailingInsetOf(
                                                          context,
                                                        )
                                                ? captionClearance - 12
                                                : 0,
                                          ),
                                          child: LayoutBuilder(
                                            builder: (context, content) => MediaQuery(
                                              // Grids measure the page, independently
                                              // of the capsule's wider capture region.
                                              data: MediaQuery.of(
                                                context,
                                              ).copyWith(size: content.biggest),
                                              child: BetaContentInsets(
                                                bottom: floatingDock
                                                    ? dockClearance
                                                    : 0,
                                                child: DesktopShellBack(
                                                  visible: showBack,
                                                  child: SizedBox.expand(
                                                    child: widget.child,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    dock: floatingDock
                                        ? Align(
                                            alignment: Alignment.bottomCenter,
                                            child: dock,
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                              if (!floatingDock)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: dock,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (dockInspector) inspector,
                ],
              );

              // In a compact window the inspector overlays the route, leaving
              // the navigation and the persistent transport controls reachable.
              return Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          body,
                          if (!dockInspector)
                            Positioned(
                              top: 0,
                              bottom: dockClearance,
                              right: 0,
                              width: inspectorWidth,
                              child: inspector,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _inspectorPanel(BuildContext context, double width) {
    final selection = _inspector;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      reverseDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 170),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.centerEnd,
        children: [
          for (final child in previous)
            IgnorePointer(child: ExcludeSemantics(child: child)),
          ?current,
        ],
      ),
      transitionBuilder: (child, animation) {
        final size = SizeTransition(
          sizeFactor: animation,
          axis: Axis.horizontal,
          axisAlignment: 1,
          child: child,
        );
        return child.key == const ValueKey(_Inspector.queue)
            ? FadeTransition(opacity: animation, child: size)
            : size;
      },
      child: selection == null
          ? const SizedBox.shrink()
          : Padding(
              key: ValueKey(selection),
              // Leave the panel's close control below the Windows caption row.
              padding: EdgeInsets.only(
                left: 8,
                top: (DesktopWindowChrome.cornerBottomOf(context) - 12).clamp(
                  0.0,
                  double.infinity,
                ),
              ),
              child: SizedBox(
                width: (width - 8).clamp(0.0, width),
                child: _buildInspector(selection),
              ),
            ),
    );
  }

  Widget _buildInspector(_Inspector selection) {
    void close() => _setInspector(null);
    return DesktopGlass(
      tint: Theme.of(context).colorScheme.surfaceContainerLow,
      child: switch (selection) {
        _Inspector.queue => QueuePage(onEmbeddedClose: close),
        _Inspector.lyrics => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '歌词',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭歌词',
                    onPressed: close,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Expanded(child: ImmersiveLyrics(sidebar: true)),
          ],
        ),
      },
    );
  }
}

class _DesktopSidebar extends ConsumerWidget {
  const _DesktopSidebar({required this.location, required this.compact});

  final String location;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(platformAccountProvider).value;
    final platform = ref.watch(windowsSidebarPlatformProvider);
    final provider = windowsSidebarProvider(platform);
    final destinations = ref.watch(provider);
    final firstLibraryItem = destinations
        .where((item) => item.isLibraryItem)
        .firstOrNull;
    final theme = Theme.of(context);
    final qishuiColors = qishuiWindowsColors(theme.brightness);
    final selection = switch (platform) {
      MusicPlatform.netease => const Color(0xFFD90000),
      MusicPlatform.qishui => qishuiColors.selectionBackground,
      MusicPlatform.kugou => const Color(0xFF0067C7),
    };
    final avatarUrls = account?.platform == MusicPlatform.qishui
        ? ref.watch(qishuiAvatarUrlsProvider)
        : const <String>[];
    final accountLabel = account?.nickname.trim().isNotEmpty == true
        ? account!.nickname
        : '账户';
    final uri = Uri.parse(location);
    final path = uri.path;
    final router = GoRouter.maybeOf(context);
    final text = theme.textTheme;
    return DesktopGlass(
      radius: 18,
      lens: false,
      tint: theme.colorScheme.surfaceContainerLow,
      child: ListTileTheme.merge(
        selectedColor: platform == MusicPlatform.qishui
            ? qishuiColors.accent
            : Colors.white,
        selectedTileColor: selection,
        child: Column(
          children: [
            SizedBox(height: DesktopWindowChrome.sidebarInsetOf(context)),
            Expanded(
              child: ClipRect(
                // Keep a scrolled item's selection and hover material inside
                // the list viewport, above the fixed Settings and account rows.
                child: ListView(
                  key: const PageStorageKey('windows-sidebar-destinations'),
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(compact ? 0 : 8, 6, 0, 12),
                      child: Row(
                        mainAxisAlignment: compact
                            ? MainAxisAlignment.center
                            : MainAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.asset(
                              'assets/branding/mesting-windows-icon.png',
                              width: 30,
                              height: 30,
                            ),
                          ),
                          if (!compact) ...[
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                'Mesting Music',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    _entry(
                      context,
                      '搜索',
                      '/music/search',
                      const Icon(Icons.search_rounded),
                      selected: path == '/music/search',
                    ),
                    const SizedBox(height: 8),
                    for (final item in destinations) ...[
                      if (item == firstLibraryItem)
                        if (compact)
                          const Divider(
                            key: ValueKey('windows-sidebar-library-section'),
                            indent: 8,
                            endIndent: 8,
                          )
                        else
                          Padding(
                            key: const ValueKey(
                              'windows-sidebar-library-section',
                            ),
                            padding: const EdgeInsets.fromLTRB(10, 20, 10, 4),
                            child: Text('音乐库', style: text.labelMedium),
                          ),
                      _entry(
                        context,
                        item.label(platform),
                        item.route,
                        Icon(item.iconFor(platform)),
                        selected: uri == Uri.parse(item.route),
                        onTap: item.needsAccount && account == null
                            ? () => openBetaLogin(context, redirect: item.route)
                            : null,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(7),
              child: _entry(
                context,
                accountLabel,
                null,
                // The avatar is part of the account button. Its image retry
                // must not claim the tap if the artwork is temporarily missing.
                ExcludeSemantics(
                  child: IgnorePointer(
                    child: PlatformAvatar(
                      url: account?.platform == MusicPlatform.qishui
                          ? avatarUrls.firstOrNull ?? account?.avatarUrl ?? ''
                          : account == null
                          ? ''
                          : ref.watch(
                              platformAccountAvatarProvider(account.ownerId),
                            ),
                      fallbackUrl: account?.avatarUrl ?? '',
                      alternativeUrls: avatarUrls,
                      owner: account?.ownerId,
                      size: 25,
                    ),
                  ),
                ),
                selected: path == '/profile',
                onTap: router == null
                    ? null
                    : account == null
                    ? () => openBetaLogin(context)
                    : () => router.go('/profile'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _entry(
    BuildContext context,
    String label,
    String? path,
    Widget icon, {
    required bool selected,
    VoidCallback? onTap,
  }) {
    final glyphStyle = IconThemeData(
      size: 20,
      weight: selected ? 700 : null,
      opticalSize: selected ? 24 : null,
      // Fixed outline glyphs do not interpret variable icon font weights.
      shadows: selected
          ? const [
              Shadow(offset: Offset(.45, 0), color: Colors.white70),
              Shadow(offset: Offset(-.45, 0), color: Colors.white70),
            ]
          : null,
    );
    final item = ListTile(
      dense: true,
      minTileHeight: 42,
      contentPadding: EdgeInsets.symmetric(horizontal: compact ? 0 : 10),
      minLeadingWidth: 20,
      horizontalTitleGap: 9,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      selected: selected,
      onTap:
          onTap ??
          (path == null ? null : () => GoRouter.maybeOf(context)?.go(path)),
      leading: compact ? null : IconTheme.merge(data: glyphStyle, child: icon),
      title: compact
          // The tile's title fills the lane. Give the icon loose constraints
          // so an avatar can keep its own square bounds.
          ? Center(
              heightFactor: 1,
              child: IconTheme.merge(data: glyphStyle, child: icon),
            )
          : Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: path == null
                  ? DesktopMusicTypography.accountName
                  : DesktopMusicTypography.navigation.copyWith(
                      fontWeight: selected ? FontWeight.w600 : null,
                    ),
            ),
    );
    // ListTile paints selectedTileColor on its nearest Material. A local
    // Material keeps the ink on the row as it scrolls past an edge.
    return Material(
      type: MaterialType.transparency,
      child: compact ? Tooltip(message: label, child: item) : item,
    );
  }
}
