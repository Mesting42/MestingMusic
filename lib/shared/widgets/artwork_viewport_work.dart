import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/platform/distribution_channel.dart';
import '../../features/themes/glass_rendering_mode.dart';
import 'beta_entrance_readiness.dart';
import 'beta_root_tab_viewport.dart';

enum ArtworkWorkPhase {
  file(3),
  decode(2),
  repair(3),
  detail(4),
  publish(1);

  const ArtworkWorkPhase(this.limit);
  final int limit;
  bool get rasterWork => this == decode || this == publish;
}

/// A lazy child's cache extent can be much larger than its paint viewport.
/// Capture the scroll positions once and check actual visibility after layout,
/// including a horizontal shelf nested in a vertical feed.
class ArtworkViewportWork {
  ArtworkViewportWork._(
    this._context,
    this.positions,
    this.route,
    this.fullGlass,
  ) : animations = [?route?.animation, ?route?.secondaryAnimation];

  final BuildContext? Function() _context;
  final List<ScrollPosition> positions;
  final ModalRoute<dynamic>? route;
  final bool fullGlass;
  final List<Animation<double>> animations;

  static bool sameSurface(ArtworkViewportWork? a, ArtworkViewportWork? b) {
    if (a == null || b == null) return a == b;
    return a.route == b.route &&
        a.fullGlass == b.fullGlass &&
        listEquals(a.positions, b.positions);
  }

  static ArtworkViewportWork? maybeOf(
    BuildContext context,
    BuildContext? Function() activeContext,
  ) {
    if (!DistributionChannel.isBeta) return null;
    final positions = <ScrollPosition>[];
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      positions.add(scrollable.position);
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
    if (positions.isEmpty) return null;
    // Register the dependencies during the widget lifecycle. Post-layout jobs
    // read their current values without rebuilding the list on scroll ticks.
    BetaEntranceReadiness.of(context);
    BetaTabVisibility.settledOf(context);
    return ArtworkViewportWork._(
      activeContext,
      positions,
      ModalRoute.of(context),
      GlassRenderingModeScope.of(context) != GlassRenderingMode.performance,
    );
  }

  bool get visible {
    final context = _context();
    if (context == null ||
        !TickerMode.valuesOf(context).enabled ||
        !BetaEntranceReadiness.of(context) ||
        !BetaTabVisibility.settledOf(context) ||
        route?.offstage == true ||
        (route?.animation?.isCompleted == false) ||
        (route?.secondaryAnimation?.isDismissed == false)) {
      return false;
    }
    return _insideViewports(context);
  }

  bool _insideViewports(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    for (final viewport in _paintViewports(box)) {
      final rect = MatrixUtils.transformRect(
        box.getTransformTo(viewport),
        Offset.zero & box.size,
      );
      if (!rect.overlaps(viewport.paintBounds)) return false;
    }
    return true;
  }

  RenderBox? _box;
  List<RenderAbstractViewport> _viewports = const [];

  List<RenderAbstractViewport> _paintViewports(RenderBox box) {
    if (_box == box && _viewports.every((viewport) => viewport.attached)) {
      return _viewports;
    }
    _box = box;
    _viewports = [];
    RenderObject? ancestor = box;
    while (ancestor != null) {
      final viewport = RenderAbstractViewport.maybeOf(ancestor);
      if (viewport == null) break;
      _viewports.add(viewport);
      ancestor = viewport.parent;
    }
    return _viewports;
  }

  bool get frameworkDefers {
    final context = _context();
    return context != null &&
        Scrollable.recommendDeferredLoadingForContext(context);
  }

  bool get scrolling =>
      positions.any((position) => position.isScrollingNotifier.value);
}

final artworkWorkQueue = ArtworkWorkQueue();

/// One queue across all Beta scrolling surfaces. Warm pixels bypass it. Cold
/// file, decode and metadata work have independent limits so a slow CDN
/// cannot block decoding an already downloaded cover. At most one job per
/// phase starts in a frame, including publishing newly decoded pixels.
class ArtworkWorkQueue {
  final _waiting = <ArtworkWorkRequest>{};
  final _active = <ArtworkWorkPhase, int>{};
  final _motions = <ScrollPosition, _ArtworkScrollMotion>{};
  final _routeWatches = <Animation<double>, int>{};
  final _clock = Stopwatch()..start();
  bool _queued = false;
  Timer? _motionRetry;

  ArtworkWorkRequest schedule(
    ArtworkWorkPhase phase,
    ArtworkViewportWork viewport,
    FutureOr<void> Function() run,
  ) {
    final request = ArtworkWorkRequest._(this, phase, viewport, run);
    _waiting.add(request);
    for (final position in viewport.positions) {
      _motions.putIfAbsent(position, () {
        final motion = _ArtworkScrollMotion(position, _clock, _scrollChanged);
        position.addListener(motion.changed);
        position.isScrollingNotifier.addListener(wake);
        return motion;
      }).users++;
    }
    for (final animation in viewport.animations) {
      final users = _routeWatches[animation] ?? 0;
      if (users == 0) animation.addStatusListener(_routeChanged);
      _routeWatches[animation] = users + 1;
    }
    wake();
    return request;
  }

  void _routeChanged(AnimationStatus _) => wake();

  void _scrollChanged() {
    // During a fast fling the retry already checks when cold work can resume.
    // Explicit jobs, route changes and scroll-end still wake immediately.
    if (_motionRetry == null) wake();
  }

  void wake() {
    if (_queued || _waiting.isEmpty) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _drain());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _remove(ArtworkWorkRequest request) {
    if (!_waiting.remove(request)) return;
    for (final position in request.viewport.positions) {
      final motion = _motions[position]!;
      if (--motion.users == 0) {
        _motions.remove(position);
        position.removeListener(motion.changed);
        position.isScrollingNotifier.removeListener(wake);
      }
    }
    for (final animation in request.viewport.animations) {
      final users = _routeWatches[animation]! - 1;
      if (users == 0) {
        _routeWatches.remove(animation);
        animation.removeStatusListener(_routeChanged);
      } else {
        _routeWatches[animation] = users;
      }
    }
    if (_waiting.isEmpty) {
      _motionRetry?.cancel();
      _motionRetry = null;
    }
  }

  void _drain() {
    _queued = false;
    final started = <ArtworkWorkPhase>{};
    final eligibility = <ArtworkViewportWork, bool>{};
    var more = false;
    var waitingForSlowdown = false;
    for (final request in _waiting.toList()) {
      if (!_waiting.contains(request)) continue;
      final phase = request.phase;
      if ((_active[phase] ?? 0) >= phase.limit) continue;
      final viewport = request.viewport;
      if (viewport.positions.any(
        (position) => _motions[position]!.fast(viewport.fullGlass),
      )) {
        waitingForSlowdown = true;
        continue;
      }
      if (!eligibility.putIfAbsent(viewport, () {
        if (!viewport.visible) return false;
        if (!viewport.frameworkDefers) return true;
        waitingForSlowdown = true;
        return false;
      })) {
        continue;
      }
      // A file completion can trigger a decoder and texture upload. Full
      // glass uses one shared start slot per frame across the cold phases.
      // Give decodes and pixel publication one shared slot on a moving list,
      // while file and metadata I/O retain their separate non-raster slots.
      if ((viewport.fullGlass && started.isNotEmpty) ||
          (phase.rasterWork &&
              started.any((phase) => phase.rasterWork) &&
              viewport.scrolling) ||
          !started.add(phase)) {
        more = true;
        continue;
      }
      _remove(request);
      _active[phase] = (_active[phase] ?? 0) + 1;
      unawaited(_run(request));
      if (viewport.fullGlass) {
        more = _waiting.isNotEmpty;
        break;
      }
    }
    if (more) wake();
    // A stopped drag can leave the last high-velocity sample behind without
    // another pixel event. One timer handles that handoff for every cover.
    if (waitingForSlowdown && _waiting.isNotEmpty) {
      _motionRetry ??= Timer(const Duration(milliseconds: 48), () {
        _motionRetry = null;
        wake();
      });
    }
  }

  Future<void> _run(ArtworkWorkRequest request) async {
    try {
      await request.run();
    } finally {
      _active[request.phase] = _active[request.phase]! - 1;
      wake();
    }
  }
}

class ArtworkWorkRequest {
  ArtworkWorkRequest._(this._queue, this.phase, this.viewport, this.run);

  final ArtworkWorkQueue _queue;
  final ArtworkWorkPhase phase;
  final ArtworkViewportWork viewport;
  final FutureOr<void> Function() run;

  /// An active shared download may finish and populate its cache. The owning
  /// widget separately rejects obsolete results by request identity.
  void cancel() => _queue._remove(this);
}

class _ArtworkScrollMotion {
  _ArtworkScrollMotion(this.position, this.clock, this.wake)
    : _pixels = position.hasPixels ? position.pixels : null,
      _lastChange = clock.elapsed;

  final ScrollPosition position;
  final Stopwatch clock;
  final VoidCallback wake;
  double? _pixels;
  Duration _lastChange;
  Duration _fastUntil = Duration.zero;
  Duration _fullGlassFastUntil = Duration.zero;
  int users = 0;

  bool fast(bool fullGlass) =>
      clock.elapsed < (fullGlass ? _fullGlassFastUntil : _fastUntil);

  void changed() {
    if (!position.hasPixels) return;
    final now = clock.elapsed;
    final previous = _pixels ?? position.pixels;
    final delta = (position.pixels - previous).abs();
    final seconds = ((now - _lastChange).inMicroseconds / 1000000).clamp(
      .008,
      .050,
    );
    if (position.hasViewportDimension && delta > 8) {
      final viewportsPerSecond = delta / seconds / position.viewportDimension;
      if (viewportsPerSecond > 1.25) {
        _fullGlassFastUntil = now + const Duration(milliseconds: 56);
      }
      if (viewportsPerSecond > 2.5) {
        _fastUntil = now + const Duration(milliseconds: 56);
      }
    }
    _pixels = position.pixels;
    _lastChange = now;
    wake();
  }
}
