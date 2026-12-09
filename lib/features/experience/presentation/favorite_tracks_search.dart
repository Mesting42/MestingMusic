import '../../../shared/widgets/collection_track_search.dart';
import '../../library/favorite_pins_provider.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_music_chrome_scope.dart';
import '../../../shared/widgets/music_list_footer.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import '../../../shared/widgets/keyboard_overlay_layout.dart';
import '../../../shared/widgets/music_activity_indicator.dart';
import '../../library/library_providers.dart';
import '../../music_platform/presentation/platform_design.dart'
    show PlatformFeedbackState;
import '../../music_platform/presentation/library_collection_masthead.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../library/data/favorite_track_window.dart';
import '../../../shared/widgets/automatic_song_paging.dart';
import 'editorial_widgets.dart';
import '../../player/presentation/beta_playback_actions.dart';

/// Filtering receives the full account-owned collection. It has no dependency
/// on a global search client, and never limits matches to painted/lazy rows.
List<Track> filterFavoriteTracks(List<Track> tracks, String query) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return tracks;
  final words = normalized.split(RegExp(r'\s+'));
  return tracks.where((track) {
    final value = '${track.title} ${track.artist} ${track.album}'.toLowerCase();
    return words.every(value.contains);
  }).toList();
}

class FavoriteTracksSearch extends ConsumerStatefulWidget {
  const FavoriteTracksSearch({
    required this.tracks,
    required this.header,
    required this.onRefresh,
    required VoidCallback this.onCreatePlaylist,
    this.coverHeader = false,
    super.key,
  }) : _inSongsTab = false;

  const FavoriteTracksSearch.songsTab({
    required this.tracks,
    required this.header,
    required this.onRefresh,
    super.key,
  }) : _inSongsTab = true,
       coverHeader = false,
       onCreatePlaylist = null;

  final bool _inSongsTab;
  final VoidCallback? onCreatePlaylist;
  final bool coverHeader;
  final List<Track> tracks;
  final Widget header;
  final Future<void> Function() onRefresh;
  @override
  ConsumerState<FavoriteTracksSearch> createState() =>
      _FavoriteTracksSearchState();
}

class _FavoriteTracksSearchState extends ConsumerState<FavoriteTracksSearch> {
  final _text = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'Favorite tracks search');
  Object? _owner;
  String _query = '';
  bool _editing = false;
  Timer? _debounce;
  int _searchGeneration = 0, _searchOffset = 0;
  bool _searching = false, _searchMore = false;
  Object? _searchError;
  List<Track> _results = const [];

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(_onSearchFocus);
  }

  void _onSearchFocus() {
    if (widget._inSongsTab) {
      if (_editing != _searchFocus.hasFocus) {
        setState(() => _editing = _searchFocus.hasFocus);
      }
      return;
    }
    if (_searchFocus.hasFocus && !_editing) setState(() => _editing = true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Library tabs stay mounted. A hidden search must release the keyboard.
    if (widget._inSongsTab && !TickerMode.valuesOf(context).enabled) {
      _searchFocus.unfocus();
    }
  }

  @override
  void didUpdateWidget(covariant FavoriteTracksSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget._inSongsTab &&
        _query.trim().isNotEmpty &&
        !identical(oldWidget.tracks, widget.tracks) &&
        ref.exists(favoriteTrackWindowProvider)) {
      // Refresh after an account's collection changes while a filter is open.
      _setQuery(_query);
    }
  }

  void _setQuery(String value) {
    _debounce?.cancel();
    final generation = ++_searchGeneration;
    setState(() {
      _query = value;
      _searchOffset = 0;
      _searchMore = false;
      _searchError = null;
      _results = const [];
      _searching =
          value.trim().isNotEmpty && ref.exists(favoriteTrackWindowProvider);
    });
    if (_searching) {
      _debounce = Timer(
        const Duration(milliseconds: 220),
        () => _search(generation),
      );
    }
  }

  Future<void> _search(int generation, {bool append = false}) async {
    if (!mounted || generation != _searchGeneration || (append && _searching)) {
      return;
    }
    final window = ref.read(favoriteTrackWindowProvider);
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final page = await window.search(
        _query,
        offset: append ? _searchOffset : 0,
      );
      if (!mounted ||
          generation != _searchGeneration ||
          !identical(window, ref.read(favoriteTrackWindowProvider))) {
        return;
      }
      setState(() {
        final seen = append ? _results.map((t) => t.id).toSet() : <String>{};
        _results = [
          if (append) ..._results,
          ...page.items.where((t) => seen.add(t.id)),
        ];
        _searchOffset = page.nextOffset;
        _searchMore = page.hasMore;
        _searching = false;
      });
    } catch (failure) {
      if (mounted && generation == _searchGeneration) {
        setState(() {
          _searching = false;
          _searchError = failure;
        });
      }
    }
  }

  void _close() {
    _debounce?.cancel();
    ++_searchGeneration;
    _text.clear();
    _searchFocus.unfocus();
    setState(() {
      _editing = false;
      _query = '';
      _searching = false;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    ++_searchGeneration;
    _searchFocus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(libraryRepositoryProvider);
    if (!identical(owner, _owner)) {
      _owner = owner;
      _query = '';
      _text.clear();
      _searchFocus.unfocus();
      _editing = false;
      _debounce?.cancel();
      ++_searchGeneration;
      _results = const [];
      _searching = false;
    }
    final window = ref.exists(favoriteTrackWindowProvider)
        ? ref.watch(favoriteTrackWindowProvider)
        : null;
    return window == null
        ? _body(context, null)
        : ListenableBuilder(
            listenable: window,
            builder: (context, _) => _body(context, window),
          );
  }

  Widget _searchHeader(Widget? results) {
    // Keep the same editor mounted in its header slot through IME transitions.
    // Recreating it beside the keyboard would duplicate the visible search.
    final search = CollectionSearchField(
      key: const ValueKey('favorite-header-composer'),
      controller: _text,
      focusNode: _searchFocus,
      onChanged: _setQuery,
      results: results,
      inline: widget._inSongsTab,
      showShadow: !widget._inSongsTab,
      hint: widget._inSongsTab ? '搜索收藏歌曲' : '在曲目中搜索',
      onDismiss: () => setState(() => _editing = false),
      onSubmitted: (_) => _searchFocus.unfocus(),
      onClear: () {
        _text.clear();
        _setQuery('');
      },
    );
    if (widget._inSongsTab) {
      return Padding(
        // The songs viewport clips during a tab swipe. Keep the pill and the
        // upper edge of its shadow inside that same moving viewport.
        padding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
        child: search,
      );
    }
    final createPlaylist = BetaGlassCircleButton(
      label: '新建歌单',
      onPressed: widget.onCreatePlaylist!,
      icon: const Icon(Icons.add_rounded),
    );
    if (widget.coverHeader) {
      return LibraryCollectionMasthead(
        title: '我的喜欢',
        hidePlaylistPlatformLabel: true,
        search: search,
        cover: widget.tracks.firstOrNull?.coverAsset ?? '',
        showCount: false,
        total: ref.watch(favoriteCollectionCountProvider),
        toolbarActions: [createPlaylist],
      );
    }
    return Column(
      children: [
        EditorialHeader('我的喜欢', back: true, trailing: createPlaylist),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: search,
        ),
      ],
    );
  }

  Widget _body(BuildContext context, FavoriteTrackWindow? window) {
    final pins = ref.watch(favoritePinsProvider);
    final owner = ref.watch(activeLibraryOwnerProvider);
    List<Track> applyPins(List<Track> tracks) => pins.hasPins(owner)
        ? pins.apply(owner, tracks, tracks.map((track) => track.id).toSet())
        : tracks;
    final tracks = applyPins(widget.tracks);
    final matches = _query.trim().isEmpty
        ? null
        : applyPins(
            window == null
                ? filterFavoriteTracks(widget.tracks, _query)
                : _results,
          );
    if (widget._inSongsTab) return _songsTab(window, matches);
    final loading = window?.loading ?? false;
    final more = window?.hasMore ?? false;
    final error = window?.error;
    final rowExtent = EditorialTrackRow.fixedExtentOf(context);
    Future<void> loadMore() => window?.loadMore() ?? Future.value();
    final results = matches == null
        ? null
        : CollectionSearchResults(
            matches: matches,
            loading: _searching,
            onLoadMore: _searchMore
                ? () => _search(_searchGeneration, append: true)
                : null,
            onRetry: _searchError == null
                ? null
                : () => _search(_searchGeneration),
            retryLabel: '搜索未完成，点击重试',
            onSelected: (track) {
              _close();
              playBetaSelection(context, ref, track);
            },
          );
    return BetaMusicChromeCover(
      enabled: _editing,
      child: PopScope(
        canPop: !_editing,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _editing) _close();
        },
        child: KeyboardOverlayLayout(
          builder: (context, lift, _) => MusicRefreshIndicator(
            onRefresh: widget.onRefresh,
            child: AutomaticSongPaging(
              songListId: 'favorites:$owner',
              enabled: more && !loading && error == null,
              onLoadMore: loadMore,
              skipDistantTop: rowExtent != null,
              child: CustomScrollView(
                key: const ValueKey('favorite-search-results'),
                // Keep long drags within the tab. Pull-to-refresh still
                // receives overscroll notifications from the clamped position.
                physics: const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                ),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                semanticChildCount: tracks.length,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.only(
                      top: widget.coverHeader
                          ? 0
                          : MediaQuery.paddingOf(context).top + 14,
                      bottom: _editing
                          ? lift + 12 + MediaQuery.viewPaddingOf(context).bottom
                          : BetaContentInsets.musicBottomOf(context, 12),
                    ),
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        SliverToBoxAdapter(child: _searchHeader(results)),
                        SliverToBoxAdapter(child: widget.header),
                        _FavoriteRows(tracks: tracks, extent: rowExtent),
                        SliverToBoxAdapter(
                          child: Builder(
                            builder: (context) {
                              if (loading) {
                                // This is inline progress inside an existing list.
                                // A panel background remains visible when the shared
                                // readiness gate hides its child during a query.
                                return const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 20),
                                  child: Center(
                                    child: MusicActivityIndicator(
                                      independent: true,
                                    ),
                                  ),
                                );
                              }
                              if (error != null) {
                                return TextButton(
                                  onPressed: loadMore,
                                  child: const Text('加载未完成，点击重试'),
                                );
                              }
                              if (more) return const SizedBox(height: 12);
                              return tracks.isEmpty
                                  ? const EditorialEmpty('还没有收藏的歌曲')
                                  : const MusicListEnd();
                            },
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
      ),
    );
  }

  Widget _songsTab(FavoriteTrackWindow? window, List<Track>? matches) {
    final search = _searchHeader(null);
    return KeyboardOverlayLayout(
      builder: (context, lift, keyboard) => BetaMusicChromeCover(
        // Android Back can hide the keyboard while leaving the field focused.
        enabled: keyboard && _editing && TickerMode.valuesOf(context).enabled,
        child: Padding(
          padding: EdgeInsets.only(bottom: lift),
          child: FavoriteSongsTabList(
            tracks: widget.tracks,
            header: widget.header,
            onRefresh: widget.onRefresh,
            window: window,
            search: search,
            matches: matches,
            searchFooter: matches == null ? null : _searchFooter(matches),
          ),
        ),
      ),
    );
  }

  Widget _searchFooter(List<Track> matches) {
    if (_searching) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 15),
        child: Center(
          child: BetaActivityIndicator(label: '正在搜索收藏歌曲', independent: true),
        ),
      );
    }
    if (_searchError != null || _searchMore) {
      return Center(
        child: TextButton(
          onPressed: () => _search(_searchGeneration, append: _searchMore),
          child: Text(_searchError != null ? '搜索未完成，点击重试' : '加载更多匹配曲目'),
        ),
      );
    }
    if (matches.isEmpty) {
      return EditorialEmpty('未找到包含「${_query.trim()}」的收藏歌曲');
    }
    return const MusicListEnd();
  }
}

/// Reuse the song tab's lazy rows for search results so the song actions remain
/// available and typing never loads or mounts the unfiltered list's next page.
class FavoriteSongsTabList extends StatelessWidget {
  const FavoriteSongsTabList({
    required this.tracks,
    required this.header,
    required this.onRefresh,
    required this.window,
    this.search,
    this.matches,
    this.searchFooter,
    super.key,
  });

  final List<Track> tracks;
  final Widget header;
  final Future<void> Function() onRefresh;
  final FavoriteTrackWindow? window;
  final Widget? search;
  final List<Track>? matches;
  final Widget? searchFooter;

  @override
  Widget build(BuildContext context) {
    final window = this.window;
    final filtered = matches != null;
    return AutomaticSongPaging(
      songListId: 'library:tab-songs',
      enabled:
          !filtered &&
          window != null &&
          window.hasMore &&
          !window.loading &&
          window.error == null,
      onLoadMore: () async => window?.loadMore(),
      child: EditorialScroll(
        includeTopInset: false,
        cacheExtent:
            140, // Preserve the existing first-entry artwork lookahead.
        onRefresh: onRefresh,
        footer:
            searchFooter ??
            (window?.loading == true
                ? const PlatformFeedbackState(loading: true)
                : window?.error != null
                ? TextButton(
                    onPressed: window!.loadMore,
                    child: const Text('继续加载收藏'),
                  )
                : const MusicListEnd()),
        children: [
          ?search,
          if (!filtered) header,
          EditorialSliver(
            sliver: _FavoriteRows(
              tracks: matches ?? tracks,
              extent: EditorialTrackRow.fixedExtentOf(context),
              favorites: false,
            ),
          ),
        ],
      ),
    );
  }
}

class _FavoriteRows extends StatelessWidget {
  const _FavoriteRows({
    required this.tracks,
    required this.extent,
    this.favorites = true,
  });
  final List<Track> tracks;
  final double? extent;
  final bool favorites;

  @override
  Widget build(BuildContext context) {
    final delegate = SliverChildBuilderDelegate(
      (context, index) => EditorialTrackRow(
        favorites: favorites,
        track: tracks[index],
        contextTracks: tracks,
      ),
      childCount: tracks.length,
    );
    return extent == null
        ? SliverList(delegate: delegate)
        : SliverFixedExtentList(itemExtent: extent!, delegate: delegate);
  }
}
