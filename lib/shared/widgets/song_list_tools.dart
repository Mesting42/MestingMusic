import '../../app/windows/windows_playback_dock_material.dart';
import '../../core/platform/windows_desktop.dart';
import 'song_list_bookmark_capsule.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../models/track.dart';
import '../models/song_list_memory.dart';
import '../models/song_list_sources.dart';
import 'beta_content_insets.dart';
import 'beta_glass_controls.dart';
import 'music_notice.dart';
import 'keyboard_visibility_builder.dart';
import 'song_list_scroll_motion.dart';

/// The app supplies identity/storage once. Standalone widgets and host tests
/// without an owner scope retain their original behavior and do no storage IO.
class SongListOwnerScope extends InheritedWidget {
  const SongListOwnerScope({
    required this.owner,
    required this.memory,
    required super.child,
    super.key,
  });
  final String owner;
  final SongListMemory memory;
  static SongListOwnerScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SongListOwnerScope>();
  @override
  bool updateShouldNotify(SongListOwnerScope old) =>
      owner != old.owner || memory != old.memory;
}

/// One overlay per actual scrollable list. Pagination stays with its existing
/// owner; a deliberate locate action may request more pages, never playback.
class SongListTools extends StatefulWidget {
  const SongListTools({
    required this.child,
    this.listId,
    this.loadMore,
    this.hasMore = false,
    this.bookmarkEnabled = true,
    this.requireBookmarkMembership = false,
    this.skipDistantTop = false,
    this.viewportController,
    this.bottom,
    super.key,
  });
  final Widget child;
  final String? listId;
  final Future<void> Function()? loadMore;
  final bool hasMore;

  /// Transient Up Next queues have no meaningful resume bookmark. Keep the
  /// surrounding list tools (including back-to-top) without storing a hint.
  final bool bookmarkEnabled;
  final bool requireBookmarkMembership;
  final bool skipDistantTop;

  /// Use the page's vertical viewport even when its last song row unmounts.
  final ScrollController? viewportController;
  final double? bottom;
  static _SongListToolsState? _of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SongListScope>()?.state;
  static bool contains(BuildContext context) => _of(context) != null;
  static void remember(BuildContext context, Track track) =>
      _of(context)?._remember(track);
  @override
  State<SongListTools> createState() => _SongListToolsState();
}

class _SongListToolsState extends State<SongListTools> {
  SongListOwnerScope? _owner;
  String _listId = '';
  final _rows = <_SongListEntryState>{};
  final _sources = SongListSources();
  final highlight = ValueNotifier<String?>(null);
  ScrollPosition? _position;
  Timer? _highlightTimer;
  bool _queued = false, _locating = false;
  int? _dismissed;
  int _epoch = 0;
  bool _showTop = false;

  ScrollPosition? get _topPosition => widget.viewportController == null
      ? _position
      : widget.viewportController!.positions.singleOrNull;

  bool get _shouldShowTop {
    final position = _topPosition;
    return position != null &&
        position.hasContentDimensions &&
        position.pixels - position.minScrollExtent >
            math.max(400, position.viewportDimension * .65);
  }

  @override
  void initState() {
    super.initState();
    widget.viewportController?.addListener(_positionChanged);
  }

  /// Only crossing the visibility threshold changes the floating controls.
  /// Pixel updates must not rebuild their live glass or rescan song sources.
  void _positionChanged() {
    if (_shouldShowTop != _showTop) _changed();
  }

  String? _logicalId() {
    if (widget.listId != null) return widget.listId;
    final route = ModalRoute.of(context)?.settings;
    if (route?.name?.isNotEmpty == true) return route!.name;
    if (route is Page && route.key is ValueKey) {
      return '${(route.key! as ValueKey).value}';
    }
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final owner = SongListOwnerScope.of(context);
    final id = _logicalId() ?? '';
    if (owner?.owner != _owner?.owner ||
        owner?.memory != _owner?.memory ||
        id != _listId) {
      _owner?.memory.removeListener(_changed);
      _owner = owner;
      _listId = id;
      _owner?.memory.addListener(_changed);
      _epoch++;
      _locating = false;
      _dismissed = null;
      _sources.clear();
      _rows.clear();
      _position?.removeListener(_positionChanged);
      _position = null;
      _showTop = false;
      _highlightTimer?.cancel();
      highlight.value = null;
    }
  }

  @override
  void didUpdateWidget(covariant SongListTools old) {
    super.didUpdateWidget(old);
    if (widget.listId != old.listId) didChangeDependencies();
    if (widget.viewportController != old.viewportController) {
      old.viewportController?.removeListener(_positionChanged);
      widget.viewportController?.addListener(_positionChanged);
    }
  }

  void _changed() {
    if (_queued || !mounted) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) setState(() => _showTop = _shouldShowTop);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _remember(Track track) {
    if (!widget.bookmarkEnabled || _owner == null || _listId.isEmpty) return;
    _owner!.memory.remember(_owner!.owner, _listId, track);
    _dismissed = null;
  }

  void _attach(_SongListEntryState row) {
    if (!row.mounted ||
        !row._active ||
        !TickerMode.valuesOf(row.context).enabled) {
      return;
    }
    _rows.add(row);
    final source = row.widget.tracks;
    if (source != null) {
      // One current snapshot per structural list section. A refresh/sort must
      // replace its old membership, while search's local/online sections can
      // coexist. Sliver identity stays stable as lazy rows are recycled.
      _sources.retain((key) => key is! RenderObject || key.attached);
      final changed = _sources.register(
        row.collectionAnchor ?? row.scrollPosition ?? this,
        source,
      );
      if (changed) _changed();
    }
    final position = row.scrollPosition;
    if (position != null && _position != position) {
      _position?.removeListener(_positionChanged);
      _position = position;
      position.addListener(_positionChanged);
      _changed();
    }
  }

  void _detach(_SongListEntryState row) {
    _rows.remove(row);
    if (_rows.isEmpty) {
      // A refresh/filter can remove the last scrollable completely. Never
      // leave the top action bound to its disposed ScrollPosition. Lazy jumps
      // reattach their new visible rows in the same frame as usual.
      _sources.clear();
      _position?.removeListener(_positionChanged);
      _position = null;
      _changed();
    }
  }

  List<Track> _tracks() => _sources.tracks;

  bool _current(int epoch) =>
      mounted && epoch == _epoch && TickerMode.valuesOf(context).enabled;
  Future<void> _locate(SongListBookmark bookmark) async {
    if (_locating || _owner == null) return;
    final epoch = _epoch;
    setState(() => _locating = true);
    final watch = Stopwatch()..start();
    try {
      // Each successful page must add candidates. Network errors, cancellation,
      // owner changes and a bounded attempt leave the stored record intact.
      var tracks = _tracks();
      while (_current(epoch) &&
          !tracks.any((t) => t.id == bookmark.trackId) &&
          widget.hasMore &&
          widget.loadMore != null &&
          watch.elapsed < const Duration(seconds: 60)) {
        final before = tracks.length;
        await widget.loadMore!();
        await WidgetsBinding.instance.endOfFrame;
        if (!_current(epoch)) return;
        tracks = _tracks();
        if (tracks.length <= before) break;
      }
      if (!mounted || !_current(epoch)) return;
      final index = tracks.indexWhere((t) => t.id == bookmark.trackId);
      if (index < 0) throw StateError('当前列表中暂未找到这首歌，可稍后继续定位');
      final position = _position;
      if (position == null || !position.hasContentDimensions) {
        throw StateError('当前列表尚未就绪，请重试');
      }
      double? destination() {
        if (!_current(epoch)) return null;
        final target = _rows
            .where(
              (r) =>
                  r.mounted &&
                  r.widget.track.id == bookmark.trackId &&
                  r.scrollPosition == position,
            )
            .firstOrNull;
        final box = target?.box;
        if (box != null) {
          return RenderAbstractViewport.maybeOf(
            box,
          )?.getOffsetToReveal(box, .35).offset;
        }
        // 懒列表尚未构建目标时，按当前真实行高预测同一个 .35 对齐点。
        // 此处已包含最终对齐偏移，不再先滚到行首再反向校正一段。
        final row = _rows
            .where(
              (r) => r.mounted && r.scrollPosition == position && r.box != null,
            )
            .firstOrNull;
        if (row == null) return null;
        final anchor = tracks.indexWhere((t) => t.id == row.widget.track.id);
        if (anchor < 0) return null;
        final anchorBox = row.box!;
        final reveal = RenderAbstractViewport.maybeOf(
          anchorBox,
        )?.getOffsetToReveal(anchorBox, .35).offset;
        return reveal == null
            ? null
            : reveal + (index - anchor) * anchorBox.size.height;
      }

      final reduced = MediaQuery.disableAnimationsOf(context);
      for (var attempt = 0; attempt < 14 && _current(epoch); attempt++) {
        final offset = destination();
        if (offset == null) break;
        await SongListScrollMotion.move(
          position,
          offset,
          reduceMotion: reduced,
          measuredTarget: destination,
          isCurrent: () => _current(epoch),
        );
        if (!_current(epoch)) return;
        await WidgetsBinding.instance.endOfFrame;
        if (!_current(epoch)) return;
        final target = _rows
            .where((r) => r.mounted && r.widget.track.id == bookmark.trackId)
            .firstOrNull;
        final finalOffset = destination();
        if (target != null &&
            finalOffset != null &&
            (finalOffset.clamp(
                          position.minScrollExtent,
                          position.maxScrollExtent,
                        ) -
                        position.pixels)
                    .abs() <
                1.5) {
          highlight.value = bookmark.trackId;
          _highlightTimer?.cancel();
          _highlightTimer = Timer(
            const Duration(seconds: 2),
            () => highlight.value = null,
          );
          return;
        }
      }
      throw StateError('歌曲已加载，当前未能完成定位，请重试');
    } catch (error) {
      if (mounted && _current(epoch)) {
        showMusicNotice(
          context,
          icon: CupertinoIcons.info_circle,
          title: '$error'.replaceFirst('Bad state: ', ''),
          message: '',
        );
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _locating = false);
    }
  }

  Future<void> _top() async {
    _cancelLocate();
    final position = _topPosition;
    if (position == null || !position.hasContentDimensions) return;
    await SongListScrollMotion.move(
      position,
      position.minScrollExtent,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      skipDistantTop: widget.skipDistantTop,
    );
  }

  void _cancelLocate() {
    // A deliberate user scroll or a new shortcut owns the viewport immediately.
    // An interrupted animateTo also completes its Future; the epoch prevents
    // the old locate loop from starting another animation or highlighting it.
    _epoch++;
    if (_locating && mounted) setState(() => _locating = false);
  }

  bool _userScroll(UserScrollNotification notification) {
    if (notification.direction != ScrollDirection.idle) _cancelLocate();
    return false;
  }

  @override
  void dispose() {
    _epoch++;
    _owner?.memory.removeListener(_changed);
    _position?.removeListener(_positionChanged);
    widget.viewportController?.removeListener(_positionChanged);
    _highlightTimer?.cancel();
    highlight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_owner == null || _listId.isEmpty) return widget.child;
    final bookmark = widget.bookmarkEnabled
        ? _owner!.memory.read(_owner!.owner, _listId)
        : null;
    final showHint =
        bookmark != null &&
        bookmark.updatedAt != _dismissed &&
        (!widget.requireBookmarkMembership ||
            _sources.find(bookmark.trackId) != null);
    final currentCover = showHint
        ? _sources.find(bookmark.trackId)?.coverAsset
        : null;
    final showTop = _showTop = _shouldShowTop;
    return _SongListScope(
      state: this,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) {
          if (widget.viewportController != null &&
              event.depth == 0 &&
              event.metrics.axis == Axis.vertical) {
            _positionChanged();
          }
          return false;
        },
        child: NotificationListener<UserScrollNotification>(
          onNotification: _userScroll,
          child: KeyboardVisibilityBuilder(
            builder: (context, keyboard) => LayoutBuilder(
              builder: (context, constraints) {
                if (!constraints.hasBoundedHeight) return widget.child;
                final bottom =
                    widget.bottom ??
                    (BetaContentInsets.musicBottomOf(context) + 10).clamp(
                      12.0,
                      math.max(12.0, constraints.maxHeight - 150),
                    );
                final width = math.min(
                  210.0,
                  math.max(100.0, constraints.maxWidth - 36),
                );
                final overlay = !keyboard && (showHint || showTop)
                    ? Positioned(
                        key: const ValueKey('song-list-tools'),
                        right: 18,
                        bottom: bottom,
                        width: width,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showTop)
                              BetaGlassButton(
                                key: const ValueKey('song-list-top'),
                                onPressed: _top,
                                width: 48,
                                height: 48,
                                horizontalPadding: 0,
                                label: '回到列表顶部',
                                child: const Icon(
                                  CupertinoIcons.arrow_up,
                                  size: 23,
                                ),
                              ),
                            if (showTop && showHint) const SizedBox(height: 8),
                            if (showHint)
                              SongListBookmarkCapsule(
                                title: bookmark.title,
                                cover: currentCover?.isNotEmpty == true
                                    ? currentCover!
                                    : bookmark.cover,
                                locating: _locating,
                                onLocate: () => _locate(bookmark),
                                onDismiss: () => setState(() {
                                  // Invalidate only the pending locate operation.
                                  _epoch++;
                                  _locating = false;
                                  _dismissed = bookmark.updatedAt;
                                }),
                              ),
                          ],
                        ),
                      )
                    : null;
                if (isWindowsDesktop) {
                  // Keep the list mounted when the overlay changes and sample
                  // only the corner directly underneath the resume capsule.
                  return WindowsPlaybackDockScene(
                    background: widget.child,
                    dock: Stack(children: [?overlay]),
                    dockClearance:
                        bottom + SongListBookmarkCapsule.heightOf(context),
                    captureEnabled: showHint && !keyboard,
                    captureWidth: width + 34,
                  );
                }
                return Stack(
                  fit: StackFit.passthrough,
                  children: [widget.child, ?overlay],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SongListScope extends InheritedWidget {
  const _SongListScope({required this.state, required super.child});
  final _SongListToolsState state;
  @override
  bool updateShouldNotify(_SongListScope old) => state != old.state;
}

/// Rows report their real scroll context without changing layout, playback or
/// long-press actions. Only a deliberately located song receives a temporary
/// background; scrolling does not subscribe every row to offset updates.
class SongListEntry extends StatefulWidget {
  const SongListEntry({
    required this.track,
    required this.child,
    this.tracks,
    super.key,
  });
  final Track track;
  final List<Track>? tracks;
  final Widget child;
  @override
  State<SongListEntry> createState() => _SongListEntryState();
}

class _SongListEntryState extends State<SongListEntry> {
  _SongListToolsState? _scope;
  bool _active = true;
  bool _registrationQueued = false;
  int? _sourceLength;
  ScrollPosition? _scrollPosition;
  RenderObject? _anchor;
  RenderBox? get box {
    final render = context.findRenderObject();
    return render is RenderBox && render.attached && render.hasSize
        ? render
        : null;
  }

  RenderObject? get collectionAnchor {
    if (_anchor?.attached == true) return _anchor;
    RenderObject? render = context.findRenderObject();
    while (render != null) {
      if (render is RenderSliver) return _anchor = render;
      render = render.parent;
    }
    return null;
  }

  ScrollPosition? get scrollPosition => _scrollPosition;

  void _register() {
    _sourceLength = widget.tracks?.length;
    if (_registrationQueued) return;
    _registrationQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _registrationQueued = false;
      if (!mounted || !_active) return;
      _scope?._attach(this);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope?._detach(this);
    _scope = context
        .dependOnInheritedWidgetOfExactType<_SongListScope>()
        ?.state;
    var scrollable = _scope == null
        ? null
        : Scrollable.maybeOf(context, axis: Axis.vertical);
    while (scrollable != null &&
        !scrollable.position.physics.allowUserScrolling) {
      scrollable = Scrollable.maybeOf(scrollable.context, axis: Axis.vertical);
    }
    _scrollPosition = scrollable?.position;
    _register();
  }

  @override
  void didUpdateWidget(covariant SongListEntry old) {
    super.didUpdateWidget(old);
    if (!identical(old.tracks, widget.tracks) ||
        _sourceLength != widget.tracks?.length) {
      _register();
    }
  }

  @override
  void deactivate() {
    _active = false;
    _anchor = null;
    _scope?._detach(this);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
    _register();
  }

  @override
  void dispose() {
    _scope?._detach(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _scope == null
      ? widget.child
      : ValueListenableBuilder<String?>(
          valueListenable: _scope!.highlight,
          child: widget.child,
          builder: (context, id, child) => ColoredBox(
            color: id == widget.track.id
                ? Theme.of(context).colorScheme.primary.withValues(alpha: .12)
                : Colors.transparent,
            child: child,
          ),
        );
}
