part of 'lyric_whale_stage.dart';

const _originX = 680.0;
const _originY = 380.0;
const _focalDistance = 1220.0;
const _loop = 8.0;

// Joint positions in the authored camera's world coordinates, from the
// tail stock to the hinge shared by the two flukes.
const _tailRest = [
  (47.0, -35.0),
  (142.0, -61.0),
  (230.0, -92.0),
  (298.0, -112.0),
  (356.0, -111.0),
];
const _tailAmplitude = [.023, .048, .095, .124, .141];
const _tailDelay = [.10, .38, .66, .96, 1.27];

final _restFarHinge = _unproject(516, 483, -40);
final _restNearHinge = _unproject(652, 407, 79);

/// One shoulder socket, mirrored about the middle of the chest section.
_Point3 _pectoralHinge(int side) => (x: -58.0, y: 42.0, z: 75.0 * side);

typedef _Point3 = ({double x, double y, double z});
typedef _Rotation = ({double c, double s});
typedef _TailJoint = ({double x, double y, _Rotation angle});

double _mix(double a, double b, double t) => a + (b - a) * t;

double _smooth(double lower, double upper, double value) {
  final t = ((value - lower) / (upper - lower)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

_Point3 _unproject(double x, double y, double z) {
  final factor = (_focalDistance - z) / _focalDistance;
  return (x: (x - _originX) * factor, y: (y - _originY) * factor, z: z);
}

_Rotation _rotate(double angle) => (c: math.cos(angle), s: math.sin(angle));

class _WhalePoint {
  const _WhalePoint(
    this.position,
    this.size,
    this.skin,
    this.color,
    this.flags, {
    this.orbitTarget,
  });
  final _Point3 position;
  final _Point3? orbitTarget;
  final double size, skin;
  final int color, flags;

  int get part => flags & 7;
  bool get pectoral => part == 1 || part == 2;
  bool get glow => flags & 8 != 0;

  _WhalePoint forRestView() =>
      _WhalePoint(position, size, skin, color, flags | _restViewPectoralFlag);

  _Point3 positionAtOrbit(double amount) {
    final target = orbitTarget;
    if (target == null || amount == 0) return position;
    return (
      x: _mix(position.x, target.x, amount),
      y: _mix(position.y, target.y, amount),
      z: _mix(position.z, target.z, amount),
    );
  }
}

/// Align the fin clouds by their shoulder, tip and cross-fin directions so
/// the authored highlights travel with the fin as the viewpoint changes.
class _PectoralFrame {
  _PectoralFrame(this.root, _Point3 tip, _Point3 chord, this.width) {
    final span = _difference(tip, root);
    length = math.sqrt(_dot(span, span));
    axis = _scaled(span, 1 / length);
    across = _unit(_difference(chord, _scaled(axis, _dot(chord, axis))));
    normal = (
      x: axis.y * across.z - axis.z * across.y,
      y: axis.z * across.x - axis.x * across.z,
      z: axis.x * across.y - axis.y * across.x,
    );
  }

  final _Point3 root;
  final double width;
  late final double length;
  late final _Point3 axis, across, normal;

  static _Point3 _difference(_Point3 a, _Point3 b) =>
      (x: a.x - b.x, y: a.y - b.y, z: a.z - b.z);

  static double _dot(_Point3 a, _Point3 b) => a.x * b.x + a.y * b.y + a.z * b.z;

  static _Point3 _scaled(_Point3 v, double scale) =>
      (x: v.x * scale, y: v.y * scale, z: v.z * scale);

  static _Point3 _unit(_Point3 v) => _scaled(v, 1 / math.sqrt(_dot(v, v)));

  _Point3 map(_Point3 point, _PectoralFrame target) {
    final relative = _difference(point, root);
    final along = _dot(relative, axis) / length * target.length;
    final chord = _dot(relative, across) / width * target.width;
    final depth = _dot(relative, normal);
    return (
      x:
          target.root.x +
          target.axis.x * along +
          target.across.x * chord +
          target.normal.x * depth,
      y:
          target.root.y +
          target.axis.y * along +
          target.across.y * chord +
          target.normal.y * depth,
      z:
          target.root.z +
          target.axis.z * along +
          target.across.z * chord +
          target.normal.z * depth,
    );
  }
}

final _restPectoralFrames = [
  _PectoralFrame((x: -170, y: 104, z: -27), (x: -137, y: 230, z: -116), (
    x: 1,
    y: -.12,
    z: 0,
  ), 36),
  _PectoralFrame((x: -27, y: 32, z: 80), (x: 193, y: 167, z: 147), (
    x: 1,
    y: -.70,
    z: .15,
  ), 43),
];

final _orbitPectoralFrames = [
  for (final side in [-1, 1])
    _PectoralFrame(
      _pectoralHinge(side),
      (x: 176, y: 149, z: 204.0 * side),
      (x: 1, y: -.46, z: -.32 * side),
      43,
    ),
];

_WhalePoint _withPectoralTarget(_WhalePoint point) {
  final index = point.part - 1;
  final rest = _restPectoralFrames[index];
  final orbit = _orbitPectoralFrames[index];
  final fromRest = point.flags & _restViewPectoralFlag != 0;
  final target = fromRest
      ? rest.map(point.position, orbit)
      : orbit.map(point.position, rest);
  return _WhalePoint(
    point.position,
    point.size,
    point.skin,
    point.color,
    point.flags,
    orbitTarget: target,
  );
}

class _WhalePose {
  _WhalePose(double time) {
    final gain = _smooth(.02, 1.02, time) * (1 - _smooth(6.72, _loop, time));
    final phase = time * (2 * math.pi / 3.85);
    final glide = gain * math.sin(math.pi * time / 4);
    x = -14 * glide;
    y = -12 * glide + 4.5 * gain * math.sin(phase - .5);
    z = 8 * glide;
    bank = _rotate(.057 * gain * math.sin(phase - .48));
    pitch = _rotate(.019 * gain * math.sin(phase - .33));
    nearPitch = _rotate(.125 * gain * math.sin(phase - .82));
    nearRoll = _rotate(.25 * gain * math.sin(phase - 1.06));
    farPitch = _rotate(.121 * gain * math.sin(phase - 1.49));
    farRoll = _rotate(-.25 * gain * math.sin(phase - 1.75));
    flukePitch = _rotate(.153 * gain * math.sin(phase - 1.62));
    flukeRoll = _rotate(.167 * gain * math.sin(phase - 1.78));

    for (var i = 0; i < _tailRest.length; i++) {
      final (restX, restY) = _tailRest[i];
      var jointX = restX;
      var jointY = restY;
      if (i > 0) {
        final parent = joints.last;
        final (parentX, parentY) = _tailRest[i - 1];
        final dx = restX - parentX;
        final dy = restY - parentY;
        jointX = parent.x + dx * parent.angle.c - dy * parent.angle.s;
        jointY = parent.y + dx * parent.angle.s + dy * parent.angle.c;
      }
      joints.add((
        x: jointX,
        y: jointY,
        angle: _rotate(
          _tailAmplitude[i] * gain * math.sin(phase - _tailDelay[i]),
        ),
      ));
    }
  }

  late final double x, y, z;
  late final _Rotation bank,
      pitch,
      nearPitch,
      nearRoll,
      farPitch,
      farRoll,
      flukePitch,
      flukeRoll;
  final joints = <_TailJoint>[];

  /// The chest fins rotate about local hinges. Tail movement propagates down
  /// the chain, and each fluke blends from the tail stock to its own tip.
  _Point3 transform(
    _Point3 point,
    int part,
    double skin, {
    bool restViewPectoral = false,
  }) {
    var (x: px, y: py, z: pz) = point;
    if (part == 1 || part == 2) {
      final far = part == 1;
      final hinge = restViewPectoral
          ? (far ? _restFarHinge : _restNearHinge)
          : _pectoralHinge(far ? -1 : 1);
      final swing = part == 1 ? farPitch : nearPitch;
      final roll = far ? farRoll : nearRoll;
      // The rig mirrors the far-side roll around its new socket. The authored
      // rest pose was animated with the original (unmirrored) direction.
      final rollSin = restViewPectoral && far ? -roll.s : roll.s;
      final dx = px - hinge.x, dy = py - hinge.y, dz = pz - hinge.z;
      final finY = dy * roll.c - dz * rollSin;
      px = _mix(px, hinge.x + dx * swing.c - finY * swing.s, skin);
      py = _mix(py, hinge.y + dx * swing.s + finY * swing.c, skin);
      pz = _mix(pz, hinge.z + dy * rollSin + dz * roll.c, skin);
    }

    if ((part == 0 || part >= 3) && px > _tailRest.first.$1 - 25) {
      var i = 0;
      while (i < joints.length - 2 && px > _tailRest[i + 1].$1) {
        i++;
      }
      final a = joints[i], b = joints[i + 1];
      final (arx, ary) = _tailRest[i];
      final (brx, bry) = _tailRest[i + 1];
      final influence = _smooth(
        _tailRest.first.$1 - 25,
        _tailRest.first.$1 + 46,
        px,
      );
      final blend = _smooth(arx, brx, px);
      final ax = px - arx, ay = py - ary, bx = px - brx, by = py - bry;
      final tx = _mix(
        px,
        _mix(
          a.x + ax * a.angle.c - ay * a.angle.s,
          b.x + bx * b.angle.c - by * b.angle.s,
          blend,
        ),
        influence,
      );
      final ty = _mix(
        py,
        _mix(
          a.y + ax * a.angle.s + ay * a.angle.c,
          b.y + bx * b.angle.s + by * b.angle.c,
          blend,
        ),
        influence,
      );
      if (part >= 3) {
        final tip = joints.last;
        final (restX, restY) = _tailRest.last;
        final dx = px - restX, dy = py - restY;
        final rolledY = dy * flukeRoll.c - pz * flukeRoll.s;
        final tipX = dx * flukePitch.c - rolledY * flukePitch.s;
        final tipY = dx * flukePitch.s + rolledY * flukePitch.c;
        px = _mix(tx, tip.x + tipX * tip.angle.c - tipY * tip.angle.s, skin);
        py = _mix(ty, tip.y + tipX * tip.angle.s + tipY * tip.angle.c, skin);
        pz = _mix(pz, dy * flukeRoll.s + pz * flukeRoll.c, skin);
      } else {
        px = tx;
        py = ty;
      }
    }

    final bankY = py * bank.c - pz * bank.s;
    return (
      x: px * pitch.c - bankY * pitch.s + x,
      y: px * pitch.s + bankY * pitch.c + y,
      z: py * bank.s + pz * bank.c + z,
    );
  }
}
