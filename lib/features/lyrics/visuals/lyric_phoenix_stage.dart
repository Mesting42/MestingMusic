import 'dart:math' as math;
import 'dart:typed_data' show Uint16List;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/music_rhythm.dart';
import 'lyric_fx_settings.dart';
import 'lyric_stage_camera.dart';

part 'lyric_phoenix_atmosphere.dart';
part 'lyric_phoenix_terrain.dart';
part 'lyric_phoenix_volume.dart';

const lyricPhoenixBackground = Color(0xff0b0e17);

final _phoenixModelProvider = FutureProvider.autoDispose<_PhoenixModel>((
  ref,
) async {
  final asset = await rootBundle.load(
    'assets/lyric_stage/iridescent-phoenix.bin',
  );
  final texture = await rootBundle.load(
    'assets/lyric_stage/iridescent-phoenix-basin.png',
  );
  final codec = await ui.instantiateImageCodec(
    texture.buffer.asUint8List(texture.offsetInBytes, texture.lengthInBytes),
  );
  final ui.Image basin;
  try {
    basin = (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
  if (!ref.mounted) {
    basin.dispose();
    throw StateError('The phoenix stage was closed');
  }
  ref.onDispose(basin.dispose);
  return _PhoenixModel.decode(asset, basin);
});

class LyricPhoenixStage extends ConsumerStatefulWidget {
  const LyricPhoenixStage({
    required this.animate,
    required this.economical,
    required this.fx,
    this.visible = true,
    this.orbit,
    this.onDisplayable,
    super.key,
  });

  final bool animate, economical, visible;
  final LyricFxValues fx;
  final ValueListenable<Offset>? orbit;
  final VoidCallback? onDisplayable;

  @override
  ConsumerState<LyricPhoenixStage> createState() => _LyricPhoenixStageState();
}

class _LyricPhoenixStageState extends ConsumerState<LyricPhoenixStage>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this);
  final _renderer = _PhoenixRenderer();
  bool _reported = false;

  void _updateClock() {
    if (!widget.animate) {
      _clock.stop();
      return;
    }
    _clock.repeat(
      period: Duration(
        milliseconds: (12000 / widget.fx[LyricFx.speed]).round(),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _updateClock();
  }

  @override
  void didUpdateWidget(covariant LyricPhoenixStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate ||
        widget.fx[LyricFx.speed] != oldWidget.fx[LyricFx.speed]) {
      _updateClock();
    }
    if (!widget.visible) _reported = false;
  }

  @override
  void dispose() {
    _clock.dispose();
    _renderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(_phoenixModelProvider);
    if (widget.visible && !model.isLoading && !_reported) {
      _reported = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.visible) widget.onDisplayable?.call();
      });
    }

    Widget surface(MusicRhythmFrame rhythm) => IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          willChange: widget.animate,
          painter: _PhoenixPainter(
            model: model.value,
            orbit: widget.orbit,
            clock: _clock,
            fx: widget.fx,
            rhythm: rhythm,
            economical: widget.economical,
            renderer: _renderer,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
    if (!widget.animate) return surface(const MusicRhythmFrame());
    return MusicRhythmSurface(
      respectChrome: false,
      builder: (_, rhythm) => surface(rhythm),
    );
  }
}

typedef _Feather = ({
  double x,
  double y,
  double z,
  double wing,
  double tail,
  double wingCos,
  double wingSin,
  double tailCos,
  double tailSin,
});

class _PhoenixModel {
  const _PhoenixModel(this.bands, this.basin);
  final List<_FeatherBand> bands;
  final ui.Image basin;

  /// MPH1 contains the bundled RGB palette followed by the pack's signed
  /// 16-bit position, palette index and opacity index for each bird point.
  factory _PhoenixModel.decode(ByteData data, ui.Image basin) {
    const header = 12, colors = 24, alphaSteps = 8;
    const start = header + colors * 3;
    if (data.lengthInBytes < start || data.getUint32(0) != 0x4d504831) {
      throw const FormatException('Invalid phoenix point data');
    }
    const order = Endian.little;
    final count = data.getUint32(4, order);
    final width = data.getUint16(8, order);
    final height = data.getUint16(10, order);
    if (height == 0 ||
        width == 0 ||
        count == 0 ||
        start + count * 10 != data.lengthInBytes) {
      throw const FormatException('Invalid phoenix dimensions or point count');
    }
    const faceSize = colors * alphaSteps;
    final points = List.generate(faceSize * 2, (_) => <_Feather>[]);
    final seeds = <_PhoenixSeed>[];
    void add(
      double x,
      double y,
      double z,
      int pigment,
      int opacity, {
      bool volume = false,
    }) {
      final tail = _ramp(.041, .20, y);
      // Smooth envelopes make the overlap between body, wings and tail
      // continuous. A vertex is never forced across a hard part boundary.
      final wing = _ramp(.065, .62, x.abs()) * (1 - tail);
      points[(volume ? 0 : faceSize) + pigment * alphaSteps + opacity].add((
        x: x,
        y: y,
        z: z,
        wing: wing,
        tail: tail,
        wingCos: math.cos(wing * 1.25),
        wingSin: math.sin(wing * 1.25),
        tailCos: math.cos(y * 10),
        tailSin: math.sin(y * 10),
      ));
    }

    for (var offset = start; offset < data.lengthInBytes; offset += 10) {
      final pigment = data.getInt16(offset + 6, order);
      final opacity = data.getInt16(offset + 8, order);
      if (pigment < 0 ||
          pigment >= colors ||
          opacity < 0 ||
          opacity >= alphaSteps) {
        throw const FormatException('Invalid phoenix palette entry');
      }
      final seed = (
        x: (data.getInt16(offset, order) / 4 - width * .0514) / height,
        y: (data.getInt16(offset + 2, order) / 4 + height * .1169) / height,
        z: data.getInt16(offset + 4, order) / (4 * height),
        pigment: pigment,
        opacity: opacity,
      );
      seeds.add(seed);
      add(seed.x, seed.y, seed.z, pigment, opacity);
    }
    _addPhoenixFeatherVolume(seeds, add);
    _addPhoenixBodyVolume(add);
    return _PhoenixModel([
      for (var i = 0; i < points.length; i++)
        if (points[i].isNotEmpty)
          _FeatherBand(
            points[i],
            i < faceSize,
            Color.fromARGB(
              (100 + (i % alphaSteps) * 21).clamp(0, 255),
              data.getUint8(header + (i % faceSize) ~/ alphaSteps * 3),
              data.getUint8(header + (i % faceSize) ~/ alphaSteps * 3 + 1),
              data.getUint8(header + (i % faceSize) ~/ alphaSteps * 3 + 2),
            ),
          ),
    ], basin);
  }
}

double _ramp(double from, double to, double value) {
  final fraction = ((value - from) / (to - from)).clamp(0.0, 1.0);
  return fraction * fraction * (3 - 2 * fraction);
}

class _FeatherBand {
  _FeatherBand(this.points, this.volume, this.color)
    : full = Float32List(points.length * 2),
      lite = Float32List(((points.length + 1) ~/ 2) * 2);
  final List<_Feather> points;
  final bool volume;
  final Color color;
  final Float32List full, lite;
}

class _PhoenixPainter extends CustomPainter {
  _PhoenixPainter({
    required this.model,
    required this.orbit,
    required this.clock,
    required this.fx,
    required this.rhythm,
    required this.economical,
    required this.renderer,
  }) : super(repaint: Listenable.merge([clock, orbit]));

  final _PhoenixModel? model;
  final ValueListenable<Offset>? orbit;
  final Animation<double> clock;
  final LyricFxValues fx;
  final MusicRhythmFrame rhythm;
  final bool economical;
  final _PhoenixRenderer renderer;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    renderer.paint(
      canvas,
      size,
      model,
      orbit?.value ?? Offset.zero,
      clock.value * 2 * math.pi,
      fx,
      rhythm,
      economical,
    );
  }

  @override
  bool shouldRepaint(covariant _PhoenixPainter oldDelegate) =>
      oldDelegate.model != model ||
      oldDelegate.orbit != orbit ||
      oldDelegate.clock != clock ||
      oldDelegate.fx != fx ||
      oldDelegate.rhythm != rhythm ||
      oldDelegate.economical != economical;
}

/// The scene, terrain and bird share one projection. Gesture angles come
/// directly from the same stage orbit used by Sonic Topography.
class _PhoenixRenderer {
  final _paint = Paint()..strokeCap = StrokeCap.round;
  final _terrain = _PhoenixTerrain();
  final _atmosphere = _PhoenixAtmosphere();
  static const _turquoise = Color(0xff7cd7cc);
  static const _gold = Color(0xffffd391);
  // Keep the lower feather cluster anchored over the lotus during orbit.
  static const _perchAnchor = (x: -.052, y: .176, z: -.014);
  static final _sky = _makeSky();

  void dispose() => _terrain.dispose();

  static List<Offset> _makeSky() {
    final random = math.Random(73);
    return List.generate(
      280,
      (_) => Offset(random.nextDouble(), random.nextDouble()),
    );
  }

  void paint(
    Canvas canvas,
    Size size,
    _PhoenixModel? model,
    Offset orbit,
    double phase,
    LyricFxValues fx,
    MusicRhythmFrame rhythm,
    bool economical,
  ) {
    final bounds = Offset.zero & size;
    if (!fx.on(LyricFx.albumBackground)) {
      _paint.color = lyricPhoenixBackground;
      canvas.drawRect(bounds, _paint);
    }
    final subject = lyricParticleOrbit(
      orbit + Offset(math.sin(phase) * .075, 0),
    );
    // A modest pullback on diagonal turns leaves room for the raised wing
    // tips. The cloud sea keeps its own viewport framing.
    final sideView = math.sin(subject.dx).abs();
    final yawPullback = .16 * _ramp(.21, .92, sideView);
    final pitchPullback = .078 * _ramp(.10, .44, subject.dy.abs());
    final unit =
        math.min(size.width / 1.53, size.height * .95) *
        (1 - yawPullback - pitchPullback);
    // Project the lower plumage first so it stays aligned with the lotus
    // when the stage turns to a side or rear view.
    final anchor = _PhoenixProjection(
      Offset.zero,
      unit,
      subject,
    ).at(_perchAnchor.x, _perchAnchor.y, _perchAnchor.z);
    final perch = _PhoenixTerrain.perch(size);
    final output = _PhoenixProjection(perch - anchor, unit, subject);
    final bass = rhythm.bass * fx[LyricFx.intensity];
    final flash = rhythm.pulse.clamp(0.0, 1.0);
    final wing = .035 + .036 * bass;
    final drift = math.sin(phase * 2) * .012;
    final point = (unit / 405).clamp(.86, 2.1) * fx[LyricFx.point];

    for (var i = 0; i < (economical ? 120 : _sky.length); i++) {
      final star = _sky[i];
      _paint.color = (i.isEven ? _gold : _turquoise).withValues(
        alpha: .07 + .14 * (i % 7) / 6,
      );
      canvas.drawCircle(
        Offset(star.dx * size.width, star.dy * size.height),
        point * (i % 9 == 0 ? .86 : .40),
        _paint,
      );
    }
    final parallax = lyricTerrainParallax(subject);
    _atmosphere.paint(canvas, size, parallax, phase, flash, economical);
    if (model == null) return;
    _terrain.paint(
      canvas,
      size,
      model.basin,
      parallax,
      phase,
      rhythm,
      fx[LyricFx.intensity],
      economical,
    );
    final glow = fx.on(LyricFx.bloom) ? fx[LyricFx.bloomStrength] : 0.0;
    if (glow > 0) {
      final heart = output.at(0, -.125 + drift, .018);
      final radius = unit * (.079 + flash * .055);
      _paint.shader = RadialGradient(
        colors: [
          _gold.withValues(alpha: ((.50 + flash * .26) * glow).clamp(0.0, .85)),
          _gold.withValues(alpha: .095),
          Colors.transparent,
        ],
        stops: const [0, .35, 1],
      ).createShader(Rect.fromCircle(center: heart, radius: radius));
      canvas.drawCircle(heart, radius, _paint);
      _paint.shader = null;
    }

    _paint
      // At oblique angles wing, body and far-side particles can coincide.
      // Source-over preserves their color instead of adding up to white.
      ..blendMode = BlendMode.srcOver
      ..strokeWidth = point * (economical ? 1.34 : 1.10);
    final stride = economical ? 2 : 1;
    final volumeOpacity = .40 + .18 * _ramp(.15, .95, sideView);
    // Evaluate the phase once and combine with each point's cached lag.
    final wingSin = math.sin(phase * 3), wingCos = math.cos(phase * 3);
    final tailSin = math.sin(phase * 2), tailCos = math.cos(phase * 2);
    for (final band in model.bands) {
      final buffer = economical ? band.lite : band.full;
      var at = 0;
      for (var i = 0; i < band.points.length; i += stride) {
        final feather = band.points[i];
        final flap =
            (wingSin * feather.wingCos - wingCos * feather.wingSin) *
            feather.wing;
        final tail =
            (tailSin * feather.tailCos - tailCos * feather.tailSin) *
            feather.tail;
        output.put(
          buffer,
          at,
          feather.x + tail * .024,
          feather.y - .128 + drift - flap * wing + tail * .016,
          feather.z + flap * .065 + tail * .035,
        );
        at += 2;
      }
      _paint.color = band.color.withValues(
        alpha: band.color.a * (band.volume ? volumeOpacity : 1),
      );
      canvas.drawRawPoints(ui.PointMode.points, buffer, _paint);
    }
  }
}

class _PhoenixProjection {
  _PhoenixProjection(this.origin, this.scale, Offset angles)
    : yc = math.cos(angles.dx),
      ys = math.sin(angles.dx),
      pc = math.cos(angles.dy),
      ps = math.sin(angles.dy);
  final Offset origin;
  final double scale, yc, ys, pc, ps;

  Offset at(double x, double y, double z) {
    final projected = Float32List(2);
    put(projected, 0, x, y, z);
    return Offset(projected[0], projected[1]);
  }

  void put(Float32List target, int index, double x, double y, double z) {
    final turnedX = x * yc + z * ys;
    final turnedZ = z * yc - x * ys;
    final perspective = scale / (1 - (y * ps + turnedZ * pc) * .53);
    target[index] = origin.dx + turnedX * perspective;
    target[index + 1] = origin.dy + (y * pc - turnedZ * ps) * perspective;
  }
}
