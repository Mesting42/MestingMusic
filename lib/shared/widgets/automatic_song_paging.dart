import 'package:flutter/material.dart';
import 'song_list_tools.dart';
import '../../core/performance/scroll_prefetch_policy.dart';

/// Prefetch near the end and fill an initially short viewport. The owning
/// repository/controller still owns pagination, errors and account generations.
class AutomaticSongPaging extends StatefulWidget {
  const AutomaticSongPaging({
    required this.enabled,
    required this.onLoadMore,
    required this.child,
    this.fillInitialViewport = true,
    this.songListId,
    this.requireBookmarkMembership = false,
    this.songListBottom,
    this.skipDistantTop = false,
    super.key,
  });
  final bool enabled;
  final Future<void> Function() onLoadMore;
  final Widget child;
  final String? songListId;
  final bool requireBookmarkMembership;
  final double? songListBottom;
  final bool skipDistantTop;

  /// Detail pages that prepare a complete first screen can wait for an actual
  /// scroll before requesting another batch. Existing catalogue behavior is
  /// unchanged unless the owner explicitly opts out of layout-time filling.
  final bool fillInitialViewport;
  @override
  State<AutomaticSongPaging> createState() => _AutomaticSongPagingState();
}

class _AutomaticSongPagingState extends State<AutomaticSongPaging> {
  ScrollMetrics? _metrics;
  bool _scheduled = false, _inFlight = false;
  final _clock = Stopwatch()..start();
  final _prefetch = ScrollPrefetchPolicy();
  void _schedule() {
    if (_scheduled ||
        !widget.enabled ||
        _inFlight ||
        _metrics == null ||
        _metrics!.extentAfter >
            _prefetch.distance(_metrics!.viewportDimension) ||
        !TickerMode.valuesOf(context).enabled) {
      return;
    }
    _scheduled = true;
    // Most scroll frames are far from the next-page boundary. Decide before
    // queuing work, not after every drag/fling frame has already scheduled it.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _scheduled = false;
      if (!mounted ||
          !TickerMode.valuesOf(context).enabled ||
          !widget.enabled ||
          _inFlight ||
          _metrics == null ||
          _metrics!.extentAfter >
              _prefetch.distance(_metrics!.viewportDimension)) {
        return;
      }
      _inFlight = true;
      final started = _clock.elapsed;
      try {
        await widget.onLoadMore();
      } finally {
        _inFlight = false;
        _prefetch.completed(_clock.elapsed - started);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  // New content emits fresh ScrollMetricsNotification after layout. An enabled
  // flag changing during rebuild must not reuse the old short-list geometry
  // and accidentally request another page before the new extent is measured.

  @override
  Widget build(BuildContext context) => SongListTools(
    listId: widget.songListId,
    requireBookmarkMembership: widget.requireBookmarkMembership,
    bottom: widget.songListBottom,
    skipDistantTop: widget.skipDistantTop,
    loadMore: widget.onLoadMore,
    hasMore: widget.enabled,
    child: NotificationListener<ScrollMetricsNotification>(
      onNotification: (event) {
        if (event.depth == 0 && event.metrics.axis == Axis.vertical) {
          _metrics = event.metrics;
          if (widget.fillInitialViewport) _schedule();
        }
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (event) {
          if (event.depth == 0 && event.metrics.axis == Axis.vertical) {
            _metrics = event.metrics;
            _prefetch.observe(event.metrics.pixels, _clock.elapsed);
            if (widget.fillInitialViewport ||
                event is ScrollUpdateNotification &&
                    (event.scrollDelta ?? 0) > 0) {
              _schedule();
            }
          }
          return false;
        },
        child: widget.child,
      ),
    ),
  );
}
