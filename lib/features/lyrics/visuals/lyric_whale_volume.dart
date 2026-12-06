part of 'lyric_whale_stage.dart';

const _volumeFlag = 16;
const _restViewPectoralFlag = 32;
const _pectoralBodyPatternFlag = 64;

/// Longitudinal sections through the whale's local coordinates. Each section
/// is (x, back height, belly height, near depth, far depth). The silhouette
/// follows the authored cloud; the last sections taper into the fluke hinge.
const _whaleSections = [
  (-479.0, 22.0, 23.0, 1.0, -1.0),
  (-458.0, -10.0, 65.0, 18.0, -23.0),
  (-420.0, -31.0, 72.0, 32.0, -37.0),
  (-380.0, -48.0, 78.0, 43.0, -53.0),
  (-340.0, -63.0, 81.0, 53.0, -66.0),
  (-300.0, -83.0, 88.0, 62.0, -79.0),
  (-258.0, -94.0, 99.0, 70.0, -91.0),
  (-220.0, -102.0, 108.0, 77.0, -98.0),
  (-177.0, -116.0, 112.0, 84.0, -101.0),
  (-137.0, -127.0, 110.0, 89.0, -97.0),
  (-95.0, -138.0, 106.0, 89.0, -93.0),
  (-52.0, -149.0, 101.0, 89.0, -87.0),
  (-12.0, -159.0, 87.0, 88.0, -81.0),
  (31.0, -176.0, 66.0, 87.0, -75.0),
  (72.0, -192.0, 44.0, 84.0, -67.0),
  (109.0, -203.0, 30.0, 81.0, -61.0),
  (149.0, -199.0, 2.0, 76.0, -53.0),
  (190.0, -185.0, -28.0, 67.0, -46.0),
  (231.0, -181.0, -64.0, 58.0, -37.0),
  (273.0, -173.0, -89.0, 46.0, -29.0),
  (308.0, -164.0, -118.0, 34.0, -23.0),
  (337.0, -151.0, -135.0, 22.0, -15.0),
  (357.0, -145.0, -136.0, 2.0, -2.0),
];

/// An actual closed cross-section surface supplies both flanks and the belly.
/// Keep the original, higher-detail point rows over its front-facing surface.
Iterable<_WhalePoint> _whaleBodyVolume() sync* {
  for (var segment = 0; segment < _whaleSections.length - 1; segment++) {
    final a = _whaleSections[segment], b = _whaleSections[segment + 1];
    final rows = ((b.$1 - a.$1) / 4.9).ceil();
    for (var row = 0; row < rows; row++) {
      final t = row / rows;
      final x = _mix(a.$1, b.$1, t);
      final top = _mix(a.$2, b.$2, t);
      final bottom = _mix(a.$3, b.$3, t);
      final near = _mix(a.$4, b.$4, t);
      final far = _mix(a.$5, b.$5, t);
      final yRadius = (bottom - top) * .5;
      final zRadius = (near - far) * .5;
      final count = (2 * math.pi * math.max(yRadius, zRadius) / 5.4)
          .round()
          .clamp(8, 130);
      for (var sample = 0; sample < count; sample++) {
        final theta = math.pi * 2 * (sample + (row.isOdd ? .5 : 0)) / count;
        final vertical = math.sin(theta);
        final depth = math.cos(theta);
        final position = (
          x: x + .48 * math.sin(sample * 2.9 + row),
          y: (top + bottom) * .5 + yRadius * vertical,
          z: (near + far) * .5 + zRadius * depth,
        );
        final upper = 1 - _smooth(-1, .85, vertical);
        final edge = .24 * (1 - depth.abs());
        final color = Color.lerp(
          const Color(0xff365ba4),
          const Color(0xff8bcfff),
          (upper * .64 + edge).clamp(0.0, 1.0),
        )!;
        yield _WhalePoint(
          position,
          2.32 + edge,
          1,
          color.toARGB32(),
          _volumeFlag,
        );
      }
    }
  }
}

/// The source artwork includes shaped, glowing pectorals for the resting
/// viewpoint. Retain their rounded shoulder particles with the source cloud.
Iterable<_WhalePoint> _restViewPectoralRoots() sync* {
  const roots = [
    (
      part: 1,
      from: (x: -174.0, y: 59.0, z: 18.0),
      to: (x: -163.0, y: 132.0, z: -48.0),
      widths: (35.0, 31.0),
      depths: (35.0, 17.0),
      dark: Color(0xff415fa7),
      light: Color(0xff779cde),
    ),
    (
      part: 2,
      from: (x: -36.0, y: 22.0, z: 55.0),
      to: (x: 22.0, y: 87.0, z: 104.0),
      widths: (35.0, 42.0),
      depths: (30.0, 19.0),
      dark: Color(0xff4667aa),
      light: Color(0xff78b8df),
    ),
  ];
  for (final fin in roots) {
    const rows = 35, columns = 50;
    for (var row = 0; row <= rows; row++) {
      final t = row / rows;
      final middle = math.sin(math.pi * t);
      final centerX = _mix(fin.from.x, fin.to.x, t);
      final centerY = _mix(fin.from.y, fin.to.y, t);
      final centerZ = _mix(fin.from.z, fin.to.z, t);
      final width =
          _mix(fin.widths.$1, fin.widths.$2, t) * (.66 + .34 * middle);
      final depth =
          _mix(fin.depths.$1, fin.depths.$2, t) * (.64 + .36 * middle);
      // Feather the overlap into the existing particle rows at both ends.
      final overlap = _smooth(.015, .24, t) * (1 - _smooth(.70, 1, t));
      for (var sample = 0; sample < columns; sample++) {
        final jitter = math.sin(sample * 8.13 + row * 3.37);
        final angle =
            math.pi *
            2 *
            (sample + .25 * jitter + (row.isOdd ? .5 : 0)) /
            columns;
        final side = math.cos(angle);
        final z = math.sin(angle);
        final tint = (.27 + .32 * z + .16 * t).clamp(0.0, 1.0);
        final color = Color.lerp(fin.dark, fin.light, tint)!.withValues(
          alpha: (.26 + .43 * overlap) * (.81 + .14 * z + .05 * jitter),
        );
        yield _WhalePoint(
          (
            x: centerX + width * side + .65 * jitter,
            y:
                centerY +
                side * side * (5 + 1.5 * middle) -
                4 * side +
                .86 * jitter,
            z: centerZ + depth * z,
          ),
          2.24 + .22 * z.abs() + .18 * jitter,
          _smooth(.09, .98, t) * .49,
          color.toARGB32(),
          fin.part | _restViewPectoralFlag,
        );
      }
    }
  }
}

/// Sample both chest fins from the same shoulder section. Only the span
/// changes sign, so orbiting the whale reveals the same attachment on either
/// flank. The rounded root stays fixed while the thin tip follows the stroke.
Iterable<_WhalePoint> _whalePectorals() sync* {
  const sections = [
    // Tailward sweep, drop, lateral span, half chord, half thickness.
    (0.0, 0.0, -17.0, 30.0, 19.0),
    (18.0, 12.0, 5.0, 42.0, 17.0),
    (43.0, 35.0, 30.0, 45.0, 14.0),
    (82.0, 57.0, 58.0, 42.0, 11.0),
    (126.0, 80.0, 87.0, 35.0, 8.0),
    (175.0, 97.0, 112.0, 23.0, 5.0),
    (217.0, 106.0, 126.0, 11.0, 2.6),
    (234.0, 107.0, 129.0, 1.2, .8),
  ];
  for (final side in [-1, 1]) {
    final hinge = _pectoralHinge(side);
    for (var section = 0; section < sections.length - 1; section++) {
      final a = sections[section], b = sections[section + 1];
      final rows = ((b.$1 - a.$1 + b.$3 - a.$3) / 4.8).ceil();
      for (var row = 0; row < rows; row++) {
        final t = row / rows;
        final progress = (section + t) / (sections.length - 1);
        final x = hinge.x + _mix(a.$1, b.$1, t);
        final y = hinge.y + _mix(a.$2, b.$2, t);
        final z = hinge.z + side * _mix(a.$3, b.$3, t);
        final chord = _mix(a.$4, b.$4, t);
        final thickness = _mix(a.$5, b.$5, t);
        final samples = (chord * 1.25).round().clamp(8, 50);
        final attached = _smooth(.02, .22, progress);
        for (var i = 0; i < samples; i++) {
          final angle = 2 * math.pi * (i + (row.isOdd ? .5 : 0)) / samples;
          final across = math.cos(angle);
          final face = math.sin(angle);
          final dx = chord * across;
          final jitter = math.sin(i * 7.23 + row * 3.11 + section * 2.4);
          final color = Color.lerp(
            const Color(0xff3b69b2),
            const Color(0xffb8ebff),
            (.42 + .25 * face.abs() + .22 * progress + .07 * jitter).clamp(
              0.0,
              1.0,
            ),
          )!.withValues(alpha: .24 + attached * (.44 + .11 * face.abs()));
          yield _WhalePoint(
            (
              x: x + dx + .53 * jitter,
              y: y - dx * .46 + thickness * face + .62 * jitter,
              z: z - side * (dx * .32 - thickness * face * .60),
            ),
            2.21 + .15 * jitter,
            _smooth(.07, .82, progress),
            color.toARGB32(),
            side < 0 ? 1 : 2,
          );
        }
      }
    }
  }
}

/// The source fin masks also cover a few rows of the whale's skin. Transfer
/// those rows back onto the closed body at their original screen positions.
Iterable<_WhalePoint> _whalePectoralBodyPattern(
  List<_WhalePoint> authored,
) sync* {
  for (final point in authored) {
    if (point.part != 1 && point.part != 2) continue;
    final position = point.position;
    final rest = (_focalDistance - position.z) / _focalDistance;
    final screenX = _originX + position.x / rest;
    final screenY = _originY + position.y / rest;
    var front = 92.0;
    for (var z = front - 5; z > -103; z -= 5) {
      final sample = _unproject(screenX, screenY, z);
      if (!_insideWhaleBody(sample)) {
        front = z;
        continue;
      }
      // Refine the first ray/surface intersection to keep the pattern on
      // the lit flank as the camera turns away from the source view.
      var back = z;
      for (var i = 0; i < 5; i++) {
        final middle = (front + back) * .5;
        if (_insideWhaleBody(_unproject(screenX, screenY, middle))) {
          back = middle;
        } else {
          front = middle;
        }
      }
      yield _WhalePoint(
        _unproject(screenX, screenY, back),
        point.size,
        1,
        point.color,
        (point.flags & 8) | _pectoralBodyPatternFlag,
      );
      break;
    }
  }
}

bool _insideWhaleBody(_Point3 point) {
  for (var i = 1; i < _whaleSections.length; i++) {
    final b = _whaleSections[i];
    if (point.x > b.$1) continue;
    final a = _whaleSections[i - 1];
    if (point.x < a.$1) return false;
    final t = (point.x - a.$1) / (b.$1 - a.$1);
    final top = _mix(a.$2, b.$2, t), bottom = _mix(a.$3, b.$3, t);
    final near = _mix(a.$4, b.$4, t), far = _mix(a.$5, b.$5, t);
    final y = (2 * point.y - bottom - top) / (bottom - top);
    final z = (2 * point.z - near - far) / (near - far);
    return y * y + z * z <= 1;
  }
  return false;
}

/// Add a back surface to the original flukes and the rest-view pectorals.
Iterable<_WhalePoint> _whaleFinVolume(List<_WhalePoint> authored) sync* {
  for (var i = 0; i < authored.length; i += 2) {
    final point = authored[i];
    if (point.part == 0 || point.glow) continue;
    final (x: x, y: y, z: z) = point.position;
    final thickness = _mix(26, 6, _smooth(0, 1, point.skin));
    final color = Color.lerp(Color(point.color), const Color(0xff5269b8), .32)!;
    yield _WhalePoint(
      (x: x, y: y + 1.8, z: z + (point.part == 1 ? thickness : -thickness)),
      point.size * .89,
      point.skin,
      color.toARGB32(),
      point.flags | _volumeFlag,
    );
  }
}
