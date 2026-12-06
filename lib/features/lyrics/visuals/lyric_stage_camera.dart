import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Angles are shared by projected particle geometry and the plane of lyrics.
/// Scene coordinates use logical pixels with positive Z toward the viewer.
class LyricStageCamera {
  const LyricStageCamera(this.angles, this.distance);
  final Offset angles;
  final double distance;

  Matrix4 matrix({double depth = 0}) => Matrix4.identity()
    ..setEntry(3, 2, -1 / distance)
    ..rotateX(angles.dy)
    ..rotateY(angles.dx)
    ..translateByDouble(0, 0, depth, 1);
}

/// The animals can face away from the camera. Soften pitch to keep their
/// wings or fins in frame even in narrow landscape layouts.
Offset lyricParticleOrbit(Offset input) {
  final pitch = (input.dy / .86).clamp(-1.0, 1.0);
  return Offset(input.dx, .44 * pitch * (1 + .30 * (1 - pitch.abs())));
}

/// Terrain is tied to the viewport. The subject's drag only contributes a
/// small parallax offset so the horizon and lower corners stay covered.
Offset lyricTerrainParallax(Offset subject) =>
    Offset(math.sin(subject.dx) * .12, subject.dy * .16);

/// Keeps input tracking and spring motion separate from the lyrics timeline.
/// Only the scene and the perspective transform listen to these angles.
class LyricStageOrbit extends StatefulWidget {
  const LyricStageOrbit({
    required this.builder,
    this.fullHorizontalTurn = false,
    super.key,
  });

  final bool fullHorizontalTurn;

  final Widget Function(BuildContext, ValueNotifier<Offset>) builder;

  @override
  State<LyricStageOrbit> createState() => _LyricStageOrbitState();
}

class _LyricStageOrbitState extends State<LyricStageOrbit>
    with SingleTickerProviderStateMixin {
  final _angles = ValueNotifier(Offset.zero);
  late final AnimationController _return;
  Offset _departure = Offset.zero;

  @override
  void initState() {
    super.initState();
    // The stage may close without ever receiving a gesture. Create its
    // ticker while the state still has a valid ancestor chain.
    _return = AnimationController.unbounded(vsync: this)
      ..addListener(_recenter);
  }

  void _recenter() {
    _angles.value = _departure * (1 - _return.value);
  }

  void _release(Offset velocity) {
    final angles = _angles.value;
    // Wrap only at release so a drag is continuous across the rear view.
    // The spring takes the shorter route back to the forward orientation.
    _departure = widget.fullHorizontalTurn
        ? Offset(
            math.atan2(math.sin(angles.dx), math.cos(angles.dx)),
            angles.dy,
          )
        : angles;
    if (_departure.distanceSquared == 0) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _angles.value = Offset.zero;
      return;
    }
    final size = MediaQuery.sizeOf(context).shortestSide;
    final speed =
        -(velocity.dx * _departure.dx + velocity.dy * _departure.dy) /
        (_departure.distanceSquared * size) *
        2.7;
    _return.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 42, damping: 11),
        0,
        1,
        speed.clamp(-3.0, 5.0),
      ),
    );
  }

  @override
  void dispose() {
    _return.dispose();
    _angles.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: const ValueKey('fullscreen-lyric-orbit'),
    behavior: HitTestBehavior.opaque,
    dragStartBehavior: DragStartBehavior.down,
    onPanDown: (_) => _return.stop(),
    onPanUpdate: (details) {
      final scale = 2.7 / MediaQuery.sizeOf(context).shortestSide;
      final next =
          _angles.value +
          Offset(
            details.delta.dx * scale * (widget.fullHorizontalTurn ? 2.65 : 1),
            details.delta.dy * scale,
          );
      _angles.value = Offset(
        widget.fullHorizontalTurn ? next.dx : next.dx.clamp(-1.50, 1.50),
        next.dy.clamp(-.86, .86),
      );
    },
    onPanEnd: (details) => _release(details.velocity.pixelsPerSecond),
    onPanCancel: () => _release(Offset.zero),
    onDoubleTap: () => _release(Offset.zero),
    child: widget.builder(context, _angles),
  );
}
