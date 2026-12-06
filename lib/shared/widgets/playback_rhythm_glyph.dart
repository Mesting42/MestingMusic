import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/playback_providers.dart';
import '../../features/themes/glass_rendering_mode.dart';

/// The quality badge and room status share this exact playback cadence.
class PlaybackRhythmGlyph extends ConsumerWidget {
  const PlaybackRhythmGlyph({
    this.color,
    this.enabled = true,
    this.size = 14,
    super.key,
  });

  final Color? color;
  final bool enabled;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(
      playbackStateProvider.select((state) => state.value?.playing ?? false),
    );
    final ink = color ?? IconTheme.of(context).color ?? Colors.white;
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: enabled && playing && !PlayerMotionPolicy.disabledOf(context)
            ? _QualityWave(ink: ink)
            : CustomPaint(painter: _QualityWavePainter(ink)),
      ),
    );
  }
}

class _QualityWave extends StatefulWidget {
  const _QualityWave({required this.ink});

  final Color ink;

  @override
  State<_QualityWave> createState() => _QualityWaveState();
}

class _QualityWaveState extends State<_QualityWave>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat();

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _QualityWavePainter(widget.ink, _phase));
}

class _QualityWavePainter extends CustomPainter {
  _QualityWavePainter(this.ink, [this.phase]) : super(repaint: phase);

  final Color ink;
  final Animation<double>? phase;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ink
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    const heights = [3.0, 8.0, 13.0, 9.0, 4.0];
    for (var index = 0; index < heights.length; index++) {
      final rhythm = phase?.value;
      final pulse = rhythm == null
          ? 1.0
          : .63 + .37 * math.cos(2 * math.pi * (rhythm - index * .17));
      final half = (heights[index] * pulse).clamp(2.0, size.height) / 2;
      final x = .6 + (size.width - 1.2) * index / (heights.length - 1);
      canvas.drawLine(
        Offset(x, size.height / 2 - half),
        Offset(x, size.height / 2 + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_QualityWavePainter oldDelegate) =>
      oldDelegate.ink != ink || oldDelegate.phase != phase;
}
