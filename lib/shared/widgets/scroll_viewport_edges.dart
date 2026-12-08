import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Softens content inside the viewport only while there is content beyond
/// that edge. Clipping contains both the scroll paint and the backdrop sample.
class ScrollViewportEdges extends StatefulWidget {
  const ScrollViewportEdges({
    required this.child,
    this.top = true,
    this.bottom = true,
    this.topInset = 0,
    super.key,
  });

  final Widget child;
  final bool top, bottom;
  final double topInset;

  @override
  State<ScrollViewportEdges> createState() => _ScrollViewportEdgesState();
}

class _ScrollViewportEdgesState extends State<ScrollViewportEdges> {
  bool _top = false, _bottom = false;
  bool _nextTop = false, _nextBottom = false, _scheduled = false;

  void _update(ScrollMetrics metrics, int depth) {
    if (depth != 0 || metrics.axis != Axis.vertical) return;
    final reversed = metrics.axisDirection == AxisDirection.up;
    _nextTop = (reversed ? metrics.extentAfter : metrics.extentBefore) > 2;
    _nextBottom = (reversed ? metrics.extentBefore : metrics.extentAfter) > 2;
    if (_scheduled || (_nextTop == _top && _nextBottom == _bottom)) return;
    _scheduled = true;
    // Scroll metrics may arrive during layout, where setState is unsafe.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || (_nextTop == _top && _nextBottom == _bottom)) return;
      setState(() {
        _top = _nextTop;
        _bottom = _nextBottom;
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) {
          _update(event.metrics, event.depth);
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (event) {
            _update(event.metrics, event.depth);
            return false;
          },
          child: ClipRect(
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                widget.child,
                if (widget.top && _top)
                  _BlurEdge(top: true, offset: widget.topInset),
                if (widget.bottom && _bottom) const _BlurEdge(top: false),
              ],
            ),
          ),
        ),
      );
}

class _BlurEdge extends StatelessWidget {
  const _BlurEdge({required this.top, this.offset = 0});
  final double offset;
  final bool top;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return Positioned(
      top: top ? offset : null,
      bottom: top ? null : 0,
      left: 0,
      right: 0,
      // Feather only the control/content boundary; never smear a full row.
      height: 8,
      child: IgnorePointer(
        child: ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => LinearGradient(
              begin: top ? Alignment.topCenter : Alignment.bottomCenter,
              end: top ? Alignment.bottomCenter : Alignment.topCenter,
              colors: const [Colors.white, Colors.transparent],
            ).createShader(rect),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                    end: top ? Alignment.bottomCenter : Alignment.topCenter,
                    colors: [
                      surface.withValues(alpha: .9),
                      surface.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
