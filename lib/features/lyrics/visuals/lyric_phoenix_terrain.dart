part of 'lyric_phoenix_stage.dart';

/// The approved basin, lotus and reflection are projected on one mesh. Its
/// hand-traced upper edge excludes the reference bird, lyrics and controls.
class _PhoenixTerrain {
  final _fine = _BasinMesh(columns: 62, rows: 23);
  final _economical = _BasinMesh(columns: 30, rows: 14);
  final _surface = Paint()..filterQuality = FilterQuality.medium;
  final _light = Paint()..strokeCap = StrokeCap.round;
  final _fronts = <({double phase, double strength})>[];
  int? _lastOnset;
  ui.Image? _image;

  void dispose() {
    _surface.shader?.dispose();
    _surface.shader = null;
    _image = null;
  }

  static const _center = Offset(.5, .792);

  // The bird grips the inner petals just behind the brightest petal edge.
  static Offset perch(Size viewport) =>
      Offset(viewport.width * .498, viewport.height * .768);
  static const _gold = Color(0xffffd99d);
  static const _aqua = Color(0xff83f6e7);

  void paint(
    Canvas canvas,
    Size viewport,
    ui.Image texture,
    Offset parallax,
    double phase,
    MusicRhythmFrame rhythm,
    double intensity,
    bool economical,
  ) {
    if (!identical(_image, texture)) {
      dispose();
      _image = texture;
      _surface.shader = ui.ImageShader(
        texture,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.identity().storage,
      );
      _fine.bind(texture);
      _economical.bind(texture);
    }
    final bass = (rhythm.bass * intensity).clamp(0.0, 1.1);
    final pulse = (rhythm.pulse * intensity).clamp(0.0, 1.1);
    final mesh = economical ? _economical : _fine;
    final geometry = mesh.project(viewport, parallax, phase, bass, pulse);
    try {
      canvas.drawVertices(geometry, BlendMode.modulate, _surface);
    } finally {
      geometry.dispose();
    }
    _paintBeat(canvas, viewport, phase, rhythm, pulse, economical);
  }

  void _paintBeat(
    Canvas canvas,
    Size viewport,
    double phase,
    MusicRhythmFrame rhythm,
    double pulse,
    bool economical,
  ) {
    if (rhythm.available && rhythm.onset != _lastOnset && pulse > .13) {
      _fronts.add((phase: phase, strength: pulse));
      if (_fronts.length > 4) _fronts.removeAt(0);
    }
    _lastOnset = rhythm.onset;
    const turn = math.pi * 2;
    _fronts.removeWhere((wave) => (phase - wave.phase + turn) % turn > 1.55);
    final core = Offset(
      viewport.width * _center.dx,
      viewport.height * _center.dy,
    );
    final scale = viewport.shortestSide;
    if (pulse > .01) {
      final radius = scale * (.055 + pulse * .024);
      _light
        ..style = PaintingStyle.fill
        ..color = Colors.white
        ..shader = RadialGradient(
          colors: [
            _aqua.withValues(alpha: .19 * pulse),
            _aqua.withValues(alpha: .04 * pulse),
            _aqua.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: core, radius: radius));
      canvas.drawCircle(core, radius, _light);
      _light.shader = null;
    }

    _light.style = PaintingStyle.stroke;
    for (final wave in _fronts) {
      final age = ((phase - wave.phase + turn) % turn) / 1.55;
      final radius = .06 + age * .37;
      final reflection = Rect.fromCenter(
        center: core.translate(0, viewport.height * .029),
        width: viewport.width * radius * 2,
        height: viewport.height * radius * .65,
      );
      final glint = wave.strength * (1 - age) * (.55 + .45 * age);
      final segments = economical ? 14 : 25;
      for (var i = 0; i < segments; i++) {
        final angle = turn * i / segments + wave.phase * .20;
        final flicker = .62 + .38 * math.sin(i * 2.7 + wave.phase);
        _light
          ..strokeWidth = scale * (.0011 + flicker * .0007)
          ..color = (i % 4 == 0 ? _aqua : _gold).withValues(
            alpha: glint * (.23 + flicker * .41),
          );
        canvas.drawArc(
          reflection,
          angle,
          turn / segments * (.49 + flicker * .31),
          false,
          _light,
        );
      }
    }
  }
}

/// Keeps all texture coordinates and triangle indices fixed. A shallow warp
/// moves the outer slopes with the bass and the petals around a fixed base.
class _BasinMesh {
  _BasinMesh({required this.columns, required this.rows})
    : _normalized = Float32List(columns * rows * 2),
      _positions = Float32List(columns * rows * 2),
      _uv = Float32List(columns * rows * 2),
      _color = Int32List(columns * rows),
      _lotus = Float32List(columns * rows),
      _edge = Float32List(columns * rows),
      _indices = Uint16List((columns - 1) * (rows - 1) * 6) {
    var triangle = 0;
    for (var column = 0; column < columns; column++) {
      final x = column / (columns - 1);
      final top = _horizonAt(x);
      for (var row = 0; row < rows; row++) {
        final index = row * columns + column;
        final t = row / (rows - 1);
        final y = top + (1 - top) * t;
        _normalized[index * 2] = x;
        _normalized[index * 2 + 1] = y;
        final fade = _ramp(0, .014, y - top);
        _color[index] = (255 * fade).round() << 24 | 0x00ffffff;
        final dx = (x - .5) / .205;
        final dy = (y - .758) / .106;
        _lotus[index] = 1 - _ramp(.62, 1.18, dx * dx + dy * dy);
        _edge[index] =
            _ramp(0, .15, x) * (1 - _ramp(.85, 1, x)) * (1 - _ramp(.94, 1, y));
        if (column == columns - 1 || row == rows - 1) continue;
        final below = index + columns;
        _indices[triangle++] = index;
        _indices[triangle++] = below;
        _indices[triangle++] = index + 1;
        _indices[triangle++] = index + 1;
        _indices[triangle++] = below;
        _indices[triangle++] = below + 1;
      }
    }
  }

  final int columns, rows;
  final Float32List _normalized, _positions, _uv, _lotus, _edge;
  final Int32List _color;
  final Uint16List _indices;

  // These normalized coordinates trace the open sky immediately above the
  // ridges, then dip under the phoenix and final contextual lyric line.
  static const _horizon = [
    Offset(0, .590),
    Offset(.052, .590),
    Offset(.103, .619),
    Offset(.160, .641),
    Offset(.240, .657),
    Offset(.310, .657),
    Offset(.392, .657),
    Offset(.457, .647),
    Offset(.5, .640),
    Offset(.556, .647),
    Offset(.624, .657),
    Offset(.71, .659),
    Offset(.773, .650),
    Offset(.826, .620),
    Offset(.867, .572),
    Offset(.907, .520),
    Offset(.943, .482),
    Offset(.98, .486),
    Offset(1, .503),
  ];

  static double _horizonAt(double x) {
    for (var i = 1; i < _horizon.length; i++) {
      final right = _horizon[i];
      if (x > right.dx) continue;
      final left = _horizon[i - 1];
      final progress = (x - left.dx) / (right.dx - left.dx);
      return ui.lerpDouble(left.dy, right.dy, progress)!;
    }
    return _horizon.last.dy;
  }

  void bind(ui.Image image) {
    for (var i = 0; i < _normalized.length; i += 2) {
      _uv[i] = _normalized[i] * (image.width - 1);
      _uv[i + 1] = _normalized[i + 1] * (image.height - 1);
    }
  }

  ui.Vertices project(
    Size viewport,
    Offset parallax,
    double phase,
    double bass,
    double pulse,
  ) {
    for (var i = 0; i < _lotus.length; i++) {
      final position = i * 2;
      final x = _normalized[position], y = _normalized[position + 1];
      final lotus = _lotus[i];
      final edge = _edge[i];
      final landscape = 1 - lotus;
      final basinDrift = parallax.dx * .032 * landscape;
      final ridgeLift =
          bass *
          math.sin(x * 22 - y * 10 + phase * 3) *
          (.0025 + .008 * (x - .5).abs()) *
          landscape;
      final petalLift = lotus * (.79 - y) * (.07 * bass + .10 * pulse);
      final petalSpread = lotus * (x - .5) * (.035 * bass + .030 * pulse);
      _positions[position] =
          (x + basinDrift * edge + petalSpread) * viewport.width;
      _positions[position + 1] =
          (y -
              petalLift +
              (ridgeLift + parallax.dy * .031 * landscape) * edge) *
          viewport.height;
    }
    return ui.Vertices.raw(
      ui.VertexMode.triangles,
      _positions,
      textureCoordinates: _uv,
      colors: _color,
      indices: _indices,
    );
  }
}
