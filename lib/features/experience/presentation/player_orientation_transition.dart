import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../themes/glass_interaction.dart';
import '../../themes/glass_rendering_mode.dart';

/// Let the ink of the first animation frame reach the raster queue before
/// Android freezes the outgoing window to capture its rotation surface.
Future<void> waitForPlayerTransitionFrames() async {
  final binding = WidgetsBinding.instance;
  // A settled animation may call this from its last post-frame callback.
  // Request the next frame even when the animation has stopped ticking.
  binding.ensureVisualUpdate();
  await binding.endOfFrame;
  binding.ensureVisualUpdate();
  await binding.endOfFrame;
}

/// Geometry captured on the same tap that requests a new Android orientation.
class PlayerOrientationRequest {
  const PlayerOrientationRequest({
    required this.landscape,
    required this.track,
    required this.viewport,
    required this.artwork,
  });

  final bool landscape;
  final Track track;
  final Size viewport;
  final Rect? artwork;

  Rect? projectTo(Size canvas) {
    final rect = artwork;
    if (rect == null || viewport.isEmpty || canvas.isEmpty) return null;
    final x = canvas.width / viewport.width;
    final y = canvas.height / viewport.height;
    // Screen density usually stays fixed during rotation. Preserve the
    // artwork's size unless the new bounds would crop it.
    final scale = math.min(
      1.0,
      math.min(canvas.width / rect.width, canvas.height / rect.height),
    );
    final halfWidth = rect.width * scale / 2;
    final halfHeight = rect.height * scale / 2;
    return Rect.fromCenter(
      center: Offset(
        (rect.center.dx * x).clamp(
          halfWidth,
          math.max(halfWidth, canvas.width - halfWidth),
        ),
        (rect.center.dy * y).clamp(
          halfHeight,
          math.max(halfHeight, canvas.height - halfHeight),
        ),
      ),
      width: halfWidth * 2,
      height: halfHeight * 2,
    );
  }
}

/// The touch starts immediately. Once Android reports the new bounds, land
/// the same artwork in the destination layout while the rest of the UI fades in.
class PlayerOrientationTransition extends StatefulWidget {
  const PlayerOrientationTransition({
    required this.child,
    required this.request,
    required this.landscape,
    required this.artworkAnchor,
    required this.onFinished,
    super.key,
  });

  final Widget child;
  final PlayerOrientationRequest? request;
  final bool landscape;
  final GlobalKey artworkAnchor;
  final ValueChanged<PlayerOrientationRequest> onFinished;

  @override
  State<PlayerOrientationTransition> createState() =>
      PlayerOrientationTransitionState();
}

class PlayerOrientationTransitionState
    extends State<PlayerOrientationTransition>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(vsync: this)
    ..addStatusListener(_motionStatus);
  Timer? _rotationDeadline;
  bool _landing = false;
  PlayerOrientationRequest? _scheduledLanding;
  double _landingOpacity = 1;
  Rect? _landingFrom, _landingTo;

  Size get viewport {
    final stage = context.findRenderObject();
    return stage is RenderBox && stage.hasSize ? stage.size : Size.zero;
  }

  Rect? get visibleArtworkBounds =>
      widget.request == null ? _measureArtwork() : _artworkAt(viewport);

  Rect? _measureArtwork() {
    final stage = context.findRenderObject();
    final cover = widget.artworkAnchor.currentContext?.findRenderObject();
    if (stage is! RenderBox ||
        !stage.hasSize ||
        cover is! RenderBox ||
        !cover.attached ||
        !cover.hasSize) {
      return null;
    }
    final location = stage.globalToLocal(cover.localToGlobal(Offset.zero));
    final visible = (location & cover.size).intersect(Offset.zero & stage.size);
    return visible.isEmpty ? null : visible;
  }

  @override
  void didUpdateWidget(covariant PlayerOrientationTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    final request = widget.request;
    if (!identical(request, oldWidget.request)) {
      _rotationDeadline?.cancel();
      _scheduledLanding = null;
      _landing = false;
      _landingFrom = _landingTo = null;
      if (request == null) {
        _motion.stop();
      } else {
        _motion.duration = PlayerMotionPolicy.disabledOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 160);
        // Prime the first frame so the intent is visible before the activity
        // can report new bounds, including when the system rotates quickly.
        _motion.forward(from: .18);
        // Large or managed Android windows may decline a rotation preference.
        // Release the artwork and restore the live UI if no relayout arrives.
        _rotationDeadline = Timer(
          const Duration(milliseconds: 850),
          () => _settle(request),
        );
      }
    }
    if (request != null &&
        request.landscape == widget.landscape &&
        !_landing &&
        !identical(_scheduledLanding, request)) {
      _scheduledLanding = request;
      WidgetsBinding.instance.addPostFrameCallback((_) => _settle(request));
    }
  }

  double get _progress => Curves.easeOutCubic.transform(_motion.value);

  double get _opacity => _landing
      ? _landingOpacity + (1 - _landingOpacity) * _progress
      : 1 - .30 * _progress;

  Rect? _artworkAt(Size size) {
    if (_landing && _landingFrom != null) {
      return Rect.lerp(_landingFrom, _landingTo ?? _landingFrom, _progress);
    }
    final rect = widget.request?.projectTo(size);
    if (rect == null) return null;
    return rect.deflate(math.min(rect.shortestSide * .07, 18.0) * _progress);
  }

  void _settle(PlayerOrientationRequest request) {
    if (!mounted || !identical(widget.request, request) || _landing) return;
    _rotationDeadline?.cancel();
    _landingFrom = _artworkAt(viewport);
    _landingTo = _landingFrom == null ? null : _measureArtwork();
    _landingOpacity = _opacity;
    _landing = true;
    _motion.duration = PlayerMotionPolicy.durationOf(
      context,
      const Duration(milliseconds: 300),
    );
    _motion.forward(from: 0);
  }

  void _motionStatus(AnimationStatus status) {
    final request = widget.request;
    if (status == AnimationStatus.completed && _landing && request != null) {
      widget.onFinished(request);
    }
  }

  @override
  void dispose() {
    _rotationDeadline?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final artwork = request?.artwork == null
        ? null
        : ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: TrackArtwork(track: request!.track),
          );
    // Keep the real player mounted when a flight starts or finishes, so
    // transport and live lyric state do not restart with the overlay.
    return GlassTransitionActivity(
      animation: _motion,
      child: LayoutBuilder(
        builder: (context, constraints) => AnimatedBuilder(
          animation: _motion,
          child: widget.child,
          builder: (context, child) {
            final rect = _artworkAt(constraints.biggest);
            return Stack(
              fit: StackFit.expand,
              children: [
                // Glass lenses keep their original backdrop. Applying opacity
                // to the whole player creates an offscreen compositing layer.
                KeyedSubtree(
                  key: const ValueKey('player-orientation-content'),
                  child: child!,
                ),
                // Lyrics and queue can hide the artwork anchor. A cheap
                // tint still acknowledges rotation before Android relayouts.
                if (request != null && rect == null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(
                          alpha: (1 - _opacity) * .5,
                        ),
                      ),
                    ),
                  ),
                if (artwork != null && rect != null)
                  Positioned.fromRect(
                    key: const ValueKey('player-orientation-artwork'),
                    rect: rect,
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: Opacity(
                          opacity: _landing && _landingTo == null
                              ? 1 - _progress
                              : _opacity,
                          child: artwork,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
