import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'beta_entrance_readiness.dart';
import 'beta_root_tab_viewport.dart';

/// One idle-only sweep belongs to the scrolling surface. Individual image
/// slots register their bounds and never allocate their own animation ticker.
class ArtworkLoadingScope extends StatefulWidget {
  const ArtworkLoadingScope({
    required this.child,
    this.revealArtwork = false,
    super.key,
  });
  final Widget child;
  final bool revealArtwork;

  static bool canReveal(BuildContext context) {
    final host = context.dependOnInheritedWidgetOfExactType<_LoadingHost>();
    return host?.state?.idle ?? true;
  }

  static bool revealsArtworkOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_LoadingHost>()
          ?.revealArtwork ??
      false;

  /// The outgoing slot travels under the completion sweep as a static base.
  static Widget staticSlots(Widget child) => _LoadingHost(child: child);

  @override
  State<ArtworkLoadingScope> createState() => _ArtworkLoadingScopeState();
}

class _ArtworkLoadingScopeState extends State<ArtworkLoadingScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  final _slots = <_ArtworkLoadingSlotState>{};
  final _path = Path();
  final _skeletonPath = Path();
  final _scrolls = <BuildContext?>{};
  Timer? _idleTimer;
  bool _played = false, _repeatVisibleSkeleton = false;
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..addStatusListener(_sweepStatus);
  }

  bool get idle =>
      _scrolls.isEmpty &&
      TickerMode.valuesOf(context).enabled &&
      BetaEntranceReadiness.of(context) &&
      BetaTabVisibility.settledOf(context) &&
      _route?.isCurrent != false &&
      _route?.animation?.isCompleted != false &&
      _route?.secondaryAnimation?.isDismissed != false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_route != route) {
      _route?.animation?.removeStatusListener(_routeChanged);
      _route?.secondaryAnimation?.removeStatusListener(_routeChanged);
      _route = route;
      route?.animation?.addStatusListener(_routeChanged);
      route?.secondaryAnimation?.addStatusListener(_routeChanged);
    }
    if (!idle || MediaQuery.disableAnimationsOf(context)) {
      if (!TickerMode.valuesOf(context).enabled) _scrolls.clear();
      _stop();
    } else {
      _arm();
    }
  }

  void _routeChanged(AnimationStatus _) {
    if (!mounted) return;
    if (idle) {
      _arm();
    } else {
      _stop();
    }
  }

  void _stop() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _repeatVisibleSkeleton = false;
    _motion.stop();
    _motion.value = 1;
  }

  void _sweepStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _repeatVisibleSkeleton) {
      _arm();
    }
  }

  void _arm() {
    if (_slots.isEmpty || _idleTimer != null || _motion.isAnimating) return;
    if (_played && !_slots.any((slot) => slot.widget.skeleton)) return;
    _idleTimer = Timer(const Duration(milliseconds: 280), () {
      _idleTimer = null;
      if (!mounted ||
          !idle ||
          MediaQuery.disableAnimationsOf(context) ||
          _slots.isEmpty) {
        return;
      }
      // Measure once at rest. Animation frames repaint this cached path without
      // walking image elements, reading scroll offsets or rebuilding shelves.
      _measure();
      _repeatVisibleSkeleton = !_skeletonPath.getBounds().isEmpty;
      if (_path.getBounds().isEmpty && !_repeatVisibleSkeleton) return;
      _played = true;
      _motion.duration = Duration(
        milliseconds: _repeatVisibleSkeleton ? 1600 : 1000,
      );
      _motion.forward(from: 0);
    });
  }

  void _remove(_ArtworkLoadingSlotState slot) {
    if (!_slots.remove(slot)) return;
    // A slot can be replaced by real pixels midway through the sweep. Finish
    // the shared effect at that boundary so its cached mask never lights up
    // an image which has already loaded.
    // Deactivation often happens during layout. Stop the clock synchronously
    // and let the next paint use the empty masks instead of dirtying siblings.
    _path.reset();
    _skeletonPath.reset();
    _stop();
    if (_slots.isEmpty) _played = false;
    _arm();
  }

  void _measure() {
    _path.reset();
    _skeletonPath.reset();
    final surface = context.findRenderObject();
    if (surface is! RenderBox || !surface.attached || !surface.hasSize) return;
    for (final slot in _slots) {
      if (_played && !slot.widget.skeleton) continue;
      final box = slot.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final bounds = MatrixUtils.transformRect(
        box.getTransformTo(surface),
        Offset.zero & box.size,
      );
      var clip = Offset.zero & surface.size;
      RenderObject? child = box;
      while (child != null) {
        final viewport = RenderAbstractViewport.maybeOf(child);
        if (viewport == null) break;
        clip = clip.intersect(
          MatrixUtils.transformRect(
            viewport.getTransformTo(surface),
            viewport.paintBounds,
          ),
        );
        child = viewport.parent;
      }
      if (!bounds.overlaps(clip)) continue;
      final shape = RRect.fromRectAndRadius(
        bounds,
        Radius.circular(
          slot.widget.radius ??
              bounds.shortestSide * (slot.widget.circular ? .5 : .15),
        ),
      );
      final path = slot.widget.skeleton ? _skeletonPath : _path;
      // A fully visible slot already has the exact outline to sweep. Only
      // partially visible slots need the more expensive path intersection.
      if (bounds.intersect(clip) == bounds) {
        path.addRRect(shape);
      } else {
        path.addPath(
          Path.combine(
            PathOperation.intersect,
            Path()..addRRect(shape),
            Path()..addRect(clip),
          ),
          Offset.zero,
        );
      }
    }
  }

  bool _onScroll(ScrollNotification event) {
    if (event is ScrollStartNotification) {
      _scrolls.add(event.context);
      _stop();
    } else if (event is ScrollEndNotification) {
      _scrolls.remove(event.context);
      if (_scrolls.isEmpty) {
        _played = false;
        _arm();
      }
    }
    return false;
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _route?.animation?.removeStatusListener(_routeChanged);
    _route?.secondaryAnimation?.removeStatusListener(_routeChanged);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _LoadingHost(
    state: this,
    revealArtwork: widget.revealArtwork,
    child: NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _LoadingSweep(_motion, _path, _skeletonPath),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _LoadingHost extends InheritedWidget {
  const _LoadingHost({
    this.state,
    this.revealArtwork = false,
    required super.child,
  });
  final _ArtworkLoadingScopeState? state;
  final bool revealArtwork;
  @override
  bool updateShouldNotify(_LoadingHost oldWidget) =>
      state != oldWidget.state || revealArtwork != oldWidget.revealArtwork;
}

/// An empty slot keeps its exact layout while a surface-level light passes.
/// Slots without a scope simply display the theme-adapted base.
class ArtworkLoadingSlot extends StatefulWidget {
  const ArtworkLoadingSlot({
    this.width,
    this.height,
    this.circular = false,
    this.skeleton = false,
    this.allowSweep = true,
    this.radius,
    super.key,
  });
  final double? width, height, radius;
  final bool circular, skeleton, allowSweep;
  @override
  State<ArtworkLoadingSlot> createState() => _ArtworkLoadingSlotState();
}

class _ArtworkLoadingSlotState extends State<ArtworkLoadingSlot> {
  _ArtworkLoadingScopeState? _host;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = widget.allowSweep
        ? context.dependOnInheritedWidgetOfExactType<_LoadingHost>()?.state
        : null;
    if (host != _host) {
      _host?._remove(this);
      _host = host;
      host?._slots.add(this);
      host?._arm();
    }
  }

  @override
  void deactivate() {
    _host?._remove(this);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _host?._slots.add(this);
    _host?._arm();
  }

  @override
  void dispose() {
    _host?._remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: DecoratedBox(
        key: const ValueKey('artwork-loading-base'),
        decoration: BoxDecoration(
          borderRadius: widget.radius == null
              ? null
              : BorderRadius.circular(widget.radius!),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colors.surfaceContainerHighest.withValues(alpha: .65),
              colors.surfaceContainerHighest,
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadingSweep extends CustomPainter {
  _LoadingSweep(this.motion, this.path, this.skeletonPath)
    : super(repaint: motion);
  final Animation<double> motion;
  final Path path, skeletonPath;
  @override
  void paint(Canvas canvas, Size size) {
    if (motion.value <= 0 || motion.value >= 1) return;
    final span = size.width * .5;
    final x = (size.width + span * 2) * motion.value - span;
    final gradient = LinearGradient(
      colors: [
        Colors.white.withValues(alpha: 0),
        Colors.white.withValues(alpha: .16),
        Colors.white.withValues(alpha: 0),
      ],
    );
    final paint = Paint()
      ..shader = gradient.createShader(
        Rect.fromLTWH(x - span, 0, span * 2, size.height),
      );
    canvas.drawPath(path, paint);
    canvas.drawPath(skeletonPath, paint);
  }

  @override
  bool shouldRepaint(_LoadingSweep oldDelegate) =>
      oldDelegate.motion != motion ||
      oldDelegate.path != path ||
      oldDelegate.skeletonPath != skeletonPath;
}
