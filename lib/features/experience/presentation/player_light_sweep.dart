import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../themes/glass_rendering_mode.dart';

/// A single isolated gradient animates over the blurred cover without
/// decoding a second bitmap or rebuilding the transport.
class PlayerLightSweep extends StatefulWidget {
  const PlayerLightSweep({required this.playing, super.key});
  final bool playing;

  @override
  State<PlayerLightSweep> createState() => _PlayerLightSweepState();
}

class _PlayerLightSweepState extends State<PlayerLightSweep>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 13),
    value: .24,
  );

  void _synchronize() {
    final moving =
        widget.playing &&
        TickerMode.valuesOf(context).enabled &&
        !GlassMotionPreferences.decorationsDisabledOf(context);
    if (moving && !_phase.isAnimating) _phase.repeat();
    if (!moving && _phase.isAnimating) _phase.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _synchronize();
  }

  @override
  void didUpdateWidget(covariant PlayerLightSweep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing != oldWidget.playing) _synchronize();
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(child: CustomPaint(painter: _SweepPainter(_phase))),
  );
}

class _SweepPainter extends CustomPainter {
  _SweepPainter(this.phase) : super(repaint: phase);
  final Animation<double> phase;
  static const _skew = .32;
  static const _gradient = LinearGradient(
    colors: [Color(0x00ffffff), Color(0x23ffffff), Color(0x00ffffff)],
  );

  @override
  void paint(Canvas canvas, Size size) {
    final diagonal = (phase.value * 2.6 - .8) * size.width;
    final left = diagonal - size.width * .55;
    final band = Rect.fromLTWH(left, 0, size.width * 1.1, size.height);
    // The clamped endpoints are transparent. Rasterize only the illuminated
    // strip, keeping the original gradient coordinates even at the edges.
    final visibleBand = Rect.fromLTRB(
      math.max(0, band.left),
      0,
      math.min(size.width + size.height * _skew, band.right),
      size.height,
    );
    if (visibleBand.isEmpty) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.skew(-_skew, 0);
    canvas.drawRect(
      visibleBand,
      Paint()..shader = _gradient.createShader(band),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SweepPainter oldDelegate) => oldDelegate.phase != phase;
}
