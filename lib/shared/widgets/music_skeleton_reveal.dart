import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'artwork_loading_motion.dart';

/// Fade a visible cold shelf or cover in place as its data becomes ready.
/// The outgoing skeleton is static and stays at its previous size.
class MusicSkeletonReveal extends StatefulWidget {
  const MusicSkeletonReveal({
    required this.loading,
    required this.reveal,
    required this.child,
    super.key,
  });

  final bool loading, reveal;
  final Widget child;

  @override
  State<MusicSkeletonReveal> createState() => _MusicSkeletonRevealState();
}

class _MusicSkeletonRevealState extends State<MusicSkeletonReveal>
    with SingleTickerProviderStateMixin {
  AnimationController? _motion;
  late final Animation<double> _contentOpacity, _placeholderOpacity;
  Widget? _outgoing;
  Size _placeholderSize = Size.zero;

  bool get _canAnimate =>
      !MediaQuery.disableAnimationsOf(context) &&
      TickerMode.valuesOf(context).enabled &&
      ArtworkLoadingScope.canReveal(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_outgoing != null && !_canAnimate) _clear();
  }

  @override
  void didUpdateWidget(covariant MusicSkeletonReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loading || !widget.reveal) _clear();
    if (!oldWidget.loading ||
        widget.loading ||
        !widget.reveal ||
        !_canAnimate) {
      return;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return;
    // Cached rows off the vertical or horizontal viewport should be ready,
    // with no pending reveal, the next time the user scrolls to them.
    RenderObject? child = box;
    while (child != null) {
      final viewport = RenderAbstractViewport.maybeOf(child);
      if (viewport == null) break;
      final bounds = MatrixUtils.transformRect(
        box.getTransformTo(viewport),
        Offset.zero & box.size,
      );
      if (!bounds.overlaps(viewport.paintBounds)) return;
      child = viewport.parent;
    }
    _outgoing = oldWidget.child;
    _placeholderSize = box.size;
    if (_motion == null) {
      final motion = _motion =
          AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 180),
          )..addStatusListener((status) {
            if (status == AnimationStatus.completed && _outgoing != null) {
              setState(_clear);
            }
          });
      _contentOpacity = motion.drive(
        CurveTween(curve: const Interval(.03, 1, curve: Curves.easeOutCubic)),
      );
      _placeholderOpacity = motion
          .drive(
            CurveTween(
              curve: const Interval(.10, .82, curve: Curves.easeInOut),
            ),
          )
          .drive(Tween(begin: 1.0, end: 0.0));
    }
    _motion!.forward(from: 0);
  }

  void _clear() {
    _outgoing = null;
    _motion?.stop();
  }

  @override
  void dispose() {
    _motion?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final outgoing = _outgoing;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        FadeTransition(
          // Retain the loaded subtree and its scroll or focus state.
          opacity: outgoing == null
              ? kAlwaysCompleteAnimation
              : _contentOpacity,
          alwaysIncludeSemantics: true,
          child: widget.child,
        ),
        if (outgoing != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: ClipRect(
                  child: FadeTransition(
                    opacity: _placeholderOpacity,
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: _placeholderSize.width,
                      maxWidth: _placeholderSize.width,
                      minHeight: _placeholderSize.height,
                      maxHeight: _placeholderSize.height,
                      child: ArtworkLoadingScope.staticSlots(outgoing),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
