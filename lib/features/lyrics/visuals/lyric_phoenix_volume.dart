part of 'lyric_phoenix_stage.dart';

typedef _PhoenixSeed = ({
  double x,
  double y,
  double z,
  int pigment,
  int opacity,
});

typedef _PhoenixPointWriter =
    void Function(
      double x,
      double y,
      double z,
      int pigment,
      int opacity, {
      required bool volume,
    });

typedef _SilhouetteCell = (int, int);

_SilhouetteCell _featherCell(_PhoenixSeed seed) =>
    ((seed.x * 102).floor(), (seed.y * 102).floor());

/// Put another surface behind the authored pattern and sample the feather
/// edges between them. Its thickness tapers from the wing root to the
/// individual filaments. The same joints drive the front and reverse faces.
void _addPhoenixFeatherVolume(
  List<_PhoenixSeed> seeds,
  _PhoenixPointWriter add,
) {
  final silhouette = <_SilhouetteCell>{
    for (final seed in seeds) _featherCell(seed),
  };
  for (var index = 0; index < seeds.length; index += 3) {
    final seed = seeds[index];
    final (column, row) = _featherCell(seed);
    final edge =
        !silhouette.contains((column - 1, row)) ||
        !silhouette.contains((column + 1, row)) ||
        !silhouette.contains((column, row - 1)) ||
        !silhouette.contains((column, row + 1));
    final shoulder =
        (1 - _ramp(.09, .69, seed.x.abs())) * (1 - _ramp(.025, .27, seed.y));
    final thickness = .012 + .042 * shoulder;
    final shade = math.max(0, seed.opacity - 1);
    add(
      seed.x - .009 * shoulder,
      seed.y + .004 * shoulder,
      seed.z - thickness,
      seed.pigment,
      shade,
      volume: true,
    );
    if (!edge) continue;
    // The edge strips close each feather without filling the spaces between
    // the rays of the crest or the gaps in the original tail pattern.
    for (final fraction in [.34, .68]) {
      add(
        seed.x - .009 * shoulder * fraction,
        seed.y + .004 * shoulder * fraction,
        seed.z - thickness * fraction,
        seed.pigment,
        shade,
        volume: true,
      );
    }
  }
}

/// Transverse rings from the head down to the tail root. These form a
/// continuous chest and back underneath the source image's feather detail.
/// The two last tucks follow the sweep of the tail at the repaired joint.
void _addPhoenixBodyVolume(_PhoenixPointWriter add) {
  // Offset Y, center X, width radius, near Z, far Z.
  const sections = [
    (-.272, -.033, .006, -.044, -.048),
    (-.251, -.030, .025, -.037, -.080),
    (-.221, -.026, .036, -.033, -.104),
    (-.192, -.033, .028, -.038, -.101),
    (-.166, -.044, .020, -.044, -.095),
    (-.126, -.038, .021, -.044, -.106),
    (-.092, -.022, .034, -.036, -.120),
    (-.051, -.015, .057, -.027, -.151),
    (-.011, -.031, .074, -.024, -.172),
    (.028, -.050, .069, -.029, -.164),
    (.066, -.075, .051, -.038, -.135),
    (.101, -.097, .039, -.047, -.109),
    (.132, -.108, .024, -.050, -.089),
    (.158, -.110, .004, -.054, -.060),
  ];

  double mix(double a, double b, double t) => a + (b - a) * t;

  for (var band = 0; band < sections.length - 1; band++) {
    final a = sections[band], b = sections[band + 1];
    final rows = ((b.$1 - a.$1) / .0034).ceil();
    for (var row = 0; row < rows; row++) {
      final t = row / rows;
      final y = mix(a.$1, b.$1, t);
      final width = mix(a.$3, b.$3, t);
      final center = mix(a.$2, b.$2, t);
      final near = mix(a.$4, b.$4, t);
      final far = mix(a.$5, b.$5, t);
      final count = (width * 1100).round().clamp(10, 72);
      for (var dot = 0; dot < count; dot++) {
        final angle = math.pi * 2 * (dot + (row.isOdd ? .5 : 0)) / count;
        final z = math.cos(angle);
        final x = center + width * math.sin(angle);
        final tail = _ramp(.028, .12, y);
        // Warm chest feathering grades into the jade tail. The foremost
        // points across the seam remain visible even at the resting angle.
        final warm = z > .18 ? 19 : 11;
        final jade = z > .18 ? 17 : 7;
        final pigment = tail > .67
            ? jade
            : tail < .28
            ? warm
            : (dot.isEven ? warm : jade);
        final seamFront = y >= .028 && y <= .119 && z >= .25;
        add(
          x,
          y,
          (near + far) * .5 + (near - far) * z * .5,
          pigment,
          seamFront ? 4 : 2 + (z > .5 ? 1 : 0),
          volume: !seamFront,
        );
      }
    }
  }
}
