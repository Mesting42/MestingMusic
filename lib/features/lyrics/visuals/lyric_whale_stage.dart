import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/music_rhythm.dart';
import 'lyric_fx_settings.dart';
import 'lyric_stage_camera.dart';
import 'lyric_stage_points.dart';

part 'lyric_whale_rig.dart';
part 'lyric_whale_volume.dart';
part 'lyric_whale_seabed.dart';

const lyricWhaleThumbnail = 'assets/lyric_stage/blue-whale-preview.webp';
const lyricWhaleBackground = Color(0xff080d16);
const _assetPath = 'assets/lyric_stage/blue-whale';
const _referenceSize = Size(1376, 768);

/// Keep the authored whale framing across different stage aspect ratios.
Rect lyricWhaleFrame(Size size) {
  final scale = math.min(
    size.width / _referenceSize.width,
    size.height / _referenceSize.height,
  );
  final width = _referenceSize.width * scale;
  final height = _referenceSize.height * scale;
  return Rect.fromLTWH(
    (size.width - width) / 2,
    (size.height - height) * .43,
    width,
    height,
  );
}

typedef _Wake = ({
  double born,
  double life,
  double x,
  double y,
  double speed,
  double spread,
  double phase,
  double light,
  int pigment,
});
typedef _Spray = ({
  double born,
  double life,
  double speed,
  double spread,
  double drift,
  double depth,
  double phase,
  double light,
  int pigment,
});

class LyricWhaleAssets {
  LyricWhaleAssets._(
    this._points,
    this._wake,
    this._water,
    this._mist,
    this._airhole,
    this._dots,
    this._floor,
  );

  final List<_WhalePoint> _points;
  final List<_Wake> _wake;
  final List<_Spray> _water, _mist;
  final _Point3 _airhole;
  final ui.Image _dots;
  final List<_SeabedPoint> _floor;

  static Future<LyricWhaleAssets> load(AssetBundle bundle) async {
    final asset = await bundle.load('$_assetPath.bin');
    // MWH1 (little-endian): four counts, the airhole XYZ, point records
    // of five floats plus ARGB and flags, then three nine-float emitter lists.
    const endian = Endian.little;
    if (asset.lengthInBytes < 32 || asset.getUint32(0) != 0x4d574831) {
      throw const FormatException('Invalid whale particle asset');
    }
    final pointCount = asset.getUint32(4, endian);
    final wakeCount = asset.getUint32(8, endian);
    final waterCount = asset.getUint32(12, endian);
    final mistCount = asset.getUint32(16, endian);
    if (pointCount == 0 ||
        asset.lengthInBytes !=
            32 + pointCount * 28 + (wakeCount + waterCount + mistCount) * 36) {
      throw const FormatException('Invalid whale particle record count');
    }
    var cursor = 20;
    double read() {
      final value = asset.getFloat32(cursor, endian);
      cursor += 4;
      return value;
    }

    int word() {
      final value = asset.getUint32(cursor, endian);
      cursor += 4;
      return value;
    }

    _Point3 xyz() => (x: read(), y: read(), z: read());
    final airhole = xyz();
    final points = List.generate(pointCount, (_) {
      final point = _WhalePoint(xyz(), read(), read(), word(), word());
      return point.pectoral ? point.forRestView() : point;
    }, growable: false);
    final model =
        [
              ..._whaleBodyVolume(),
              ..._whaleFinVolume(points),
              ...points,
              ..._restViewPectoralRoots(),
              ..._whalePectoralBodyPattern(points),
              ..._whalePectorals(),
            ]
            .map((point) => point.pectoral ? _withPectoralTarget(point) : point)
            .toList(growable: false);
    final wake = List<_Wake>.generate(
      wakeCount,
      (_) => (
        born: read(),
        life: read(),
        x: read(),
        y: read(),
        speed: read(),
        spread: read(),
        phase: read(),
        light: read(),
        pigment: read().toInt(),
      ),
      growable: false,
    );
    List<_Spray> spray(int count) => List.generate(
      count,
      (_) => (
        born: read(),
        life: read(),
        speed: read(),
        spread: read(),
        drift: read(),
        depth: read(),
        phase: read(),
        light: read(),
        pigment: read().toInt(),
      ),
      growable: false,
    );
    final water = spray(waterCount), mist = spray(mistCount);

    Future<ui.Image> decode(String path) async {
      final bytes = await bundle.load(path);
      final codec = await ui.instantiateImageCodec(
        Uint8List.sublistView(bytes),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    }

    final floor = _SeabedPoint.load(
      await bundle.load('$_assetPath-seabed.bin'),
    );
    final dots = await decode('$_assetPath-dots.png');
    return LyricWhaleAssets._(model, wake, water, mist, airhole, dots, floor);
  }

  void dispose() {
    _dots.dispose();
  }
}

final _whaleAssetsProvider = FutureProvider.autoDispose<LyricWhaleAssets>((
  ref,
) async {
  final assets = await LyricWhaleAssets.load(rootBundle);
  if (!ref.mounted) {
    assets.dispose();
    return assets;
  }
  ref.onDispose(assets.dispose);
  return assets;
});

/// Native scene only. The application continues painting its actual lyrics in
/// the foreground, independently of this scene's animation time.
class LyricWhaleStage extends ConsumerStatefulWidget {
  const LyricWhaleStage({
    required this.animate,
    required this.economical,
    required this.fx,
    this.orbit,
    this.visible = true,
    this.onDisplayable,
    super.key,
  });

  final bool animate, economical, visible;
  final ValueListenable<Offset>? orbit;
  final LyricFxValues fx;
  final VoidCallback? onDisplayable;

  @override
  ConsumerState<LyricWhaleStage> createState() => _LyricWhaleStageState();
}

class _LyricWhaleStageState extends ConsumerState<LyricWhaleStage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _clock = ValueNotifier<double>(0);
  final _sprites = _WhaleSprites();
  late final _ticker = createTicker(_tick);
  Duration _paintedAt = Duration.zero;
  double _offset = 0;
  bool _notified = false;
  double? _beatAt;
  double _beatStrength = 0;
  int? _lastOnset;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _tick(Duration elapsed) {
    if (widget.economical &&
        elapsed - _paintedAt < const Duration(milliseconds: 31)) {
      return;
    }
    _paintedAt = elapsed;
    _clock.value =
        _offset + elapsed.inMicroseconds / Duration.microsecondsPerSecond;
  }

  void _syncTicker() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final active =
        widget.animate &&
        widget.visible &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        (lifecycle == null ||
            lifecycle == AppLifecycleState.resumed ||
            (defaultTargetPlatform == TargetPlatform.windows &&
                lifecycle == AppLifecycleState.inactive));
    if (active && !_ticker.isActive) {
      _offset = _clock.value;
      _paintedAt = Duration.zero;
      _ticker.start();
    } else if (!active && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant LyricWhaleStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible) _notified = false;
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncTicker();

  @override
  Widget build(BuildContext context) {
    final assets = ref.watch(_whaleAssetsProvider);
    if (widget.visible && !_notified && !assets.isLoading) {
      _notified = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.visible) widget.onDisplayable?.call();
      });
    }
    final model = assets.value;
    return MusicRhythmSurface(
      enabled: widget.animate && widget.visible,
      respectChrome: false,
      builder: (_, rhythm) {
        // Keep the swim clock above the meter's subscription. Pausing or
        // losing PCM input only replaces the painted frame, not the scene.
        if (!rhythm.available) {
          _beatAt = null;
          _beatStrength = 0;
          _lastOnset = null;
        } else if (rhythm.onset != _lastOnset) {
          _lastOnset = rhythm.onset;
          if (rhythm.pulse >= .18) {
            _beatAt = _clock.value;
            _beatStrength = rhythm.pulse;
          }
        }
        return _surface(model, rhythm);
      },
    );
  }

  Widget _surface(LyricWhaleAssets? model, MusicRhythmFrame rhythm) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: model == null
            ? SizedBox.expand(
                child: widget.fx.on(LyricFx.albumBackground)
                    ? null
                    : const ColoredBox(color: lyricWhaleBackground),
              )
            : CustomPaint(
                painter: LyricWhalePainter._(
                  model,
                  clock: _clock,
                  orbit: widget.orbit,
                  economical: widget.economical,
                  fx: widget.fx,
                  rhythm: rhythm,
                  beatAt: _beatAt,
                  beatStrength: _beatStrength,
                  sprites: _sprites,
                ),
                willChange: widget.animate,
                child: const SizedBox.expand(),
              ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }
}

class LyricWhalePainter extends CustomPainter {
  LyricWhalePainter(
    LyricWhaleAssets assets, {
    required ValueListenable<double> clock,
    required bool economical,
    ValueListenable<Offset>? orbit,
    LyricFxValues fx = const LyricFxValues(),
    MusicRhythmFrame rhythm = const MusicRhythmFrame(),
    double? beatAt,
    double beatStrength = 0,
  }) : this._(
         assets,
         clock: clock,
         orbit: orbit,
         economical: economical,
         fx: fx,
         rhythm: rhythm,
         beatAt: beatAt,
         beatStrength: beatStrength,
         sprites: _WhaleSprites(),
       );

  LyricWhalePainter._(
    this.assets, {
    required this.clock,
    required this.orbit,
    required this.economical,
    required this.fx,
    required this.rhythm,
    required this.beatAt,
    required this.beatStrength,
    required _WhaleSprites sprites,
  }) : _sprites = sprites,
       super(repaint: Listenable.merge([clock, orbit]));

  final LyricWhaleAssets assets;
  final ValueListenable<double> clock;
  final ValueListenable<Offset>? orbit;
  final bool economical;
  final LyricFxValues fx;
  final MusicRhythmFrame rhythm;
  final double? beatAt;
  final double beatStrength;
  final _WhaleSprites _sprites;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final frame = lyricWhaleFrame(size);
    final scale = frame.width / _referenceSize.width;
    final time = (clock.value * fx[LyricFx.speed]) % _loop;
    final pose = _WhalePose(time);
    final subject = lyricParticleOrbit(orbit?.value ?? Offset.zero);
    final camera = _WhaleCamera(subject);
    final bass = rhythm.available
        ? (rhythm.bass * fx[LyricFx.intensity]).clamp(0.0, 1.3)
        : 0.0;
    final beatAge = beatAt == null ? 1.0 : clock.value - beatAt!;
    final strength = rhythm.available
        ? beatStrength * (1 - _smooth(.17, .88, beatAge))
        : 0.0;
    _sprites.seabed.draw(
      canvas,
      size,
      frame,
      _WhaleCamera(lyricTerrainParallax(subject)),
      assets,
      time,
      bass,
      strength,
      beatAge * 1.44 - .15,
      economical,
      albumBackground: fx.on(LyricFx.albumBackground),
    );

    canvas.save();
    canvas.translate(frame.left, frame.top);
    canvas.scale(scale);
    _sprites.drawWhale(canvas, assets, pose, camera, economical, fx, scale);
    _sprites.drawWake(canvas, assets, camera, time, economical, fx);
    _sprites.drawSpray(canvas, assets, pose, camera, time, economical, fx);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant LyricWhalePainter oldDelegate) =>
      oldDelegate.assets != assets ||
      oldDelegate.clock != clock ||
      oldDelegate.orbit != orbit ||
      oldDelegate.economical != economical ||
      oldDelegate.fx != fx ||
      oldDelegate.rhythm != rhythm ||
      oldDelegate.beatAt != beatAt ||
      oldDelegate.beatStrength != beatStrength;
}

class _WhaleSprites {
  final seabed = _WhaleSeabed();
  final _body = _WhalePointAtlas();
  final _bodyDepth = _WhaleBodyDepth();
  final _spray = LyricParticleBuffer();
  final _screenPoint = LyricStageProjection(Offset.zero);
  static const _low = Color(0xff7cb6ff);
  static const _high = Color(0xffe9f9ff);
  void drawWhale(
    Canvas canvas,
    LyricWhaleAssets assets,
    _WhalePose pose,
    _WhaleCamera camera,
    bool economical,
    LyricFxValues fx,
    double layoutScale,
  ) {
    final capacity = assets._points.length;
    _body.reset(capacity);
    _bodyDepth.reset();
    final halo = fx.on(LyricFx.bloom) ? fx[LyricFx.bloomStrength] : 0.0;
    final pointSize = fx[LyricFx.point];
    final reveal =
        .31 + .62 * _smooth(.02, .80, 1 - camera.yaw.c.abs() * camera.pitch.c);
    // Start with the authored side silhouette, blending to the paired rig
    // before either flank goes edge-on. Cosine makes the blend continuous
    // when the user crosses a full turn or returns from either direction.
    final orbitWeight = _smooth(.025, .39, 1 - camera.yaw.c * camera.pitch.c);
    for (var i = 0; i < capacity; i++) {
      final point = assets._points[i];
      if (point.glow && halo == 0) continue;
      final surface = point.flags & _volumeFlag != 0;
      final bodySurface = surface && point.part == 0;
      final restView = point.flags & _restViewPectoralFlag != 0;
      final pectoral = point.pectoral;
      final fillsBody = point.flags & _pectoralBodyPatternFlag != 0;
      final weight = restView
          ? 1 - orbitWeight
          : (pectoral || fillsBody ? orbitWeight : 1.0);
      if (weight < .005) continue;
      final dropped = economical && i % (point.glow ? 3 : 2) != 0;
      if (dropped && !bodySurface) continue;
      final animated = pose.transform(
        point.positionAtOrbit(restView ? orbitWeight : 1 - orbitWeight),
        point.part,
        point.skin,
        restViewPectoral: restView,
      );
      camera.put(animated.x, animated.y, animated.z);
      final focal = camera.scale;
      final x = camera.x, y = camera.y;
      if (bodySurface) _bodyDepth.add(x, y, focal);
      if (dropped) continue;
      final visibility = pectoral && orbitWeight > 0
          ? _mix(
              1.0,
              _bodyDepth.visibility(x, y, focal),
              restView ? orbitWeight : 1.0,
            )
          : 1.0;
      if (visibility < .02) continue;
      final width =
          point.size *
          focal *
          pointSize *
          (economical ? (point.glow ? 1.5 : 1.28) : 1.0);
      final diameter = point.glow
          ? width * math.sqrt(halo)
          : math.max(width, .82 / layoutScale);
      final alpha = surface ? reveal * 255 : (point.color >>> 24).toDouble();
      final color =
          (point.color & 0xffffff) |
          ((alpha * weight * visibility).round() << 24);
      _body.add(x, y, diameter, color, point.glow);
    }
    _body.draw(canvas, assets._dots);
  }

  void _point(double x, double y, int pigment, double light) {
    _screenPoint.x = x;
    _screenPoint.y = y;
    _spray.add(
      _screenPoint,
      pigment: pigment,
      glow: (light * 4).floor().clamp(0, 3),
    );
  }

  double _halo(LyricFxValues fx) =>
      fx.on(LyricFx.bloom) ? fx[LyricFx.bloomStrength] : 0;

  void drawWake(
    Canvas canvas,
    LyricWhaleAssets assets,
    _WhaleCamera camera,
    double time,
    bool economical,
    LyricFxValues fx,
  ) {
    _spray.reset();
    final points = assets._wake;
    for (var i = 0; i < points.length; i += economical ? 2 : 1) {
      final p = points[i];
      // Phase wrap retains particles released just before the next loop.
      // Their release coordinates stay fixed while the flukes move on.
      final age = (time - p.born) % _loop;
      if (age >= p.life) continue;
      final fade = _smooth(0, .10, age) * (1 - _smooth(.28, 1, age / p.life));
      if (fade < .10) continue;
      final x = p.x + age * p.speed + age * age * 4;
      if (x >= _referenceSize.width) continue;
      final spread = age * (21 + 30 * p.speed / 112);
      final y =
          p.y +
          age * 19 +
          p.spread * spread +
          math.sin(p.phase + age * 2.9) * age * 7;
      camera.putScreen(x, y, 45 - age * 33 + p.spread * 28);
      _point(camera.x, camera.y, p.pigment, (.18 + .79 * p.light) * fade);
    }
    _spray.draw(
      canvas,
      _low,
      _high,
      1.5 * fx[LyricFx.point],
      halo: .58 * _halo(fx),
    );
  }

  void drawSpray(
    Canvas canvas,
    LyricWhaleAssets assets,
    _WhalePose pose,
    _WhaleCamera camera,
    double time,
    bool economical,
    LyricFxValues fx,
  ) {
    if (time < 1.88 || time >= 5.76) return;
    final airhole = pose.transform(assets._airhole, 0, 1);
    final lens = _focalDistance / (_focalDistance - airhole.z);
    final headX = _originX + airhole.x * lens,
        headY = _originY + airhole.y * lens;
    final fade = _smooth(1.88, 2.24, time) * (1 - _smooth(4.1, 5.76, time));
    final stride = economical ? 2 : 1;
    final size = fx[LyricFx.point];
    final halo = _halo(fx);

    _spray.reset();
    for (var i = 0; i < assets._water.length; i += stride) {
      final p = assets._water[i];
      final age = time - p.born;
      if (age < 0 || age >= p.life) continue;
      final depth = stageFocalLength / (stageFocalLength - p.depth);
      final lift = ((354 + 69 * p.speed) * age - 229 * age * age) * depth;
      if (lift < 0) continue;
      final spread = (lift / 198).clamp(0.0, 1.0);
      final x =
          headX +
          p.spread * (2.3 + spread * 18) +
          age * 14 +
          p.drift * 21 * age * age;
      final y = headY - lift + math.sin(p.phase + 6 * age) * 2.2 * spread;
      final light =
          (.52 + .48 * p.light) * (1 - _smooth(.64, 1, age / p.life)) * fade;
      if (light > .10) {
        camera.putScreen(x, y, airhole.z + p.depth * .85);
        _point(camera.x, camera.y, p.pigment, light);
      }
    }
    _spray.draw(canvas, _low, _high, 2.02 * size, halo: .86 * halo);

    _spray.reset();
    for (var i = 0; i < assets._mist.length; i += stride) {
      final p = assets._mist[i];
      final age = time - p.born;
      if (age < 0 || age >= p.life) continue;
      final x = headX + 17 + p.spread * (19 + age * 85) + age * 21;
      final y =
          headY -
          161 -
          p.speed * 32 -
          (1 - math.exp(-4 * age)) * 11 +
          age * age * 22 +
          p.drift * (5 + age * 15);
      final light =
          (.28 + .62 * p.light) *
          _smooth(0, .14, age) *
          (1 - _smooth(.18, 1, age / p.life)) *
          fade;
      if (light > .10) {
        camera.putScreen(x, y, airhole.z + p.depth * .85);
        _point(camera.x, camera.y, p.pigment, light);
      }
    }
    _spray.draw(canvas, _low, _high, 1.56 * size, halo: .70 * halo);
  }
}

/// A coarse depth map is enough for the additive fin sprites: it hides a
/// far fin behind the body while letting its exposed edge wrap the shoulder.
class _WhaleBodyDepth {
  static const _cellSize = 7;
  static const _columns = 197, _rows = 110;
  final _front = Float32List(_columns * _rows);

  void reset() => _front.fillRange(0, _front.length, 0);

  int _index(double x, double y) {
    final column = (x / _cellSize).floor();
    final row = (y / _cellSize).floor();
    if (column < 0 || column >= _columns || row < 0 || row >= _rows) {
      return -1;
    }
    return row * _columns + column;
  }

  void add(double x, double y, double scale) {
    final index = _index(x, y);
    if (index >= 0 && _front[index] < scale) _front[index] = scale;
  }

  double visibility(double x, double y, double scale) {
    final index = _index(x, y);
    if (index < 0) return 1;
    return 1 - _smooth(.007, .029, _front[index] - scale);
  }
}

/// One colored atlas batch per point layer. Screen coordinates change each
/// frame, while the two sprite kernels and typed backing arrays are reused.
class _WhalePointAtlas {
  final _paint = Paint()
    ..filterQuality = FilterQuality.low
    ..blendMode = BlendMode.plus;
  Float32List _positions = Float32List(0);
  Float32List _rects = Float32List(0);
  Int32List _colors = Int32List(0);
  int _length = 0;

  void reset(int capacity) {
    _length = 0;
    if (_colors.length >= capacity) return;
    _colors = Int32List(capacity);
    _positions = Float32List(capacity * 4);
    _rects = Float32List(capacity * 4);
  }

  void add(double x, double y, double diameter, int color, bool soft) {
    final sprite = _length * 4;
    _positions[sprite] = diameter / 32;
    _positions[sprite + 1] = 0;
    _positions[sprite + 2] = x - diameter / 2;
    _positions[sprite + 3] = y - diameter / 2;
    _rects[sprite] = soft ? 32 : 0;
    _rects[sprite + 1] = 0;
    _rects[sprite + 2] = soft ? 64 : 32;
    _rects[sprite + 3] = 32;
    _colors[_length++] = color;
  }

  void draw(Canvas canvas, ui.Image texture) {
    if (_length == 0) return;
    canvas.drawRawAtlas(
      texture,
      Float32List.sublistView(_positions, 0, _length * 4),
      Float32List.sublistView(_rects, 0, _length * 4),
      Int32List.sublistView(_colors, 0, _length),
      BlendMode.modulate,
      null,
      _paint,
    );
  }
}
