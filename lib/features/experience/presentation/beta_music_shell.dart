import '../../../shared/widgets/collection_track_search.dart';
import '../../themes/glass_interaction.dart';
import '../../music_platform/qishui/qishui_providers.dart';
import '../../music_platform/presentation/platform_home_visit.dart';
import '../../music_platform/qishui/qishui_pages.dart';
import '../../music_platform/qishui/qishui_chrome_policy.dart';
import '../../music_platform/qishui/qishui_appearance.dart';
import '../../music_platform/qishui/qishui_player_navigation.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import 'package:flutter/material.dart';
import '../../music_platform/qishui/qishui_lyrics_back_scope.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../../../shared/widgets/beta_edge_back.dart';
import '../../../shared/widgets/beta_text_editing.dart';
import '../../../shared/widgets/beta_glass_action.dart';
import '../../../shared/widgets/beta_bottom_search.dart';
import '../../../shared/widgets/beta_music_chrome_scope.dart';
import '../../../shared/widgets/beta_entrance_readiness.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_tab_navigation.dart';
import '../../../shared/widgets/beta_scroll_chrome.dart';
import '../../../shared/widgets/beta_swipe_pages.dart';
import '../../../core/haptics/app_haptics.dart';
import '../../../core/performance/frame_timing_probe.dart';

import '../../../core/audio/playback_providers.dart';
import '../../../shared/layout/adaptive_layout.dart';
import '../../player/presentation/music_navigation.dart';
import '../../search/presentation/music_search_page.dart';
import '../../search/search_providers.dart';
import '../../themes/music_theme_background.dart';
import 'beta_bottom_bar.dart';
import 'floating_playback_pill.dart';
import 'player_chrome_reveal.dart';
import 'beta_search_back_history.dart';
import '../../../shared/widgets/beta_page_route_observer.dart';
import '../../music_platform/platform_rewards_provider.dart';
import '../../music_platform/root_content_preparation.dart';
import '../../music_platform/guest_platform.dart';
import '../../music_platform/presentation/guest_music_pages.dart';

/// The official Apple Music GlassScaffold/searchable-tab/accessory composition
/// is the shell, not an overlay of independently positioned imitation pills.
/// Product navigation/search/audio stay behind their existing contracts.
class BetaMusicShell extends ConsumerStatefulWidget {
  const BetaMusicShell({
    required this.child,
    required this.location,
    this.navigationOwner,
    this.chromeVisible = true,
    super.key,
  });
  final Widget child;
  final String location;
  final int? navigationOwner;
  final bool chromeVisible;
  @override
  ConsumerState<BetaMusicShell> createState() => _BetaMusicShellState();
}

class _BetaMusicShellState extends ConsumerState<BetaMusicShell>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _searchMotion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    reverseDuration: const Duration(milliseconds: 240),
  );
  final _resultsKey = GlobalKey<MusicSearchResultsBodyState>();
  final _searchText = TextEditingController();
  final _focus = FocusNode();
  final _chrome = BetaMusicChromeController();
  final _compact = BetaScrollChrome();
  bool get _mini => _compact.value;
  set _mini(bool value) {
    _pendingCompact = null;
    _compact.show(value);
  }

  bool _compactScheduled = false;
  bool? _pendingCompact;
  bool _searching = false;
  bool _searchFocused = false;
  bool _keyboardVisible = false;
  bool _hasOpenedSearch = false;
  final _backHistory = BetaSearchBackHistory();
  final _pageBackHistory = BetaPageBackHistory();
  bool _historyScheduled = false;
  bool _searchBeforeOverlay = false;
  String? _searchReturnLocation;
  late final _pageSearchHost = BetaBottomSearchHost(
    location: widget.location,
    openMusicSearch: () => _search(true),
  );
  bool _pageSearchScheduled = false;
  bool _closingSearchRoute = false;
  int? _pendingRootPreparation;
  bool get _routedSearch => Uri.parse(widget.location).path == '/music/search';
  // A music overlay can outlive a covered Navigator route. Until that overlay
  // closes it retains its own input, even if a page registration becomes current.
  BetaPageSearchController? get _pageSearch =>
      _searching || _routedSearch ? null : _pageSearchHost.current;
  bool get _anySearch => _searching || (_pageSearch?.active ?? false);
  late int _selected = musicBottomNavigationIndexForLocation(widget.location);
  late final BetaTabNavigation _tabNavigation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Retain the coordinator itself: WidgetRef is unsafe during unmount.
    _tabNavigation = ref.read(betaTabNavigationProvider);
    ref.listenManual(platformHomeVisitProvider, (_, _) {
      if (!mounted) return;
      // A platform return is a new home visit, not a restored scroll position
      // from the departed profile/settings page. Reset only presentation
      // ownership; the account's content and player persistence stay separate.
      _tabNavigation.cancel();
      _endSearch();
      _pendingRootPreparation = null;
      _backHistory.clear();
      _pageBackHistory.clear();
      setState(() => _mini = false);
    });
    _searchMotion.addStatusListener(_searchStatus);
    _pageSearchHost.addListener(_pageSearchChanged);
    if (_routedSearch) {
      _searching = _hasOpenedSearch = true;
      _searchMotion.value = 1;
    }
    _scheduleBackHistory();
  }

  void _pageSearchChanged() {
    // Binding/unbinding is a child lifecycle event. Coalesce changes until
    // after build/layout so a page never dirties its building shell ancestor.
    if (!mounted || _pageSearchScheduled) return;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      setState(() {});
      _scheduleBackHistory();
      return;
    }
    _pageSearchScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pageSearchScheduled = false;
      if (!mounted) return;
      setState(() {});
      _scheduleBackHistory();
    });
  }

  // Only mount/hide source pages at transition boundaries. Per-frame motion
  // belongs to SlideTransition; it must not rebuild the whole search/page tree.
  void _searchStatus(AnimationStatus status) {
    if (mounted &&
        (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed)) {
      setState(() {});
    }
  }

  static int? _rootTab(String location) => switch (location) {
    '/music/recommend' => 0,
    '/music' => 1,
    '/music/library' => 2,
    '/profile' => 3,
    _ => null,
  };

  void _backSearch() {
    final page = _pageSearch;
    if (page?.active == true) {
      page!.hasResults ? page.clearResults() : page.setActive(false);
      return;
    }
    final search = ref.read(musicSearchControllerProvider);
    if (search.query.isNotEmpty) {
      void clear() {
        if (!mounted) return;
        _searchText.clear();
        _focus.unfocus();
        ref.read(musicSearchControllerProvider.notifier).setQuery('');
        _scheduleBackHistory();
      }

      final results = _resultsKey.currentState;
      results == null ? clear() : results.returnToLanding(clear);
    } else {
      _search(false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardVisible = View.of(context).viewInsets.bottom > 0;
  }

  @override
  void didChangeMetrics() {
    // Only the show/hide boundary affects shell chrome. Intermediate IME
    // frames are consumed near the search results and the glass input.
    final visible = View.of(context).viewInsets.bottom > 0;
    if (_keyboardVisible != visible) {
      setState(() => _keyboardVisible = visible);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabNavigation.cancel();
    _backHistory.clear();
    _pageBackHistory.clear();
    _pageSearchHost.removeListener(_pageSearchChanged);
    _pageSearchHost.dispose();
    _compact.dispose();
    _searchMotion.dispose();
    _searchText.dispose();
    _focus.dispose();
    _chrome.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant BetaMusicShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.location != oldWidget.location) {
      if (_rootTab(widget.location) == null) {
        _tabNavigation.cancel();
      } else {
        _tabNavigation.settled(_rootTab(widget.location)!);
      }
      _closingSearchRoute = false;
      _pageSearchHost.current?.focus.unfocus();
      _pageSearchHost.location = widget.location;
      FrameTimingProbe.markTransition('page_change');
      if (widget.location == '/player') {
        // Reset synchronously before the bar's next paint. A post-frame reset
        // left the previously revealed capsule visible over the entering page.
        ref.read(playerChromeRevealProvider).value = 0;
      }
      // Detail paths describe content, not the tab that opened it. Only an
      // explicit root destination changes ownership of the persistent bar.
      _selected = _rootTab(widget.location) ?? _selected;
      // Overlay routes retain the mounted glass bar and its current geometry.
      // Re-entering a tab must not replay a fresh accessory entrance.
      if (_rootTab(widget.location) != null &&
          _rootTab(oldWidget.location) != null) {
        _mini = false;
      }
      if (_searching && !_routedSearch) {
        _searchBeforeOverlay = true;
        _searchReturnLocation ??= oldWidget.location;
        _searching = false;
      } else if (_searchBeforeOverlay &&
          widget.location == _searchReturnLocation) {
        _searching = true;
        _searchBeforeOverlay = false;
        _searchReturnLocation = null;
      } else {
        _searching = false;
      }
      // Keep legacy/deep-link routes on the exact same search surface and
      // glass field as the bottom button; the old top field stays unmounted.
      if (_routedSearch) _searching = _hasOpenedSearch = true;
      _focus.unfocus();
      _animateSearch();
      _scheduleBackHistory();
    }
  }

  bool _openingQishuiSearch = false;
  void _search(bool active) {
    final page = _pageSearch;
    if (page != null && !_routedSearch) {
      _mini = false;
      page.setActive(active);
      if (!active) page.onClosed?.call();
      return;
    }
    final guest = ref.read(activeGuestPlatformProvider);
    if (active && (guest != null || ref.read(qishuiNavigationProvider))) {
      if (_openingQishuiSearch) return;
      _openingQishuiSearch = true;
      Navigator.of(context)
          .push(
            betaContentRoute<void>(
              guest == null
                  ? const QishuiSearchPage()
                  : GuestMusicSearchPage(platform: guest),
            ),
          )
          .whenComplete(() => _openingQishuiSearch = false);
      return;
    }
    if (!active && _routedSearch) {
      if (_closingSearchRoute) return;
      _closingSearchRoute = true;
      _searchBeforeOverlay = false;
      _searchReturnLocation = null;
      _focus.unfocus();
      // Local history can call onClose while Navigator is inside didPop.
      // Remove the synthetic entries, then leave the real route after that
      // transaction. canPop now describes actual navigation, not search's own
      // local history; rapid close gestures cannot pop a second destination.
      _backHistory.clear();
      _pageBackHistory.clear();
      final location = widget.location;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.location != location) return;
        final parent = betaMusicBackDestination(
          location,
          tabRoot: betaMusicRoutes[widget.navigationOwner ?? _selected],
        );
        context.canPop()
            ? context.pop()
            : context.go(parent ?? betaMusicRoutes[_selected]);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }
    setState(() {
      _searching = active;
      // A compact scrolling accessory must leave its inline slot before the
      // real input expands into that same horizontal space.
      _mini = false;
      if (active) _hasOpenedSearch = true;
    });
    _animateSearch();
    if (!active) _focus.unfocus();
    _scheduleBackHistory();
  }

  /// Performance mode commits search geometry in one frame. Keyboard insets
  /// remain owned by Android, with no second decorative shell animation.
  void _animateSearch() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _searchMotion.value = _searching ? 1 : 0;
    } else {
      _searching ? _searchMotion.forward() : _searchMotion.reverse();
    }
  }

  void _searchFocusChanged(bool focused) {
    if (!mounted || _searchFocused == focused) return;
    // Focus changes may be published while a persistent field is being
    // rebound to another page. Apply chrome visibility outside that build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searchFocused != focused) {
        setState(() => _searchFocused = focused);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Navigator.canPop includes our own LocalHistoryEntry objects. Inspect the
  /// actual Page stacks instead, so adding search history cannot change this
  /// answer and make the next frame remove/re-add that same history.
  bool _hasRealBackStack() {
    final router = GoRouter.of(context);
    var matches = router.routerDelegate.currentConfiguration.matches;
    while (matches.isNotEmpty && matches.last is ShellRouteMatch) {
      final shell = matches.last as ShellRouteMatch;
      final navigator = shell.navigatorKey.currentState;
      if ((navigator?.widget.pages.length ?? 0) > 1 ||
          (navigator?.widget.observers.whereType<BetaPageRouteObserver>().any(
                (observer) => observer.hasSecondaryPages,
              ) ??
              false)) {
        return true;
      }
      matches = shell.matches;
    }
    return matches.length > 1;
  }

  void _scheduleBackHistory() {
    if (_historyScheduled) return;
    _historyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _historyScheduled = false;
      if (!mounted) return;
      final route = ModalRoute.of(context);
      final destination = betaMusicBackDestination(
        widget.location,
        tabRoot: betaMusicRoutes[widget.navigationOwner ?? _selected],
      );
      // A route pushed from search owns a real Router history entry. The
      // shell-local history is reserved for declarative destinations that
      // replaced the root route and would otherwise return to the launcher.
      final routerCanPop = _hasRealBackStack();
      _pageBackHistory.synchronize(
        route: route,
        enabled: destination != null && !_closingSearchRoute && !routerCanPop,
        onBack: () {
          if (mounted && destination != null) context.go(destination);
        },
      );
      _backHistory.synchronize(
        route: route,
        visible:
            widget.chromeVisible &&
            _anySearch &&
            _pageSearch?.onClosed == null &&
            !_routedSearch &&
            !_closingSearchRoute,
        hasResults:
            _anySearch &&
            (_pageSearch?.active == true
                ? _pageSearch!.hasResults
                : ref.read(musicSearchControllerProvider).query.isNotEmpty),
        onClose: () => _search(false),
        onClear: _backSearch,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Destination navigation ends a search; overlays only suspend its view.
  /// Clearing the query cancels all five category generations but keeps history.
  void _endSearch() {
    _pendingCompact = null;
    // Ordinary tab taps do not need to reverse an idle search controller,
    // rebuild the shell or activate a search provider that has never been used.
    if (!_anySearch &&
        !_routedSearch &&
        !_searchBeforeOverlay &&
        _searchText.text.isEmpty &&
        (!ref.exists(musicSearchControllerProvider) ||
            ref.read(musicSearchControllerProvider).query.isEmpty)) {
      _mini = false;
      return;
    }
    _pageSearchHost.current?.setActive(false);
    _searchText.clear();
    ref.read(musicSearchControllerProvider.notifier).setQuery('');
    _searchBeforeOverlay = false;
    _searchReturnLocation = null;
    _search(false);
  }

  void _prepareAfterNavigation(int index) {
    final queued = _pendingRootPreparation != null;
    _pendingRootPreparation = index;
    if (queued) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final destination = _pendingRootPreparation;
      _pendingRootPreparation = null;
      if (destination == null) return;
      // The first routed frame starts a 360 ms transition; it is not idle.
      // Keep speculative catalogue/provider work behind its physical finish.
      // Queue the final callback after that last paint as provider preparation
      // can itself publish synchronous state and perform JSON/list work.
      _tabNavigation.deferUntilPresentationSettles(() {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && destination == _rootTab(widget.location)) {
            prepareRootContent(ref, destination);
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      });
    });
  }

  void _submit(String text) {
    if (text.trim().isEmpty) return;
    _searchText.text = text;
    ref.read(musicSearchControllerProvider.notifier).submit(text);
    _focus.unfocus();
  }

  bool _scroll(ScrollNotification notification, {bool activePage = false}) {
    if (!widget.chromeVisible ||
        _anySearch ||
        (!activePage && notification.depth != 0) ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    // Hysteresis avoids toggling two costly glass geometries at one pixel
    // boundary during overscroll, slow drags and inertial settling.
    final requested = _pendingCompact ?? _compact.requestedCompact;
    final mini = requested
        ? notification.metrics.pixels > 24
        : notification.metrics.pixels > 88;
    if (mini != requested) {
      _pendingCompact = mini;
      if (!_compactScheduled) {
        _compactScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _compactScheduled = false;
          if (!mounted) return;
          final value = _pendingCompact;
          _pendingCompact = null;
          if (value != null && !_searching && widget.chromeVisible) {
            FrameTimingProbe.markTransition(
              value ? 'capsule_compact' : 'capsule_expanded',
            );
            _compact.request(value);
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final artworkCandidate = qishuiLyricsAppearanceActive(
      musicRootVisible: qishuiMusicRootHidesMiniPlayer(
        qishui: ref.watch(qishuiNavigationProvider),
        location: widget.location,
        hasSecondaryPage: _tabNavigation.hasSecondaryPages(1),
      ),
      lyricsVisible: ref.watch(qishuiMusicLyricsProvider),
      qishuiTrack: true,
      searching: _anySearch,
      chromeVisible: widget.chromeVisible,
    );
    // A closed/offscreen lyrics view must not initialize playback providers on
    // account forms, other platforms or pages with no active media session.
    final artwork =
        artworkCandidate &&
        ref.watch(currentTrackProvider).source == TrackSource.qishui;
    return QishuiArtworkAppearance(
      active: artwork,
      child: Consumer(builder: (context, ref, _) => _buildShell(context, ref)),
    );
  }

  Widget _buildShell(BuildContext context, WidgetRef ref) {
    ref.watch(platformRewardAutomationProvider);
    final playerRoute = Uri.parse(widget.location).path == '/player';
    final selected = widget.navigationOwner ?? _selected;
    final pageSearch = _pageSearch;
    final searching = widget.chromeVisible && _anySearch;
    if (searching && pageSearch?.active != true) {
      ref.listen(
        musicSearchControllerProvider.select((state) => state.query.isNotEmpty),
        (_, value) => _scheduleBackHistory(),
      );
    }
    final glassActivity = GlassInteractionScope.of(context);
    final hasTrack = ref.watch(
      currentMediaItemProvider.select((s) => s.value != null),
    );
    final qishui = ref.watch(qishuiNavigationProvider);
    final hideQishuiAccessory = qishuiMusicRootHidesMiniPlayer(
      qishui: qishui,
      location: widget.location,
      hasSecondaryPage: _tabNavigation.hasSecondaryPages(1),
    );
    final hideQishuiLyricsChrome =
        hideQishuiAccessory &&
        !searching &&
        ref.watch(qishuiMusicLyricsProvider);
    final landscapeTablet = mestingIsLandscapeTablet(
      MediaQuery.sizeOf(context),
    );
    void selectTab(int index) {
      appHaptic(context, AppHapticEvent.selection);
      if (index == selected &&
          _mini &&
          !_tabNavigation.hasSecondaryPages(index) &&
          !searching &&
          _rootTab(widget.location) != null) {
        _mini = false;
        return;
      }
      if (index != selected) glassActivity?.expectMotion();
      _endSearch();
      _tabNavigation.request(
        index: index,
        currentIndex: _rootTab(widget.location) ?? -1,
        navigate: (destination) {
          if (!mounted) return;
          _selected = destination;
          _prepareAfterNavigation(destination);
          context.go(betaMusicRoutes[destination]);
        },
      );
    }

    final backDestination = betaMusicBackDestination(
      widget.location,
      tabRoot: betaMusicRoutes[selected],
    );
    final routerCanPop = _hasRealBackStack();
    final shell = PopScope(
      canPop: !searching && (backDestination == null || routerCanPop),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (searching) {
          _backSearch();
        } else if (backDestination != null && !routerCanPop) {
          // GoRouter tries the nested content stack first. This callback is
          // reached only when that stack has no page left to return to.
          context.go(backDestination);
        }
      },
      child: GlassScaffold(
        key: const ValueKey('beta6-official-glass-shell'),
        background: const MusicThemeBackground(child: SizedBox.expand()),
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        settings: betaMusicPillGlass(context, opaquePerformance: true),
        edgeFade: false,
        resizeToAvoidBottomInset: false,
        body: Material(
          type: MaterialType.transparency,
          child: NotificationListener<BetaActivePageScrollNotification>(
            onNotification: (event) {
              _scroll(event.scroll, activePage: true);
              // The active tab consumes the raw notification before the app
              // root sees it. Rejoin the optical policy at the chrome relay.
              glassActivity?.observeScroll(event.scroll);
              return false;
            },
            child: NotificationListener<ScrollNotification>(
              onNotification: _scroll,
              child: Row(
                children: [
                  if (landscapeTablet &&
                      widget.chromeVisible &&
                      !hideQishuiLyricsChrome)
                    TabletMusicNavigation(
                      selected: selected,
                      soda: qishui,
                      onSelected: selectTab,
                      onSearch: () => _search(true),
                    ),
                  Expanded(
                    key: const ValueKey('beta-music-content-pane'),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: IgnorePointer(
                            ignoring: _searching,
                            child: Offstage(
                              // Keep the source mounted for its scroll state, but
                              // stop painting once the opaque search page has landed.
                              offstage: _searching && _searchMotion.isCompleted,
                              child: ExcludeSemantics(
                                excluding: _searching,
                                child: TickerMode(
                                  enabled: !_searching,
                                  child: MestingAdaptiveContentFrame(
                                    child: QishuiLyricsNavigationHost(
                                      route: ModalRoute.of(context),
                                      child: widget.child,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_hasOpenedSearch)
                          Positioned.fill(
                            child: ExcludeFocus(
                              excluding: !_searching,
                              child: Offstage(
                                offstage:
                                    !_searching && _searchMotion.isDismissed,
                                child: TickerMode(
                                  enabled: !_searchMotion.isDismissed,
                                  child:
                                      NotificationListener<ScrollNotification>(
                                        onNotification: (_) => !_searching,
                                        child: SlideTransition(
                                          position: _searchMotion.drive(
                                            Tween<Offset>(
                                              begin: const Offset(1, 0),
                                              end: Offset.zero,
                                            ).chain(
                                              CurveTween(
                                                curve: Curves.easeOutCubic,
                                              ),
                                            ),
                                          ),
                                          child: RepaintBoundary(
                                            child: ColoredBox(
                                              key: const ValueKey(
                                                'beta10-search-surface',
                                              ),
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.surface,
                                              child: _SearchKeyboardInsets(
                                                child: BetaEntranceReadiness(
                                                  ready:
                                                      _searchMotion.isCompleted,
                                                  child: BetaEdgeBack(
                                                    onBack: _backSearch,
                                                    child:
                                                        MusicSearchResultsBody(
                                                          key: _resultsKey,
                                                          onSearch: _submit,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Both system safe area and the search field's keyboard float belong
        // to the official components. Applying viewInsets again doubles lift.
        // Wide screens keep one navigation; its shared adapter centers and
        // bounds the complete tab/search/player group inside this surface.
        bottomBar: hideQishuiLyricsChrome
            ? null
            : ValueListenableBuilder<double>(
                valueListenable: ref.watch(playerChromeRevealProvider),
                child: RepaintBoundary(
                  child: Material(
                    // GlassScaffold is Cupertino-based. Supply Mesting's normal text
                    // defaults here so labels never inherit WidgetsApp's error style.
                    type: MaterialType.transparency,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _compact,
                      builder: (context, compact, _) =>
                          landscapeTablet && !searching
                          ? hasTrack &&
                                    !hideQishuiAccessory &&
                                    !_keyboardVisible
                                ? SafeArea(
                                    top: false,
                                    minimum: const EdgeInsets.fromLTRB(
                                      18,
                                      0,
                                      18,
                                      12,
                                    ),
                                    child: Center(
                                      heightFactor: 1,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 660,
                                        ),
                                        child: const FloatingPlaybackPill(),
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink()
                          : BetaMusicBottomBar(
                              selectedIndex: selected,
                              soda: qishui,
                              isSearchActive: compact || searching,
                              inline: compact && !searching,
                              // Tab selection changes independently of the accessory.
                              // Keep its widget identity until the placement changes.
                              accessory: !hasTrack || hideQishuiAccessory
                                  ? null
                                  : compact && !searching
                                  ? const FloatingPlaybackPill(compact: true)
                                  : const FloatingPlaybackPill(),
                              accessoryEnabled:
                                  !_keyboardVisible && !_searchFocused,
                              onTouchStart: glassActivity?.expectMotion,
                              onTabSelected: selectTab,
                              searchConfig: GlassSearchBarConfig(
                                searchIcon: const Icon(musicSearchIcon),
                                contextMenuBuilder: buildBetaEditingMenu,
                                selectionControls: betaTextSelectionControls,
                                cursorColor: betaEditingBlue(context),
                                controller: pageSearch?.text ?? _searchText,
                                focusNode: pageSearch?.focus ?? _focus,
                                textInputAction: TextInputAction.search,
                                // Compact navigation shares the field's shape, but only
                                // an explicit search session may open the system keyboard.
                                autoFocusOnExpand: searching,
                                onSearchFocusChanged: _searchFocusChanged,
                                showsCancelButton: true,
                                expandWhenActive: !compact || searching,
                                hintText: pageSearch?.hintText ?? '搜索歌曲、歌手',
                                onSearchToggle: (active) {
                                  appHaptic(context, AppHapticEvent.selection);
                                  _search(active);
                                },

                                onChanged:
                                    pageSearch?.changed ??
                                    (text) => ref
                                        .read(
                                          musicSearchControllerProvider
                                              .notifier,
                                        )
                                        .setQuery(text),
                                onSubmitted: pageSearch?.submit ?? _submit,
                                trailingBuilder: (context) => BetaGlassAction(
                                  label: '搜索',
                                  compact: true,
                                  icon: Icons.arrow_upward_rounded,
                                  blue: true,
                                  onPressed: () => pageSearch != null
                                      ? pageSearch.submit(pageSearch.text.text)
                                      : _submit(_searchText.text),
                                ),
                                cancelButtonSemanticLabel: '关闭搜索',
                                clearButtonSemanticLabel: '清空搜索',
                              ),
                            ),
                    ),
                  ),
                ),
                builder: (context, reveal, child) => BetaMusicChromeGate(
                  controller: _chrome,
                  playerReveal: ref.read(playerChromeRevealProvider),
                  revealHandledByRoute: playerRoute,
                  child: IgnorePointer(
                    ignoring: !widget.chromeVisible,
                    child: AnimatedOpacity(
                      // Only the player may reveal chrome while it is dismissing.
                      // Its retained value must not expose inert bars on other routes.
                      opacity: widget.chromeVisible
                          ? 1
                          : playerRoute
                          ? reveal
                          : 0,
                      duration: widget.location == '/player'
                          ? Duration.zero
                          : const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: Transform.translate(
                        offset: Offset(
                          0,
                          widget.chromeVisible
                              ? 0
                              : (1 - (playerRoute ? reveal : 0)) * 12,
                        ),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
    // Embedded search is a shell state, not a child route. Register directly
    // with Router's dispatcher so Android edge/system Back reaches that state
    // before the nested navigator attempts to leave its root page.
    final scopedShell = BetaBottomSearchScope(
      host: _pageSearchHost,
      child: BetaMusicChromeScope(
        controller: _chrome,
        child: ValueListenableBuilder<bool>(
          valueListenable: _compact,
          child: shell,
          builder: (context, compact, child) => BetaContentInsets(
            bottom: !widget.chromeVisible || hideQishuiLyricsChrome
                ? 0
                : landscapeTablet && !searching
                ? (hasTrack && !hideQishuiAccessory ? 78 : 12) +
                      MediaQuery.viewPaddingOf(context).bottom
                : (compact && !_anySearch) || hideQishuiAccessory
                ? BetaContentInsets.compactMusicBottomOf(context)
                : BetaContentInsets.musicChromeBottomOf(context),
            child: child!,
          ),
        ),
      ),
    );
    if (Router.maybeOf(context) == null) return scopedShell;
    return BackButtonListener(
      onBackButtonPressed: () async {
        // The capsule pushes a pageless player on the ROOT Navigator without
        // changing widget.location. Its covered search shell stays mounted and
        // still says chromeVisible=true. Never consume that top route's Back:
        // let Router dismiss the player before touching retained search state.
        if (ModalRoute.of(context)?.isCurrent == false ||
            !widget.chromeVisible ||
            _pageSearch?.onClosed != null ||
            !_anySearch) {
          return false;
        }
        _backSearch();
        return true;
      },
      child: scopedShell,
    );
  }
}

/// Only this small element subscribes to the animated keyboard inset.
class _SearchKeyboardInsets extends StatelessWidget {
  const _SearchKeyboardInsets({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      top: MediaQuery.paddingOf(context).top,
      bottom: MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: child,
  );
}
