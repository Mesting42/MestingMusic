import 'package:flutter/material.dart';
import '../../themes/glass_rendering_mode.dart';

/// One incoming and at most one outgoing surface share the existing transport.
/// Rapid cover/lyrics/queue changes replace the old departing surface rather
/// than accumulating AnimatedSwitcher's unbounded set of outgoing children.
/// Reversing to the outgoing child reuses its element and current opacity.
class PlayerContentTransition extends StatefulWidget {
  const PlayerContentTransition({
    required this.child,
    this.duration = const Duration(milliseconds: 360),
    this.direction = 1,
    this.axis = Axis.horizontal,
    super.key,
  });
  final Widget child;
  final Duration duration;
  final double direction;
  final Axis axis;
  @override
  State<PlayerContentTransition> createState() =>
      _PlayerContentTransitionState();
}

class _PlayerContentTransitionState extends State<PlayerContentTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
  )..addStatusListener(_status);
  late Widget _current = widget.child;
  Widget? _outgoing;
  var _serial = 0, _currentId = 0;
  int? _outgoingId;
  double _currentStart = 1, _outgoingStart = 0;

  Duration get _duration =>
      PlayerMotionPolicy.durationOf(context, widget.duration);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion.duration = _duration;
    if (PlayerMotionPolicy.disabledOf(context)) {
      _outgoing = null;
      _outgoingId = null;
      _motion.value = 1;
    }
  }

  double get _incomingAlpha =>
      _currentStart +
      (1 - _currentStart) * Curves.easeOutCubic.transform(_motion.value);
  double get _outgoingAlpha {
    // Match the previous AnimatedSwitcher reverseDuration and reverse curve:
    // its parent runs from 1 to 0 over 280ms (easeIn(1 - t), not 1 - easeIn(t)).
    // Keeping an almost-opaque old lyrics surface for 360ms adds needless GPU
    // compositing and also changes the established fade's visual timing.
    final exitMicros = _duration.inMicroseconds * (280 / 360);
    final progress =
        (_motion.value *
                _duration.inMicroseconds /
                (exitMicros == 0 ? 1 : exitMicros))
            .clamp(0.0, 1.0);
    return _outgoingStart * Curves.easeInCubic.transform(1 - progress);
  }

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && _outgoing != null) {
      setState(() {
        _outgoing = null;
        _outgoingId = null;
      });
    }
  }

  @override
  void didUpdateWidget(covariant PlayerContentTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    _motion.duration = _duration;
    if (Widget.canUpdate(_current, widget.child)) {
      _current = widget.child;
      return;
    }
    final currentAlpha = _incomingAlpha;
    final outgoingAlpha = _outgoingAlpha;
    final reversed =
        _outgoing != null && Widget.canUpdate(_outgoing!, widget.child);
    final previous = _current, previousId = _currentId;
    _currentId = reversed ? _outgoingId! : ++_serial;
    _current = widget.child;
    _currentStart = reversed ? outgoingAlpha : 0;
    _outgoing = previous;
    _outgoingId = previousId;
    _outgoingStart = currentAlpha;
    if (PlayerMotionPolicy.disabledOf(context)) {
      _outgoing = null;
      _outgoingId = null;
      _motion.value = 1;
    } else {
      _motion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  Widget _surface(Widget child, int id, {required bool outgoing}) {
    // Keeping this entire wrapper keyed allows an interrupted reverse to move
    // the same lyrics/list element between stack slots without remounting it.
    return _PlayerTransitionSurface(
      key: ValueKey(id),
      outgoing: outgoing,
      motion: _motion,
      opacity: () => outgoing ? _outgoingAlpha : _incomingAlpha,
      direction: widget.direction,
      axis: widget.axis,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    fit: StackFit.passthrough,
    children: [
      if (_outgoing != null) _surface(_outgoing!, _outgoingId!, outgoing: true),
      _surface(_current, _currentId, outgoing: false),
    ],
  );
}

class _PlayerTransitionSurface extends StatelessWidget {
  const _PlayerTransitionSurface({
    required this.outgoing,
    required this.motion,
    required this.opacity,
    required this.direction,
    required this.axis,
    required this.child,
    super.key,
  });
  final bool outgoing;
  final Animation<double> motion;
  final double Function() opacity;
  final double direction;
  final Axis axis;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: outgoing,
      child: ExcludeSemantics(
        excluding: outgoing,
        child: TickerMode(
          enabled: !outgoing,
          // Only the optical transforms change on a tick. Stack membership,
          // input/semantics/ticker gates and the stable content boundary change
          // when the selected surface changes, not 120 times per second.
          child: AnimatedBuilder(
            animation: motion,
            child: RepaintBoundary(child: child),
            builder: (context, child) {
              final alpha = opacity();
              final distance = 1 - alpha;
              return Opacity(
                opacity: alpha.clamp(0, 1),
                child: FractionalTranslation(
                  translation: axis == Axis.vertical
                      ? Offset(0, .12 * distance)
                      : Offset(
                          (outgoing ? -1 : 1) * direction * .085 * distance,
                          .018 * distance,
                        ),
                  child: Transform.scale(
                    scale: 1 - .015 * distance,
                    child: child,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
