import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

typedef PlaybackPillNeighbor = ({String trackId, Widget content});

/// Animates one recording's artwork/labels without moving the transport
/// buttons or rebuilding the optical capsule. It owns presentation only;
/// gestures, playback requests and track identity remain with the caller.
class PlaybackPillTrackMotion extends StatefulWidget {
  const PlaybackPillTrackMotion({
    required this.trackId,
    required this.dragOffset,
    required this.dragging,
    required this.child,
    this.forward = true,
    this.previous,
    this.next,
    this.committedForward,
    super.key,
  });
  final String trackId;
  final double dragOffset;
  final bool dragging;
  final bool forward;
  final Widget child;
  final PlaybackPillNeighbor? previous, next;
  final bool? committedForward;

  @override
  State<PlaybackPillTrackMotion> createState() =>
      _PlaybackPillTrackMotionState();
}

class _PlaybackPillTrackMotionState extends State<PlaybackPillTrackMotion>
    with TickerProviderStateMixin {
  late final _drag = AnimationController.unbounded(vsync: this);
  late final _change = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    value: 1,
  )..addStatusListener(_changed);
  Widget? _outgoing;
  double _width = 1, _outgoingStart = 0, _incomingStart = 0;
  bool _continuedPreview = false;
  bool _forward = true;

  void _changed(AnimationStatus status) {
    if (status == AnimationStatus.completed && _outgoing != null && mounted) {
      setState(() => _outgoing = null);
    }
  }

  @override
  void didUpdateWidget(covariant PlaybackPillTrackMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (widget.trackId != oldWidget.trackId) {
      _outgoingStart = _drag.value;
      _drag.stop();
      _drag.value = 0;
      _forward = widget.forward;
      final preview = _forward ? oldWidget.next : oldWidget.previous;
      _continuedPreview =
          oldWidget.committedForward != null &&
          preview?.trackId == widget.trackId;
      final fromEdge = (_forward ? 1 : -1) * _width;
      // If the real song matches the preview, start at that exact painted
      // position even if the transport finished before the spring settled.
      _incomingStart = _continuedPreview ? fromEdge + _outgoingStart : fromEdge;
      _outgoing = reduced ? null : oldWidget.child;
      if (reduced) {
        _change.value = 1;
      } else {
        _change.forward(from: 0);
      }
    } else if (widget.dragging) {
      // A fresh gesture takes ownership immediately, including during a prior
      // track transition. Old content never remains an interactive/a11y target.
      _outgoing = null;
      _change.stop();
      _drag.stop();
      _drag.value = reduced
          ? 0
          : widget.dragOffset.clamp(-_width * .88, _width * .88);
    } else if (widget.committedForward != null) {
      if (!reduced && widget.committedForward != oldWidget.committedForward) {
        final forward = widget.committedForward!;
        final preview = forward ? widget.next : widget.previous;
        if (preview != null) {
          _settle((forward ? -1 : 1) * _width);
        } else {
          // Radio and rooms may not know the next item yet. Keep the visible
          // song until the real result arrives instead of revealing a blank.
          _settle(_drag.value.clamp(-_width * .25, _width * .25));
        }
      }
    } else if (oldWidget.dragging ||
        oldWidget.dragOffset != widget.dragOffset ||
        oldWidget.committedForward != null) {
      if (reduced) {
        _drag.value = 0;
      } else {
        _settle(0);
      }
    }
  }

  void _settle(double target) => _drag.animateWith(
    SpringSimulation(
      SpringDescription.withDampingRatio(mass: 1, stiffness: 360, ratio: .82),
      _drag.value,
      target,
      0,
    ),
  );

  @override
  void dispose() {
    _change.dispose();
    _drag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.hasBoundedWidth
            ? math.max(1.0, constraints.maxWidth)
            : 1;
        return AnimatedBuilder(
          animation: Listenable.merge([_drag, _change]),
          child: widget.child,
          builder: (context, child) {
            if (_outgoing == null) {
              final offset = _drag.value.clamp(-_width, _width);
              final current = Transform.translate(
                key: const ValueKey('pill-track-follow'),
                offset: Offset(offset, 0),
                child: child,
              );
              if (offset.abs() <= .1) return current;
              final preview = offset < 0 ? widget.next : widget.previous;
              if (preview == null) return current;
              return Stack(
                fit: StackFit.passthrough,
                alignment: Alignment.centerLeft,
                children: [
                  _preview(
                    preview.content,
                    offset + (offset < 0 ? _width : -_width),
                  ),
                  current,
                ],
              );
            }
            final p = Curves.easeOutCubic.transform(_change.value);
            final sign = _forward ? -1.0 : 1.0;
            return Stack(
              fit: StackFit.passthrough,
              alignment: Alignment.centerLeft,
              children: [
                ExcludeSemantics(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: _continuedPreview ? 1 : 1 - p,
                      child: Transform.translate(
                        key: const ValueKey('pill-track-outgoing'),
                        offset: Offset(
                          ui.lerpDouble(_outgoingStart, sign * _width, p)!,
                          0,
                        ),
                        child: _outgoing,
                      ),
                    ),
                  ),
                ),
                Opacity(
                  opacity: _continuedPreview ? 1 : p,
                  child: Transform.translate(
                    key: const ValueKey('pill-track-incoming'),
                    offset: Offset(_incomingStart * (1 - p), 0),
                    child: child,
                  ),
                ),
              ],
            );
          },
        );
      },
    ),
  );

  Widget _preview(Widget child, double offset) => ExcludeSemantics(
    child: IgnorePointer(
      child: Transform.translate(
        key: const ValueKey('pill-track-neighbor'),
        offset: Offset(offset, 0),
        child: child,
      ),
    ),
  );
}
