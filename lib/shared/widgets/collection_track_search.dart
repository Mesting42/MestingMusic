import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show MatrixUtils, RenderAbstractViewport;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../models/track.dart';
import 'beta_glass_action.dart';
import 'beta_glass_controls.dart';
import 'beta_glass_rendering.dart';
import 'beta_text_editing.dart';
import 'collection_header_chrome.dart';
import 'music_skeleton_reveal.dart';
import 'track_artwork.dart';

const musicSearchIcon = Icons.search_rounded;

/// Searches the collection from its header. Its owner still decides whether
/// and how a selected result enters the playback queue.
class CollectionTrackSearch extends StatefulWidget {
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
  State<CollectionTrackSearch> createState() => _CollectionTrackSearchState();
}

class _CollectionTrackSearchState extends State<CollectionTrackSearch> {
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'Collection search');
  Future<List<Track>>? _wholeCollection;

  Future<List<Track>>? _loadAll() {
    final load = widget.loadAll;
    if (load == null) return null;
    final future = Future.sync(load);
    // A synchronous loader failure can arrive before FutureBuilder mounts.
    unawaited(future.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    return future;
  }

  void _search(String value) {
    setState(() {
      if (value.trim().isEmpty) {
        _wholeCollection = null;
      } else {
        // A typing session shares a single full-list read across keystrokes.
        _wholeCollection ??= _loadAll();
      }
    });
  }

  void _clear() {
    setState(() {
      _text.clear();
      _wholeCollection = null;
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = _text.text.trim().toLowerCase().split(RegExp(r'\s+'));
    return CollectionSearchField(
      controller: _text,
      focusNode: _focus,
      onChanged: _search,
      onClear: _clear,
      onSubmitted: (_) => _focus.unfocus(),
      results: words.first.isEmpty
          ? null
          : FutureBuilder<List<Track>>(
              future: _wholeCollection,
              builder: (context, snapshot) {
                final tracks = snapshot.data ?? widget.tracks;
                final matches = tracks.where((track) {
                  final text = '${track.title} ${track.artist} ${track.album}';
                  return words.every(text.toLowerCase().contains);
                }).toList();
                return CollectionSearchResults(
                  matches: matches,
                  loading: snapshot.connectionState == ConnectionState.waiting,
                  onRetry: snapshot.hasError
                      ? () => setState(() {
                          _wholeCollection = _loadAll();
                        })
                      : null,
                  onSelected: (track) {
                    _focus.unfocus();
                    _clear();
                    widget.onSelected(track);
                  },
                );
              },
            ),
    );
  }
}

/// Scrolling, empty and retry states all live inside the same result panel.
class CollectionSearchResults extends StatelessWidget {
  const CollectionSearchResults({
    required this.matches,
    required this.onSelected,
    this.loading = false,
    this.onRetry,
    this.retryLabel = '仅显示已加载曲目，点击重试',
    this.onLoadMore,
    super.key,
  });

  final List<Track> matches;
  final ValueChanged<Track> onSelected;
  final bool loading;
  final VoidCallback? onRetry, onLoadMore;
  final String retryLabel;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (loading)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Center(
            child: BetaActivityIndicator(label: '正在搜索曲目', independent: true),
          ),
        ),
      Flexible(
        child: ListView.builder(
          key: const ValueKey('inline-collection-search-results'),
          primary: false,
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount:
              matches.length +
              (onRetry != null || onLoadMore != null || matches.isEmpty
                  ? 1
                  : 0),
          itemBuilder: (context, index) {
            if (index == matches.length) {
              if (onRetry != null) {
                return TextButton(onPressed: onRetry, child: Text(retryLabel));
              }
              if (loading) return const SizedBox.shrink();
              if (onLoadMore != null) {
                return TextButton(
                  onPressed: onLoadMore,
                  child: const Text('加载更多匹配曲目'),
                );
              }
              return const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Text('没有匹配的曲目'),
              );
            }
            final track = matches[index];
            return ListTile(
              visualDensity: VisualDensity.compact,
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: TrackArtwork(track: track, width: 38, height: 38),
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
  );
}

/// The same neutral glass, leading magnifier and height as the top search
/// control. The field itself owns focus in both its resting and editing states.
class CollectionSearchField extends StatefulWidget {
  const CollectionSearchField({
    required this.controller,
    required this.onChanged,
    required this.onClear,
    this.focusNode,
    this.onSubmitted,
    this.hint = '在曲目中搜索',
    this.results,
    this.onDismiss,
    this.inline = false,
    this.showShadow = true,
    super.key,
  }) : assert(!inline || results == null);

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final FocusNode? focusNode;
  final ValueChanged<String>? onSubmitted;
  final String hint;

  /// Results belonging to the page's own list need only an in-page editor.
  /// Its paint and hit testing then follow the page through tab transitions.
  final bool inline;

  /// Whether the search surface casts a shadow onto its surrounding page.
  final bool showShadow;

  final Widget? results;
  final VoidCallback? onDismiss;

  @override
  State<CollectionSearchField> createState() => _CollectionSearchFieldState();
}

class _CollectionSearchFieldState extends State<CollectionSearchField> {
  static const _surfaceRadius = 22.0;
  final _anchor = GlobalKey();
  final _overlay = OverlayPortalController(debugLabel: 'Collection search');
  final _tapGroup = Object();
  bool _showResults = false;

  @override
  void initState() {
    super.initState();
    // The editable stays in the same overlay element for its whole lifetime.
    // Switching parents during a resize would detach the active IME client.
    _overlay.show();
  }

  void _setVisible(bool visible) {
    if (!widget.inline && _showResults != visible) {
      setState(() => _showResults = visible);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    final extra = (scale.scale(16) - 16).clamp(0.0, 32.0);
    final fieldHeight = CollectionHeaderMetrics.searchHeight + extra;
    if (widget.inline) {
      // Inline pages keep the real editor under the transition. A paint-only
      // shadow outside the clipped glass works with every renderer.
      return DecoratedBox(
        key: const ValueKey('collection-inline-search-shadow'),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_surfaceRadius),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: Theme.of(context).brightness == Brightness.dark
                    ? .32
                    : .13,
              ),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: _surface(
          context,
          child: SizedBox(height: fieldHeight, child: _editor(context)),
        ),
      );
    }

    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _overlay,
      overlayLocation: OverlayChildLocation.rootOverlay,
      // Only the resting pill reserves layout. The rest grows over the page.
      child: SizedBox(
        key: _anchor,
        width: double.infinity,
        height: fieldHeight,
      ),
      overlayChildBuilder: (context, info) =>
          _glass(context, info, fieldHeight),
    );
  }

  Widget _glass(
    BuildContext context,
    OverlayChildLayoutInfo info,
    double fieldHeight,
  ) {
    final rect = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final view = View.of(context);
    final safeBottom =
        (view.viewInsets.bottom + view.viewPadding.bottom) /
        view.devicePixelRatio;
    // Root overlays escape every ancestor ClipRect. Reapply the intersection
    // of the actual scrolling viewports in overlay coordinates.
    var bounds = Offset.zero & info.overlaySize;
    final overlayBox = Overlay.of(
      context,
      rootOverlay: true,
    ).context.findRenderObject();
    RenderObject? ancestor = _anchor.currentContext?.findRenderObject();
    while (ancestor != null) {
      if (ancestor is RenderAbstractViewport &&
          ancestor is RenderBox &&
          (ancestor as RenderBox).hasSize) {
        bounds = bounds.intersect(
          MatrixUtils.transformRect(
            ancestor.getTransformTo(overlayBox),
            Offset.zero & (ancestor as RenderBox).size,
          ),
        );
      }
      ancestor = ancestor.parent;
    }
    final available =
        bounds.bottom.clamp(0.0, info.overlaySize.height - safeBottom) -
        rect.bottom -
        8;
    final results = widget.results;
    final visible =
        rect.top >= MediaQuery.viewPaddingOf(context).top &&
        rect.bottom <= info.overlaySize.height - safeBottom &&
        rect.right > 0 &&
        rect.left < info.overlaySize.width &&
        rect.overlaps(bounds) &&
        TickerMode.valuesOf(context).enabled;
    final expanded =
        visible && _showResults && results != null && available >= 32;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return ClipRect(
      clipper: _CollectionSearchViewportClip(bounds),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: rect.left,
            top: rect.top,
            width: rect.width,
            child: FadeTransition(
              opacity: MusicSkeletonReveal.pageOpacityOf(context),
              child: Offstage(
                offstage: !visible,
                child: TapRegion(
                  groupId: _tapGroup,
                  enabled: visible,
                  consumeOutsideTaps: expanded,
                  onTapOutside: (_) {
                    if (!expanded) return;
                    _setVisible(false);
                    widget.focusNode?.unfocus();
                    widget.onDismiss?.call();
                  },
                  child: _surface(
                    context,
                    expanded: expanded,
                    child: AnimatedSize(
                      alignment: Alignment.topCenter,
                      duration: reduced
                          ? Duration.zero
                          : const Duration(milliseconds: 240),
                      reverseDuration: reduced
                          ? Duration.zero
                          : const Duration(milliseconds: 190),
                      curve: Curves.easeOutCubic,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            height: fieldHeight,
                            child: _editor(context),
                          ),
                          _resultsTransition(
                            expanded ? results : null,
                            available,
                            reduced,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _surface(
    BuildContext context, {
    required Widget child,
    bool expanded = false,
  }) {
    final neutralGlass = betaNeutralActionGlass(context);
    final glass = widget.showShadow
        ? neutralGlass
        : neutralGlass.copyWith(shadow: const []);
    final surface = GlassContainer(
      key: const ValueKey('collection-search-glass'),
      useOwnLayer: true,
      quality: BetaGlassRendering.chromeOf(context),
      settings: BetaGlassRendering.tune(
        context,
        // Keep results readable when the overlay extends across artwork.
        expanded
            ? glass.copyWith(
                glassColor: Theme.of(
                  context,
                ).colorScheme.surface.withValues(alpha: .94),
              )
            : glass,
      ),
      shape: const LiquidRoundedRectangle(borderRadius: _surfaceRadius),
      child: Material(type: MaterialType.transparency, child: child),
    );
    if (widget.showShadow) return surface;
    // The full renderer adds a contact shadow outside the lens. Clip it
    // to the field's own outline while keeping refraction inside the pill.
    return ClipRRect(
      borderRadius: const BorderRadius.all(Radius.circular(_surfaceRadius)),
      child: surface,
    );
  }

  Widget _resultsTransition(Widget? results, double available, bool reduced) {
    return AnimatedSwitcher(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 160),
      reverseDuration: reduced
          ? Duration.zero
          : const Duration(milliseconds: 110),
      switchInCurve: Curves.easeOut,
      layoutBuilder: (current, outgoing) => Stack(
        clipBehavior: Clip.none,
        children: [
          // Only the incoming content determines height. Outgoing results
          // fade inside the shrinking glass without holding the panel open.
          for (final child in outgoing)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(child: ExcludeSemantics(child: child)),
            ),
          ?current,
        ],
      ),
      child: results == null
          ? const SizedBox.shrink()
          : ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: available.clamp(0.0, 260.0),
              ),
              child: Semantics(
                label: '曲目搜索结果',
                container: true,
                child: results,
              ),
            ),
    );
  }

  Widget _editor(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.controller,
        builder: (context, value, _) => TextField(
          groupId: _tapGroup,
          controller: widget.controller,
          focusNode: widget.focusNode,
          onChanged: (value) {
            widget.onChanged(value);
            _setVisible(value.trim().isNotEmpty);
          },
          onTap: () => _setVisible(widget.controller.text.trim().isNotEmpty),
          onSubmitted: widget.onSubmitted,
          textInputAction: TextInputAction.search,
          contextMenuBuilder: buildBetaEditingMenu,
          selectionControls: mestingTextSelectionControls,
          decoration: InputDecoration(
            constraints: const BoxConstraints(
              minHeight: CollectionHeaderMetrics.searchHeight,
            ),
            isDense: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            hintText: widget.hint,
            hintStyle: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
            ),
            contentPadding: const EdgeInsets.symmetric(
              vertical: 11,
              horizontal: 14,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 44,
              minHeight: 44,
            ),
            // A clear icon must fit the same field height as the magnifier.
            // Otherwise entering the first character nudges the cover down.
            suffixIconConstraints: const BoxConstraints.tightFor(
              width: 44,
              height: 44,
            ),
            prefixIcon: const Icon(musicSearchIcon, size: 22),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空搜索',
                    onPressed: () {
                      _setVisible(false);
                      widget.onClear();
                    },
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
          ),
        ),
      );
}

/// The overlay keeps the same editor mounted while its visible paint/hit area
/// follows scrolling. This avoids detaching an active Android IME connection.
class _CollectionSearchViewportClip extends CustomClipper<Rect> {
  const _CollectionSearchViewportClip(this.bounds);
  final Rect bounds;
  @override
  Rect getClip(Size size) => bounds;
  @override
  bool shouldReclip(_CollectionSearchViewportClip oldClipper) =>
      oldClipper.bounds != bounds;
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
