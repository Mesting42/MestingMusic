import './music_activity_indicator.dart';
import 'package:flutter/material.dart';

import '../../app/windows/desktop_search_field.dart';
import '../../app/windows/desktop_window_chrome.dart';
import '../../core/platform/windows_desktop.dart';
import '../models/track.dart';
import 'beta_glass_controls.dart';
import 'collection_header_chrome.dart';
import 'track_artwork.dart';

/// Uses the same rounded, heavier magnifier wherever this collection is opened.
const musicSearchIcon = Icons.search_rounded;

class CollectionTrackSearch extends StatelessWidget {
  const CollectionTrackSearch({
    required this.tracks,
    required this.onSelected,
    this.loadAll,
    super.key,
  });
  final List<Track> tracks;
  final ValueChanged<Track> onSelected;
  final Future<List<Track>> Function()? loadAll;

  @override
  Widget build(BuildContext context) {
    if (isWindowsDesktop) {
      return InlineCollectionSearch(
        tracks: tracks,
        loadAll: loadAll,
        builder: (context, field, matches, searching, pending, error, retry) =>
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                field,
                if (searching)
                  if (pending)
                    (isWindowsDesktop
                        ? const Center(
                            child: MusicActivityIndicator.windows(radius: 8),
                          )
                        : const LinearProgressIndicator())
                  else if (error)
                    TextButton(onPressed: retry, child: const Text('搜索失败，点击重试'))
                  else if (matches.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('没有匹配的歌曲'),
                    )
                  else
                    LimitedBox(
                      maxHeight: 218,
                      child: ListView.builder(
                        padding: EdgeInsets.zero,
                        primary: false,
                        shrinkWrap: true,
                        itemCount: matches.length,
                        itemBuilder: (context, index) {
                          final track = matches[index];
                          return ListTile(
                            dense: true,
                            leading: TrackArtwork(
                              track: track,
                              width: 32,
                              height: 32,
                            ),
                            title: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => onSelected(track),
                          );
                        },
                      ),
                    ),
              ],
            ),
      );
    }
    return CollectionSearchControl(
      onPressed: tracks.isEmpty
          ? null
          : () async {
              final complete = loadAll == null ? null : Future.sync(loadAll!);
              final reduced = MediaQuery.disableAnimationsOf(context);
              final selection = await Navigator.of(context).push<Track>(
                PageRouteBuilder<Track>(
                  transitionDuration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 170),
                  reverseTransitionDuration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 130),
                  pageBuilder: (_, _, _) => DesktopTitleBarInset(
                    child: _CollectionSearchPage(tracks, complete),
                  ),
                  transitionsBuilder: (context, animation, secondary, child) =>
                      // Keep an opaque canvas present on every frame. Only the
                      // search controls and results move over this fixed surface.
                      ColoredBox(
                        color: Theme.of(context).colorScheme.surface,
                        child: SlideTransition(
                          position:
                              Tween(
                                    begin: const Offset(0, .025),
                                    end: Offset.zero,
                                  )
                                  .chain(CurveTween(curve: Curves.easeOutCubic))
                                  .animate(animation),
                          child: child,
                        ),
                      ),
                ),
              );
              if (selection != null && context.mounted) onSelected(selection);
            },
    );
  }
}

typedef InlineCollectionSearchBuilder =
    Widget Function(
      BuildContext context,
      Widget field,
      List<Track> matches,
      bool searching,
      bool pending,
      bool error,
      VoidCallback retry,
    );

/// Searches the page's own collection, using its complete snapshot on demand.
class InlineCollectionSearch extends StatefulWidget {
  const InlineCollectionSearch({
    required this.tracks,
    required this.builder,
    this.loadAll,
    super.key,
  });

  final List<Track> tracks;
  final Future<List<Track>> Function()? loadAll;
  final InlineCollectionSearchBuilder builder;

  @override
  State<InlineCollectionSearch> createState() => _InlineCollectionSearchState();
}

class _InlineCollectionSearchState extends State<InlineCollectionSearch> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  Future<List<Track>>? _complete;

  void _search(String value) {
    setState(() {
      if (value.trim().isEmpty) {
        _complete = null;
      } else if (widget.loadAll != null) {
        _complete ??= Future.sync(widget.loadAll!);
      }
    });
  }

  void _retry() {
    _complete = null;
    _search(_text.text);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _text.text.trim().toLowerCase();
    final field = CallbackShortcuts(
      bindings: {DesktopSearchField.shortcut: _focus.requestFocus},
      child: DesktopSearchField(
        controller: _text,
        focus: _focus,
        hint: '在曲目中搜索',
        expanded: true,
        capsule: true,
        showSubmit: false,
        onChanged: _search,
        onSubmitted: _search,
        onClear: () {
          _text.clear();
          _search('');
        },
      ),
    );
    return FutureBuilder<List<Track>>(
      future: _complete,
      builder: (context, snapshot) {
        final searching = query.isNotEmpty;
        final items = searching && _complete != null
            ? snapshot.data ?? widget.tracks
            : widget.tracks;
        final matches = searching
            ? filterCollectionTracks(items, query)
            : items;
        return widget.builder(
          context,
          field,
          matches,
          searching,
          searching &&
              _complete != null &&
              snapshot.connectionState == ConnectionState.waiting,
          searching && _complete != null && snapshot.hasError,
          _retry,
        );
      },
    );
  }
}

List<Track> filterCollectionTracks(List<Track> tracks, String query) {
  final terms = query.toLowerCase().trim().split(RegExp(r'\s+'));
  return tracks
      .where((track) {
        final fields = '${track.title} ${track.artist} ${track.album}'
            .toLowerCase();
        return terms.every(fields.contains);
      })
      .toList(growable: false);
}

class CollectionSearchControl extends StatelessWidget {
  const CollectionSearchControl({required this.onPressed, super.key});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: BetaGlassButton(
      label: '在曲目中搜索',
      height: CollectionHeaderMetrics.searchHeight,
      borderRadius: 22,
      horizontalPadding: 14,
      onPressed: onPressed,
      child: const Row(
        children: [
          Icon(musicSearchIcon, size: 22),
          SizedBox(width: 8),
          Expanded(child: Text('在曲目中搜索', maxLines: 1)),
        ],
      ),
    ),
  );
}

class _CollectionSearchPage extends StatefulWidget {
  const _CollectionSearchPage(this.tracks, this.fullCollection);
  final List<Track> tracks;
  final Future<List<Track>>? fullCollection;

  @override
  State<_CollectionSearchPage> createState() => _CollectionSearchPageState();
}

class _CollectionSearchPageState extends State<_CollectionSearchPage> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                const BetaGlassBackButton(),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _query,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: '歌曲或歌手',
                      prefixIcon: const Icon(musicSearchIcon),
                      suffixIcon: _query.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空搜索',
                              onPressed: () => setState(_query.clear),
                              icon: const Icon(Icons.close_rounded),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _rows(context)),
        ],
      ),
    ),
  );

  Widget _rows(BuildContext context) {
    if (widget.fullCollection == null) return _matchingRows(widget.tracks);
    return FutureBuilder<List<Track>>(
      future: widget.fullCollection,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _matchingRows(widget.tracks, message: '完整曲目读取失败，显示已加载曲目');
        }
        return _matchingRows(
          snapshot.data ?? widget.tracks,
          message: snapshot.connectionState == ConnectionState.waiting
              ? '正在读取完整曲目'
              : null,
        );
      },
    );
  }

  Widget _matchingRows(List<Track> tracks, {String? message}) {
    final needle = _query.text.trim().toLowerCase();
    final matches = needle.isEmpty
        ? tracks
        : tracks
              .where(
                (track) =>
                    track.title.toLowerCase().contains(needle) ||
                    track.artist.toLowerCase().contains(needle),
              )
              .toList();
    if (matches.isEmpty) return Center(child: Text(message ?? '没有匹配的曲目'));
    return ListView.builder(
      itemCount: matches.length + (message == null ? 0 : 1),
      itemBuilder: (context, index) {
        if (message != null && index == 0) {
          return ListTile(title: Text(message));
        }
        final track = matches[index - (message == null ? 0 : 1)];
        return ListTile(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: TrackArtwork(track: track, width: 38, height: 38),
          ),
          title: Text(
            track.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            track.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => Navigator.of(context).pop(track),
        );
      },
    );
  }
}
