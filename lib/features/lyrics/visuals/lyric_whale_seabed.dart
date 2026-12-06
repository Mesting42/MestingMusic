part of 'lyric_whale_stage.dart';

/// Projection math shared by the whale, spray and the terrain parallax. At rest, all points project back to
/// their authored positions instead of shifting the approved composition.
class _WhaleCamera {
  _WhaleCamera(Offset angles)
    : yaw = _rotate(angles.dx),
      pitch = _rotate(angles.dy);

  final _Rotation yaw, pitch;
  double x = 0, y = 0, scale = 1;

  void put(double u, double v, double w) {
    final z = w * yaw.c - u * yaw.s;
    final depth = v * pitch.s + z * pitch.c;
    scale = _focalDistance / math.max(180.0, _focalDistance - depth);
    x = _originX + (u * yaw.c + w * yaw.s) * scale;
    y = _originY + (v * pitch.c - z * pitch.s) * scale;
  }

  void putScreen(double screenX, double screenY, double z) {
    final rest = 1 - z / _focalDistance;
    put((screenX - _originX) * rest, (screenY - _originY) * rest, z);
  }
}

class _SeabedPoint {
  const _SeabedPoint(
    this.u,
    this.v,
    this.depth,
    this.diameter,
    this.color,
    this.soft,
  );

  final double u, v, depth, diameter;
  final int color;
  final bool soft;

  static List<_SeabedPoint> load(ByteData asset) {
    // MSB1, little endian. The guides for crest height, material and light
    // were sampled from the approved mockup. Each 24-byte record is XY in
    // viewport fractions, depth in stage units, sprite size, ARGB, and pass.
    const endian = Endian.little;
    if (asset.lengthInBytes < 8 || asset.getUint32(0) != 0x4d534231) {
      throw const FormatException('Invalid whale seabed asset');
    }
    final count = asset.getUint32(4, endian);
    if (count == 0 || asset.lengthInBytes != 8 + count * 24) {
      throw const FormatException('Invalid whale seabed particle count');
    }
    return List.generate(count, (index) {
      final offset = 8 + index * 24;
      return _SeabedPoint(
        asset.getFloat32(offset, endian),
        asset.getFloat32(offset + 4, endian),
        asset.getFloat32(offset + 8, endian),
        asset.getFloat32(offset + 12, endian),
        asset.getUint32(offset + 16, endian),
        asset.getUint32(offset + 20, endian) != 0,
      );
    }, growable: false);
  }
}

/// Draw complete ridges into the viewport from independent points. The
/// contour and chroma stay recognizable between beats while low frequencies
/// change their heights and release waves travel across the slope.
class _WhaleSeabed {
  static const _tau = 2 * math.pi;
  final _paint = Paint();
  final _points = _WhalePointAtlas();
  final _waterPoints = LyricParticleBuffer();
  final _projectedPoint = LyricStageProjection(Offset.zero);
  _WhaleWater? _water;
  _SeabedLayout? _layout;

  void draw(
    Canvas canvas,
    Size size,
    Rect whaleFrame,
    _WhaleCamera camera,
    LyricWhaleAssets assets,
    double time,
    double bass,
    double beat,
    double sweep,
    bool economical, {
    required bool albumBackground,
  }) {
    var water = _water;
    if (water == null || water.size != size || water.economical != economical) {
      water = _water = _WhaleWater(size, economical);
    }
    var layout = _layout;
    if (layout == null ||
        layout.size != size ||
        layout.source != assets._floor ||
        layout.economical != economical) {
      layout = _layout = _SeabedLayout(
        size,
        whaleFrame,
        assets._floor,
        economical,
      );
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _drawWater(canvas, water, layout, camera, time, albumBackground);
    _drawFloor(canvas, layout, camera, assets._dots, time, bass, beat, sweep);
    canvas.restore();
  }

  void _drawWater(
    Canvas canvas,
    _WhaleWater water,
    _SeabedLayout layout,
    _WhaleCamera camera,
    double time,
    bool albumBackground,
  ) {
    final bounds = Offset.zero & water.size;
    for (final shader
        in albumBackground ? water.lights.skip(1) : water.lights) {
      _paint.shader = shader;
      canvas.drawRect(bounds, _paint);
    }
    _paint.shader = null;

    _waterPoints.reset();
    final phase = time / _loop * _tau;
    for (final mote in water.motes) {
      final u = mote.u + math.sin(phase + mote.phase) * .003;
      final v = mote.v + math.cos(phase + mote.phase) * .003;
      camera.putScreen(layout.stageX(u), layout.stageY(v), mote.z);
      _projectedPoint.x = layout.viewX(camera.x);
      _projectedPoint.y = layout.viewY(camera.y);
      _waterPoints.add(
        _projectedPoint,
        pigment: mote.glow > 1 ? 1 : 0,
        glow: mote.glow,
      );
    }
    for (final current in water.currents) {
      camera.putScreen(
        layout.stageX(current.u + math.sin(phase + current.phase) * .009),
        layout.stageY(current.v + math.cos(phase + current.phase) * .006),
        current.z,
      );
      _projectedPoint.x = layout.viewX(camera.x);
      _projectedPoint.y = layout.viewY(camera.y);
      _waterPoints.add(_projectedPoint, pigment: 1, glow: current.glow);
    }
    _waterPoints.draw(
      canvas,
      const Color(0xff18425d),
      const Color(0xff417c9f),
      water.unit * 1.6,
    );
  }

  void _drawFloor(
    Canvas canvas,
    _SeabedLayout layout,
    _WhaleCamera camera,
    ui.Image dots,
    double time,
    double bass,
    double beat,
    double sweep,
  ) {
    _points.reset(layout.points.length);
    final phase = time * _tau / _loop;
    final waveA = (time - 1.0) % _loop;
    final waveB = (time - 4.85) % _loop;
    for (final p in layout.points) {
      final drift = math.sin(phase + p.wavePhase);
      final ripple =
          _wavePulse(waveA, p.rippleDistance) +
          _wavePulse(waveB, p.rippleDistance);
      final beam = beat == 0
          ? 0.0
          : beat * (1 - _smooth(.02, .17, (p.u - sweep).abs()));
      // Crest height follows the low-frequency envelope. The onset front
      // gives a sharper wave that travels across the existing seabed mesh.
      final bank = _smooth(.15, .48, (p.u - .5).abs());
      final lift =
          1.8 * drift +
          p.lift * (bass * (.82 + .36 * drift) + beam * .54) +
          (6 + 4 * bank) * ripple;
      camera.put(p.x, p.y - lift, p.depth);
      final x = layout.viewX(camera.x);
      final y = layout.viewY(camera.y);
      if (x < -18 ||
          x > layout.size.width + 18 ||
          y < -18 ||
          y > layout.size.height + 18) {
        continue;
      }
      final light =
          1 + ripple * (p.soft ? .62 : 1.1) + beam * (p.soft ? .68 : 1.55);
      _points.add(
        x,
        y,
        p.diameter * camera.scale,
        light == 1 ? p.color : _tint(p.color, light),
        p.soft,
      );
    }
    _points.draw(canvas, dots);
  }

  static double _wavePulse(double age, double distance) {
    if (age > 3.6) return 0;
    final front = (distance - (.04 + age * .235)).abs();
    if (front >= .055) return 0;
    return (1 - _smooth(.006, .055, front)) *
        _smooth(0, .23, age) *
        (1 - _smooth(1.0, 3.6, age));
  }
}

int _tint(int color, double amount) {
  int channel(int shift) =>
      (((color >>> shift) & 255) * amount).round().clamp(0, 255);
  return 0xff000000 | channel(16) << 16 | channel(8) << 8 | channel(0);
}

class _WhaleWater {
  _WhaleWater(this.size, this.economical) {
    final bounds = Offset.zero & size;
    lights = [
      const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xff03101b), Color(0xff020a14), Color(0xff020b17)],
        stops: [0, .58, 1],
      ).createShader(bounds),
      const RadialGradient(
        center: Alignment(-.87, -1.07),
        radius: .81,
        colors: [Color(0x64206177), Color(0x00206177)],
      ).createShader(bounds),
      const RadialGradient(
        center: Alignment(.92, -1.11),
        radius: .65,
        colors: [Color(0x58277494), Color(0x00277494)],
      ).createShader(bounds),
      const RadialGradient(
        center: Alignment(.03, .84),
        radius: .68,
        colors: [Color(0x19235061), Color(0x00235061)],
      ).createShader(bounds),
    ];
    final seed = math.Random(14062);
    motes = List.generate(
      economical ? 170 : 360,
      (_) => (
        u: seed.nextDouble(),
        v: seed.nextDouble(),
        z: -340 + seed.nextDouble() * 270,
        phase: seed.nextDouble() * 2 * math.pi,
        glow: (seed.nextDouble() * 3).floor(),
      ),
      growable: false,
    );
    // The two faint particle currents use the same point buffer as the
    // surrounding water. The center remains clear behind the active lyric.
    currents = [
      for (var side = 0; side < 2; side++)
        for (var i = 0; i < (economical ? 42 : 88); i++)
          _currentMote(seed, side),
    ];
  }

  static ({double u, double v, double z, double phase, int glow}) _currentMote(
    math.Random random,
    int side,
  ) {
    final t = random.nextDouble();
    final scatter = (random.nextDouble() - .5) * math.sin(math.pi * t);
    return (
      u: (side == 0 ? -.035 + t * .29 : 1.045 - t * .31) + .018 * scatter,
      v:
          (side == 0 ? .15 + .22 * t : .11 + .17 * t) +
          .027 * math.sin(t * math.pi * 2) +
          .095 * scatter,
      z: -295 + random.nextDouble() * 124,
      phase: t * 6.1,
      glow: random.nextDouble() > .94 ? 2 : 0,
    );
  }

  final Size size;
  final bool economical;
  late final List<ui.Shader> lights;
  late final List<({double u, double v, double z, double phase, int glow})>
  motes,
  currents;
  double get unit => (size.shortestSide / 650).clamp(.58, 1.8);
}

typedef _ProjectedSeabedPoint = ({
  double u,
  double x,
  double y,
  double depth,
  double diameter,
  int color,
  bool soft,
  double wavePhase,
  double rippleDistance,
  double lift,
});

/// Convert the authored front projection into the camera's coordinate
/// system once per viewport, including an overscan behind the crop. Past
/// the left/right edges the ridge silhouette continues during a drag.
class _SeabedLayout {
  _SeabedLayout(this.size, this.frame, this.source, this.economical)
    : scale = frame.width / _referenceSize.width {
    final tailX = (frame.left + frame.width * .835) / size.width;
    final projected = <_ProjectedSeabedPoint>[];
    for (var index = 0; index < source.length; index++) {
      final p = source[index];
      if (economical && index % (p.soft ? 3 : 2) != 0) continue;
      final diameter =
          p.diameter *
          size.height /
          _referenceSize.height *
          (economical ? (p.soft ? 1.55 : 1.25) : 1);
      void add(double u, double v) {
        final rest = _unproject(stageX(u), stageY(v), p.depth);
        final dx = u - tailX, dy = (v - .75) * 1.65;
        projected.add((
          u: u,
          x: rest.x,
          y: rest.y,
          depth: rest.z,
          diameter: diameter,
          soft: p.soft,
          color: p.color,
          wavePhase: u * 7 - v * 12,
          rippleDistance: math.sqrt(dx * dx + dy * dy),
          lift: 11 + p.v * 21,
        ));
      }

      add(p.u, p.v);
      // The effect image was composed for the rest camera. Extend the far
      // sides and valley floor outside that crop so they do not end on-screen
      // during a large drag. Use fewer seeds outside the authored frame.
      if (index.isOdd) continue;
      final edge = p.u < .33
          ? -p.u * 1.42
          : p.u > .67
          ? 1 + (1 - p.u) * 1.42
          : null;
      final lower = p.v > .82 ? 1 + (1 - p.v) * 1.36 : null;
      if (edge != null) add(edge, p.v);
      if (lower != null) add(p.u, lower);
      if (edge != null && lower != null) add(edge, lower);
    }
    points = projected;
  }

  final Size size;
  final Rect frame;
  final List<_SeabedPoint> source;
  final bool economical;
  final double scale;
  late final List<_ProjectedSeabedPoint> points;
  double stageX(double u) => (size.width * u - frame.left) / scale;
  double stageY(double v) => (size.height * v - frame.top) / scale;
  double viewX(double x) => frame.left + x * scale;
  double viewY(double y) => frame.top + y * scale;
}
