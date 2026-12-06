import '../../features/themes/glass_rendering_mode.dart';
import '../../features/themes/glass_interaction.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/physics.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassRendererScope;
import 'beta_page_route_observer.dart';
import 'beta_swipe_pages.dart';
import 'beta_tab_motion.dart';
import '../../features/themes/theme_pack/theme_pack_motion.dart';
import '../../app/windows/desktop_page_motion.dart';
import '../../core/platform/windows_desktop.dart';

/// Nested branch routes remain current in their own Navigator. This additional
/// visibility signal prevents a retained tab from owning the active search bar.
class BetaTabVisibility extends InheritedWidget {
  const BetaTabVisibility({
    required this.visible,
    bool? selected,
    this.motionSettled = true,
    this.location,
    required super.child,
    super.key,
  }) : selected = selected ?? visible;
  final bool visible;
  final bool selected;
  final bool motionSettled;
  final String? location;
  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<BetaTabVisibility>()
          ?.visible ??
      true;

  /// The selected tab may be covered by an opaque platform selector while
  /// preparing its first frame. Unselected branches do not need that work.
  static bool selectedOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<BetaTabVisibility>()
          ?.selected ??
      true;

  static bool settledOf(BuildContext context) {
    final visibility = context
        .dependOnInheritedWidgetOfExactType<BetaTabVisibility>();
    return visibility == null ||
        (visibility.visible && visibility.motionSettled);
  }

  @override
  bool updateShouldNotify(BetaTabVisibility oldWidget) =>
      visible != oldWidget.visible ||
      selected != oldWidget.selected ||
      // Hidden consumers already see false from the visibility queries.
      // Their location/settling changes become relevant when selected again;
      // broadcasting them now rebuilt every previously visited tab per switch.
      (visible &&
          (motionSettled != oldWidget.motionSettled ||
              location != oldWidget.location));
}

/// Keeps visited branches while moving only their paint transforms. Ordinary
/// shortcuts use two endpoints. A burst retains any already visible tile until
/// it leaves the viewport; a new destination enters from outside the viewport,
/// so selecting a third tab cannot replace a partly visible page in one frame.
class BetaRootTabViewport extends StatefulWidget {
  const BetaRootTabViewport({
    required this.index,
    required this.children,
    this.locations,
    this.onMotionChanged,
    super.key,
  });
  final int index;
  final List<Widget> children;
  final List<String>? locations;
  final ValueChanged<bool>? onMotionChanged;
  @override
  State<BetaRootTabViewport> createState() => BetaRootTabViewportState();
}

/// Read-only presentation state also lets diagnostics verify the painted
/// endpoint instead of treating a successful route request as a rendered page.
class BetaRootTabViewportState extends State<BetaRootTabViewport>
    with SingleTickerProviderStateMixin {
  late final _geometry = BetaTabMotion(widget.index);
  late final _visited = <int>{widget.index};
  late final _controller = AnimationController.unbounded(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    value: 1,
  )..addStatusListener(_status);

  double get _progress => _controller.value;
  int get selectedIndex => widget.index;
  bool get motionSettled => !_controller.isAnimating;
  Set<int> get paintedIndices => isWindowsDesktop
      ? {widget.index}
      : {
          for (final entry in _geometry.positions(_progress).entries)
            if (entry.value.abs() < 1) entry.key,
        };
  GlassInteraction? _interaction;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final activity = GlassInteractionScope.of(context);
    if (activity == _interaction) return;
    _interaction?.setMoving(this, false);
    _interaction = activity;
    activity?.setMoving(this, _controller.isAnimating);
  }

  void _reportMotion(bool moving) {
    _interaction?.setMoving(this, moving);
    widget.onMotionChanged?.call(moving);
  }

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() {
        if (!isWindowsDesktop) {
          _geometry.settle();
        }
      });
      _reportMotion(false);
    }
  }

  @override
  void didUpdateWidget(covariant BetaRootTabViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (isWindowsDesktop) {
      _retargetDesktop();
      return;
    }
    final duration = PlayerMotionPolicy.durationOf(
      context,
      const Duration(milliseconds: 360),
    );
    _controller.duration = duration;
    final interrupted = _controller.isAnimating;
    // Every tile moves as one strip. Preserve its actual screen velocity when
    // retargeting instead of restarting an ease-in curve at zero velocity.
    final velocity = _geometry.distance * _controller.velocity;
    _geometry.retarget(widget.index, _progress);
    _visited.add(widget.index);
    _reportMotion(true);
    if (duration == Duration.zero) {
      _controller.stop();
      _geometry.settle();
    } else {
      _controller.stop();
      _controller.value = 0;
      if (interrupted && _geometry.distance.abs() > .000001) {
        final safeVelocity = _geometry.safeVelocity(velocity);
        _controller.animateWith(
          SpringSimulation(
            const SpringDescription(mass: 1, stiffness: 400, damping: 40),
            0,
            1,
            safeVelocity / _geometry.distance,
            tolerance: const Tolerance(distance: .0001, velocity: .001),
          ),
        );
      } else if (_geometry.distance.abs() > .000001) {
        _controller.animateTo(
          1,
          duration: duration,
          curve: Curves.easeInOutCubic,
        );
      } else {
        _geometry.settle();
      }
    }
    if (!_controller.isAnimating) _reportMotion(false);
  }

  void _retargetDesktop() {
    final next = widget.index;
    final duration = PlayerMotionPolicy.durationOf(
      context,
      desktopPageEntrance,
    );
    _visited.add(next);
    _controller.stop();
    if (duration == Duration.zero) {
      _controller.value = 1;
      _reportMotion(false);
      return;
    }
    _controller.value = 0;
    _reportMotion(true);
    _controller.animateTo(1, duration: duration);
  }

  @override
  void dispose() {
    _interaction?.setMoving(this, false);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final routes = BetaPageRouteObserver.maybeOf(context);
    return routes == null
        ? _viewport(context, null)
        : ListenableBuilder(
            listenable: routes,
            builder: (context, _) => _viewport(context, routes),
          );
  }

  Widget _viewport(BuildContext context, BetaPageRouteObserver? routes) {
    final current =
        routes?.isTopPage(ModalRoute.of(context)) ??
        (ModalRoute.isCurrentOf(context) ?? true);
    if (isWindowsDesktop) return _desktopViewport(current);
    return ClipRect(
      key: const ValueKey('beta-root-tab-viewport'),
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (var i = 0; i < widget.children.length; i++)
            if (_visited.contains(i))
              KeyedSubtree(
                key: ValueKey(i),
                child: Offstage(
                  offstage: !_geometry.contains(i),
                  child: _TabPaintMotion(
                    animation: _geometry.contains(i)
                        ? _controller
                        : kAlwaysCompleteAnimation,
                    geometry: _geometry,
                    index: i,
                    // Keep the actual page below a stable paint boundary.
                    // Motion changes its transform, not its widget/layout tree.
                    child: RepaintBoundary(
                      child: _RetainedTab(
                        painted: _geometry.contains(i),
                        selected: widget.index == i,
                        visible: current && widget.index == i,
                        motionSettled: motionSettled,
                        location: widget.locations?[i],
                        child: widget.children[i],
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _desktopViewport(bool current) => ClipRect(
    key: const ValueKey('desktop-root-tab-viewport'),
    child: Stack(
      fit: StackFit.expand,
      children: [
        // Keep each tab's scroll position, but always paint just the selected
        // pane. Rapid retargets therefore cannot expose an older page.
        for (final i in _visited)
          Offstage(
            key: ValueKey(i),
            offstage: widget.index != i,
            child: DesktopPageMotion(
              animation: widget.index == i
                  ? _controller
                  : kAlwaysCompleteAnimation,
              child: RepaintBoundary(
                child: _RetainedTab(
                  painted: widget.index == i,
                  selected: widget.index == i,
                  visible: current && widget.index == i,
                  motionSettled: motionSettled,
                  location: widget.locations?[i],
                  child: widget.children[i],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Transform changes belong to painting. Updating Transform widgets through
/// AnimatedBuilder also ran two element update paths per tick; keeping the
/// matrix here preserves live glass's applyPaintTransform queries and hit tests
/// without rebuilding or laying out either retained page during motion.
class _TabPaintMotion extends SingleChildRenderObjectWidget {
  const _TabPaintMotion({
    required this.animation,
    required this.geometry,
    required this.index,
    required super.child,
  });
  final Animation<double> animation;
  final BetaTabMotion geometry;
  final int index;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTabPaintMotion(animation, geometry, index);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTabPaintMotion renderObject,
  ) => renderObject.update(animation, geometry, index);
}

class _RenderTabPaintMotion extends RenderProxyBox {
  _RenderTabPaintMotion(this.animation, this.geometry, this.index);
  Animation<double> animation;
  BetaTabMotion geometry;
  int index;
  double? _paintedDx;
  Offset _paintOrigin = Offset.zero;
  final _translation = LayerHandle<OffsetLayer>();
  final _pageClip = LayerHandle<ClipRectLayer>();
  double get _dx => geometry.position(index, animation.value) * size.width;
  bool _intersectsViewport(double dx) => dx.abs() < size.width;

  void _changed() {
    if (hasSize) {
      final dx = _dx;
      if (dx == _paintedDx ||
          (_paintedDx == null && !_intersectsViewport(dx))) {
        return;
      }
      final translation = _translation.layer;
      if (translation != null &&
          translation.attached &&
          dx != 0 &&
          _intersectsViewport(dx)) {
        // The existing motion layer can schedule a new scene directly.
        // The tab needs no additional repaint boundary when it is at rest.
        translation.offset = _paintOrigin.translate(dx, 0);
        _paintedDx = dx;
        owner?.requestVisualUpdate();
        markNeedsSemanticsUpdate();
        return;
      }
    }
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  void update(Animation<double> next, BetaTabMotion motion, int tab) {
    if (animation != next) {
      if (attached) animation.removeListener(_changed);
      animation = next;
      if (attached) animation.addListener(_changed);
    }
    geometry = motion;
    index = tab;
    _changed();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    animation.addListener(_changed);
  }

  @override
  void detach() {
    animation.removeListener(_changed);
    _paintedDx = null;
    super.detach();
  }

  @override
  void dispose() {
    _releaseMotionLayers();
    super.dispose();
  }

  void _releaseMotionLayers() {
    _translation.layer = null;
    _pageClip.layer = null;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(_dx, 0, 0, 1);
  @override
  void paint(PaintingContext context, Offset offset) {
    final dx = _dx;
    if (child == null || !_intersectsViewport(dx)) {
      _paintedDx = null;
      _releaseMotionLayers();
      return;
    }
    _paintedDx = dx;
    if (dx == 0) {
      _releaseMotionLayers();
      super.paint(context, offset);
      return;
    }
    // A fixed local page clip and the outer viewport clip intersect at the
    // visible strip. Only the translation changes between animation frames,
    // so moving the page can retain its clip and painted layer subtree.
    final translation = _translation.layer ??= OffsetLayer();
    _paintOrigin = offset;
    translation.offset = offset.translate(dx, 0);
    context.pushLayer(translation, _paintClippedPage, Offset.zero);
  }

  void _paintClippedPage(PaintingContext context, Offset offset) {
    _pageClip.layer = context.pushClipRect(
      true,
      offset,
      Offset.zero & size,
      super.paint,
      oldLayer: _pageClip.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      child != null &&
      _intersectsViewport(_dx) &&
      result.addWithPaintOffset(
        offset: Offset(_dx, 0),
        position: position,
        hitTest: (result, local) => child!.hitTest(result, position: local),
      );
}

class _RetainedTab extends StatefulWidget {
  const _RetainedTab({
    required this.painted,
    required this.selected,
    required this.visible,
    required this.motionSettled,
    required this.child,
    this.location,
  });
  final bool painted;
  final bool selected;
  final bool visible;
  final bool motionSettled;
  final Widget child;
  final String? location;
  @override
  State<_RetainedTab> createState() => _RetainedTabState();
}

class _RetainedTabState extends State<_RetainedTab> {
  final _opticalMotion = ValueNotifier(false);
  GlassRendererScope? _renderer;
  ValueListenable<bool>? _liveMotion;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _renderer = context
        .dependOnInheritedWidgetOfExactType<GlassRendererScope>();
    _connectOpticalMotion();
  }

  @override
  void didUpdateWidget(covariant _RetainedTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.painted != widget.painted) _connectOpticalMotion();
  }

  void _connectOpticalMotion() {
    final next = widget.painted ? _renderer?.interaction : null;
    if (identical(next, _liveMotion)) return;
    _liveMotion?.removeListener(_updateOpticalMotion);
    _liveMotion = next;
    next?.addListener(_updateOpticalMotion);
    _updateOpticalMotion();
  }

  void _updateOpticalMotion() {
    // Offstage tabs retain their material until they can be painted. Avoid
    // replacing glass wrappers in every visited page on each scroll or tap.
    if (_liveMotion case final motion?) _opticalMotion.value = motion.value;
  }

  @override
  void dispose() {
    _liveMotion?.removeListener(_updateOpticalMotion);
    _opticalMotion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final renderer = _renderer;
    final page = renderer?.interaction == null
        ? widget.child
        : GlassRendererScope(
            performance: renderer!.performance,
            interaction: _opticalMotion,
            child: widget.child,
          );
    return BetaTabVisibility(
      selected: widget.selected,
      visible: widget.visible,
      motionSettled: widget.motionSettled,
      location: widget.location,
      child: NotificationListener<ScrollNotification>(
        onNotification: (event) {
          if (event.metrics.axis != Axis.vertical) return false;
          if (!widget.visible) return true;
          ThemePackMotionScope.reportScroll(context, event);
          // Relay only the active branch's own vertical scroll to the capsule.
          if (event.depth == 0) {
            BetaActivePageScrollNotification(event).dispatch(context);
          }
          return true;
        },
        child: TickerMode(
          enabled: widget.visible,
          child: ExcludeFocus(
            excluding: !widget.visible,
            child: ExcludeSemantics(
              excluding: !widget.visible,
              child: IgnorePointer(ignoring: !widget.visible, child: page),
            ),
          ),
        ),
      ),
    );
  }
}
