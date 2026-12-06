part of 'lyric_phoenix_stage.dart';

typedef _CloudThread = ({Path line, double alpha, double width});

/// Atmospheric threads are baked once along irregular cloud paths. Motion is
/// a small parallax shift, with the centre of the lyrics kept dark.
class _PhoenixAtmosphere {
  static final _layers = [
    (
      path: Path()
        ..moveTo(15, 181)
        ..cubicTo(-62, 116, 61, 44, 109, 78)
        ..cubicTo(151, 108, 80, 126, 154, 158)
        ..quadraticBezierTo(218, 182, 282, 151),
      color: const Color(0xff6059c7),
      depth: .52,
      spread: 22.0,
    ),
    (
      path: Path()
        ..moveTo(167, 44)
        ..cubicTo(222, 13, 232, 73, 276, 75)
        ..cubicTo(308, 71, 324, 110, 382, 86),
      color: const Color(0xff665cc3),
      depth: .47,
      spread: 15.0,
    ),
    (
      path: Path()
        ..moveTo(-29, 276)
        ..cubicTo(50, 191, 94, 280, 160, 253)
        ..cubicTo(205, 217, 256, 264, 333, 242),
      color: const Color(0xff6358bb),
      depth: .75,
      spread: 25.0,
    ),
    (
      path: Path()
        ..moveTo(1040, 100)
        ..cubicTo(998, 106, 992, 163, 953, 169)
        ..cubicTo(899, 162, 965, 241, 891, 232)
        ..cubicTo(856, 215, 816, 247, 721, 229),
      color: const Color(0xff329fa8),
      depth: .85,
      spread: 26.0,
    ),
    (
      path: Path()
        ..moveTo(1030, 267)
        ..cubicTo(957, 210, 920, 311, 875, 270)
        ..quadraticBezierTo(845, 242, 804, 272),
      color: const Color(0xff4b53a2),
      depth: .67,
      spread: 17.0,
    ),
  ];
  static final _threads = [
    for (final (i, layer) in _layers.indexed)
      _seedThreads(layer.path, layer.spread, 176 + i * 167),
  ];
  static final _embers = _seedEmbers();
  final _paint = Paint()..strokeCap = StrokeCap.round;

  static List<_CloudThread> _seedThreads(Path path, double spread, int seed) {
    final random = math.Random(seed);
    final metric = path.computeMetrics().first;
    final threads = <_CloudThread>[];
    for (var i = 0; i < 43; i++) {
      final line = Path();
      final start = random.nextDouble() * .28;
      final end = .63 + random.nextDouble() * .365;
      final bias = (random.nextDouble() * 2 - 1);
      final phase = random.nextDouble() * 2 * math.pi;
      final frequency = 9 + random.nextDouble() * 13;
      final amplitude = .13 + random.nextDouble() * .30;
      final tint = 1 - bias.abs() * .63;
      for (var node = 0; node <= 80; node++) {
        final t = node / 80;
        final along = ui.lerpDouble(start, end, t)!;
        final tangent = metric.getTangentForOffset(along * metric.length)!;
        final normal = Offset(-tangent.vector.dy, tangent.vector.dx);
        // Variable curls, tapered ends and staggered durations give each
        // filament its own silhouette, like mist instead of parallel stripes.
        final envelope = math.sin(math.pi * t);
        final drift =
            (bias * .75 +
                math.sin(along * frequency + phase) * amplitude +
                math.sin(along * (frequency * 2.9) - phase) * .09) *
            spread *
            (.18 + .82 * envelope);
        final point = tangent.position + normal * drift;
        if (node == 0) {
          line.moveTo(point.dx, point.dy);
        } else {
          line.lineTo(point.dx, point.dy);
        }
      }
      threads.add((
        line: line,
        alpha: (.026 + random.nextDouble() * .16) * tint,
        width: .35 + random.nextDouble() * .63,
      ));
    }
    return threads;
  }

  static List<({double x, double y, double offset})> _seedEmbers() {
    final random = math.Random(138);
    return [
      for (var i = 0; i < 24; i++)
        (
          x: (i.isEven ? .04 : .73) + random.nextDouble() * .23,
          y: .12 + random.nextDouble() * .48,
          offset: random.nextDouble(),
        ),
    ];
  }

  void paint(
    Canvas canvas,
    Size viewport,
    Offset parallax,
    double phase,
    double pulse,
    bool economical,
  ) {
    canvas.save();
    canvas.scale(viewport.width / 1000, viewport.height / 565);
    _paint.style = PaintingStyle.stroke;
    for (final (index, layer) in _layers.indexed) {
      canvas.save();
      canvas.translate(
        parallax.dx * 150 * layer.depth + math.sin(phase) * 9 * layer.depth,
        parallax.dy * 116 * layer.depth + math.cos(phase) * 6 * layer.depth,
      );
      final threads = _threads[index];
      for (var i = 0; i < threads.length; i += economical ? 2 : 1) {
        final thread = threads[i];
        _paint
          ..strokeWidth = thread.width * (economical ? 1.35 : 1)
          ..color = layer.color.withValues(
            alpha:
                thread.alpha *
                (economical ? 1.30 : 1) *
                (.90 + .14 * math.sin(phase + index)),
          );
        canvas.drawPath(thread.line, _paint);
      }
      canvas.restore();
    }

    for (var i = 0; i < _embers.length; i += economical ? 2 : 1) {
      final ember = _embers[i];
      final age = (ember.offset + phase / (2 * math.pi)) % 1;
      final glint = math.sin(age * math.pi);
      final position = Offset(
        ember.x * 1000 + parallax.dx * 90 + age * (i.isEven ? -28 : 31),
        (ember.y - age * .08) * 565 + parallax.dy * 55,
      );
      _paint
        ..style = PaintingStyle.fill
        ..color = const Color(0xfff7a45a).withValues(alpha: glint * .10);
      canvas.drawCircle(position, i % 5 == 0 ? 3.2 : 1.7, _paint);
      _paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = i % 5 == 0 ? 1.12 : .65
        ..color = const Color(0xffffba75).withValues(
          alpha: glint * (i % 5 == 0 ? .76 : .32) * (1 + .17 * pulse),
        );
      canvas.drawLine(position, position.translate(-2.2, 1.75), _paint);
    }
    canvas.restore();
  }
}
