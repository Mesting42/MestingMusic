import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/audio/music_rhythm.dart';
import 'lyric_fx_settings.dart';
import 'lyric_stage_points.dart';
import 'lyric_visual_preferences.dart';

const _turn = math.pi * 2;

/// The original particle scenes use the same stage coordinates and PCM clock.
/// They paint independently of the widgets that show timed lyrics.
class LyricVisualPainter extends CustomPainter {
  LyricVisualPainter({
    required this.visual,
    required this.rhythm,
    required this.clock,
    required this.economical,
    this.orbit,
    this.artwork,
    this.skull,
    this.intensity = 1,
    this.fx = const LyricFxValues(),
    this.coverPixels,
    this.coverTint,
    LyricVisualResources? resources,
  }) : _resources = resources ?? LyricVisualResources(),
       super(repaint: Listenable.merge([clock, orbit]));

  final LyricVisual visual;
  final MusicRhythmFrame rhythm;
  final ValueListenable<double> clock;
  final ValueListenable<Offset>? orbit;
  final bool economical;
  final double intensity;
  final LyricFxValues fx;
  final Uint8List? coverPixels;
  final Color? coverTint;
  final ui.Image? artwork;
  final LyricSkullCloud? skull;
  final LyricVisualResources _resources;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || visual == LyricVisual.none) return;
    final zoom = size.shortestSide / 320;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(zoom);
    final bounds = Rect.fromCenter(
      center: Offset.zero,
      width: size.width / zoom,
      height: size.height / zoom,
    );
    final phase = clock.value * fx[LyricFx.speed];
    final cameraMotion = fx.on(LyricFx.cinema)
        ? fx[LyricFx.cinemaShake] *
              (phase == 0 ? 0 : .028 + rhythm.pulse * .085)
        : 0.0;
    final rotate = visual == LyricVisual.topography
        ? fx[LyricFx.groundRotate] * phase * .0014
        : 0.0;
    final pose =
        (orbit?.value ?? Offset.zero) +
        Offset(
          math.sin(phase * .62) * cameraMotion + rotate,
          math.sin(phase * .51) * cameraMotion * .65,
        );
    final scene = _Scene(
      canvas,
      bounds,
      phase,
      rhythm,
      economical,
      LyricStageProjection(
        pose,
        depthScale: fx[LyricFx.depth],
        twist: fx[LyricFx.twist] - LyricFx.twist.initial,
        scatter: fx[LyricFx.scatter],
      ),
      _resources,
      fx,
      artwork,
      coverPixels,
      coverTint,
    );
    switch (visual) {
      case LyricVisual.emily:
      case LyricVisual.tunnel:
      case LyricVisual.planet:
        scene.albumParticles(visual, artwork);
      case LyricVisual.vinyl:
        scene.vinyl(artwork);
      case LyricVisual.galaxy:
        scene.galaxy();
      case LyricVisual.requiem:
        scene.requiem(skull);
      case LyricVisual.topography:
        scene.topography();
      case LyricVisual.spectrum:
        scene.spectrum();
      case LyricVisual.eclipse:
        scene.eclipse();
      case LyricVisual.rain:
        scene.rain();
      case LyricVisual.butterflies:
        scene.butterflies();
      case LyricVisual.bloom:
        scene.bloom();
      case LyricVisual.blueWhale:
      case LyricVisual.iridescentPhoenix:
      case LyricVisual.none:
        break;
    }
    scene.ambient();
    if (intensity < 1) {
      canvas.drawRect(
        bounds,
        Paint()..color = Colors.black.withValues(alpha: 1 - intensity),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant LyricVisualPainter old) =>
      visual != old.visual ||
      rhythm != old.rhythm ||
      clock != old.clock ||
      orbit != old.orbit ||
      economical != old.economical ||
      intensity != old.intensity ||
      artwork != old.artwork ||
      fx != old.fx ||
      coverPixels != old.coverPixels ||
      coverTint != old.coverTint ||
      skull != old.skull;
}

class _Scene {
  _Scene(
    this.canvas,
    this.bounds,
    this.time,
    this.rhythm,
    this.economical,
    this.camera,
    this.resources,
    this.fx,
    this.artwork,
    this.coverPixels,
    this.coverTint,
  ) : bass = (rhythm.bass * fx[LyricFx.intensity]).clamp(0.0, 1.4),
      high = (rhythm.treble * fx[LyricFx.intensity]).clamp(0.0, 1.4),
      beat = (rhythm.pulse * fx[LyricFx.intensity]).clamp(0.0, 1.3);

  final Canvas canvas;
  final Rect bounds;
  final double time, bass, high, beat;
  final MusicRhythmFrame rhythm;
  final bool economical;
  final LyricStageProjection camera;
  final LyricVisualResources resources;
  final LyricFxValues fx;
  final ui.Image? artwork;
  final Uint8List? coverPixels;
  final Color? coverTint;

  final _paint = Paint();
  LyricParticleBuffer get cloud => resources.cloud;

  // A stable integer hash avoids random allocations and flicker across frames.
  double _seed(int i) {
    i = (i ^ (i >>> 16)) * 0x45d9f3b;
    i = (i ^ (i >>> 16)) * 0x45d9f3b;
    return ((i ^ (i >>> 16)) & 0xFFFF) / 65536;
  }

  void _ground(int color, {Offset center = Offset.zero}) {
    final background =
        fx.color(LyricFx.background) ??
        Color.lerp(Color(color), coverTint ?? Color(color), .15)!;
    canvas.drawRect(
      bounds,
      _paint
        ..shader = ui.Gradient.radial(
          center,
          bounds.longestSide * (.79 - fx[LyricFx.backgroundFade] * .23),
          [
            Color.lerp(
              Colors.black,
              background,
              fx[LyricFx.backgroundOpacity],
            )!,
            const Color(0xff050608),
          ],
          [0, .94],
        ),
    );
    _paint.shader = null;
    final art = artwork;
    if (art != null && fx.on(LyricFx.albumBackground)) {
      final scale = fx[LyricFx.albumZoom];
      final fit = applyBoxFit(
        BoxFit.cover,
        Size(art.width.toDouble(), art.height.toDouble()),
        bounds.size,
      );
      final w = fit.source.width / scale;
      final h = fit.source.height / scale;
      final crop = Rect.fromLTWH(
        (art.width - w) * fx[LyricFx.albumX] / 100,
        (art.height - h) * fx[LyricFx.albumY] / 100,
        w,
        h,
      );
      canvas.drawImageRect(
        art,
        crop,
        bounds,
        _paint
          ..filterQuality = FilterQuality.low
          ..color = Colors.white.withValues(
            alpha: fx[LyricFx.backgroundOpacity] * .32,
          ),
      );
    }
  }

  Color _pigment(Color color) {
    final tint = fx.color(LyricFx.tint);
    if (coverTint == null && tint == null && fx[LyricFx.saturation] == 1) {
      return color;
    }
    final mixed = tint == null
        ? Color.lerp(color, coverTint ?? color, .16)!
        : Color.lerp(color, tint, .72)!;
    final saturation = fx[LyricFx.saturation];
    if (saturation == 1) return mixed;
    final hsl = HSLColor.fromColor(mixed);
    return hsl
        .withSaturation((hsl.saturation * saturation).clamp(0.0, 1.0))
        .toColor();
  }

  void _drawCloud(
    Canvas canvas,
    Color low,
    Color high,
    double size, {
    bool halo = false,
    double localGlow = 1,
  }) {
    cloud.draw(
      canvas,
      _pigment(low),
      _pigment(high),
      size * fx[LyricFx.point],
      halo: halo && fx.on(LyricFx.bloom)
          ? fx[LyricFx.bloomStrength] * localGlow
          : 0,
      edge: fx.on(LyricFx.edge),
    );
  }

  double _coverRelief(double u, double v, ui.Image? image) {
    final pixels = coverPixels;
    if (image == null || pixels == null) return 0;
    final x = (u * (image.width - 1)).round().clamp(0, image.width - 1);
    final y = (v * (image.height - 1)).round().clamp(0, image.height - 1);
    final i = (y * image.width + x) * 4;
    final tone =
        (pixels[i] * .213 + pixels[i + 1] * .715 + pixels[i + 2] * .072) / 255;
    return (tone - .45) * 74 * fx.coverRelief;
  }

  Paint _coverPaint() {
    final tint = fx.color(LyricFx.tint);
    final sat = fx[LyricFx.saturation];
    final lum = 1 - sat;
    final r = lum * .213, g = lum * .715, b = lum * .072;
    return _paint
      ..color = Colors.white.withValues(
        alpha: fx.on(LyricFx.coverAdapt) ? .91 : 1,
      )
      ..colorFilter = tint == null
          ? ColorFilter.matrix([
              r + sat,
              g,
              b,
              0,
              0,
              r,
              g + sat,
              b,
              0,
              0,
              r,
              g,
              b + sat,
              0,
              0,
              0,
              0,
              0,
              1,
              0,
            ])
          : ColorFilter.mode(tint.withValues(alpha: .42), BlendMode.srcATop);
  }

  void ambient() {
    final star = fx.on(LyricFx.starRiver);
    final float = fx.on(LyricFx.floating);
    if (!star && !float) return;
    cloud.reset();
    final n = economical ? 260 : 650;
    for (var i = 0; i < n; i++) {
      final u = (_seed(i + 107) + time * .012) % 1;
      final v = _seed(i + 521);
      final x = (u - .5) * (bounds.width + 110);
      final z = (_seed(i + 88) - .5) * 400;
      final y =
          (v - .5) * (float ? 410 : 66) +
          (star ? math.sin(x * .018 + time * .31) * 57 : 0);
      _point(x, y, z, i % 6 == 0 ? 1 : 0, .19 + v * .44 + high * .18);
    }
    _drawCloud(
      canvas,
      const Color(0xff97a8c6),
      const Color(0xffe9d0ba),
      1.17,
      halo: true,
    );
  }

  void _point(double x, double y, double z, int pigment, double light) {
    camera.put(x, y, z);
    // Quantized depth and light keep batch allocation bounded.
    if (bounds.contains(Offset(camera.x, camera.y))) {
      cloud.add(
        camera,
        pigment: pigment,
        glow: (light * 3.99).floor().clamp(0, 3),
      );
    }
  }

  void _line(Offset a, Offset b, Color c, double width) {
    canvas.drawLine(
      a,
      b,
      _paint
        ..color = _pigment(c)
        ..strokeWidth = width,
    );
  }

  void _face(List<Offset> pts, Color c) {
    canvas.drawPath(Path()..addPolygon(pts, true), _paint..color = _pigment(c));
  }

  /// The actual cover tiles form a displaced sheet, a cylindrical tunnel or
  /// a rotating sphere. Thickness and folds come from Z before projection.
  void albumParticles(LyricVisual visual, ui.Image? image) {
    _ground(visual == LyricVisual.emily ? 0xff101214 : 0xff0b1014);
    final grid = fx[LyricFx.coverResolution].toInt().clamp(
      48,
      economical ? 112 : 192,
    );
    final cell = 280 / grid;
    final atlas = resources.cover..reset(grid * grid);
    cloud.reset();
    final side = image == null
        ? 0.0
        : math.min(image.width, image.height).toDouble();
    final cropX = image == null ? 0.0 : (image.width - side) * .5;
    final cropY = image == null ? 0.0 : (image.height - side) * .5;
    final sampleSize = side / grid * .59;
    final roll = time * .19;
    final drift = time * .076;
    for (var row = 0; row < grid; row++) {
      final v = (row + .5) / grid;
      for (var col = 0; col < grid; col++) {
        final u = (col + .5) / grid;
        final seed = _seed(row * grid + col + 412);
        double radius, x, y, z, textureV = v;
        var width = cell;
        switch (visual) {
          case LyricVisual.emily:
            x = (u - .5) * 285;
            y = (v - .5) * 285;
            final dist = math.sqrt(
              (u - .48) * (u - .48) + (v - .58) * (v - .58),
            );
            final swell = math.sin(u * 15 + v * 12 - time * 1.55) * 13;
            final fold =
                math.sin(u * 31 - v * 19 + time * .64) * (7 + high * 21);
            final travelling = math.cos(dist * 43 - time * 3) * beat * 28;
            x += fold * .17 + (seed - .5) * cell * .46;
            y += swell * .16;
            z =
                swell +
                fold +
                travelling +
                bass * 20 * math.cos(u * 8.3 - v * 11);
            width *= .80 + seed * .38 + beat * .18;
          case LyricVisual.tunnel:
            final theta = u * _turn + roll * .9;
            textureV = (v - drift * (1 + bass * .54)) % 1;
            radius =
                128 -
                bass * 15 +
                math.sin(theta * 5 + v * 21 - roll * 7) * high * 9;
            x = math.cos(theta) * radius;
            y = math.sin(theta) * radius;
            z = (textureV - .5) * 543;
            width *= .76 + textureV * .42;
          case LyricVisual.planet:
            final longitude = u * _turn + roll;
            final latitude = (v - .5) * math.pi;
            radius =
                119 +
                bass * 17 +
                math.sin(longitude * 6 + latitude * 9 + roll * 6) * high * 16;
            x = math.cos(longitude) * math.cos(latitude) * radius;
            y = math.sin(latitude) * radius;
            z = math.sin(longitude) * math.cos(latitude) * radius;
            // Let the translucent back hemisphere be visible at the perimeter.
            if (z < -18 && (row + col) % 3 != 0) continue;
            width *= .69 + .50 * ((z + radius) / (radius * 2));
          default:
            return;
        }
        z += _coverRelief(u, textureV, image);
        camera.put(x, y, z);
        width *= fx[LyricFx.point];
        if (image != null &&
            (col + row) % 5 == 0 &&
            (fx.on(LyricFx.bloom) || fx.on(LyricFx.edge))) {
          cloud.add(camera, pigment: 1, glow: 2);
        }
        if (!fx.on(LyricFx.backCover) && camera.depth < -18) {
          cloud.add(camera, pigment: 0, glow: 1);
          continue;
        }
        if (image == null) {
          cloud.add(
            camera,
            pigment: seed > .45 ? 1 : 0,
            glow: (seed * 2.8 + bass * .9).floor().clamp(0, 3),
          );
        } else {
          final texX = (cropX + side * u - sampleSize * .5).clamp(
            0.0,
            image.width - sampleSize,
          );
          final texY = (cropY + side * textureV - sampleSize * .5).clamp(
            0.0,
            image.height - sampleSize,
          );
          atlas.add(
            camera: camera,
            cell: width,
            textureSize: sampleSize,
            textureX: texX,
            textureY: texY,
          );
        }
      }
    }
    if (image == null) {
      _drawCloud(
        canvas,
        const Color(0xff30445e),
        const Color(0xffafc5dc),
        cell * .70,
        halo: true,
      );
    } else {
      _drawCloud(
        canvas,
        const Color(0xff394b60),
        const Color(0xffaab9cd),
        cell * .63,
        halo: true,
      );
      atlas.draw(canvas, image, bounds, _coverPaint());
      _paint.colorFilter = null;
    }
  }

  void vinyl(ui.Image? image) {
    _ground(0xff15171a);
    cloud.reset();
    final n = economical ? 5100 : 11200;
    final spin = time * .67;
    final outer = 142 + bass * 6;
    final inner = outer * .48;
    for (var i = 0; i < n; i++) {
      final u = _seed(i + 1603);
      final t = i * 2.399963 + spin;
      final r = inner + (outer - inner) * _seed(i + 4427);
      final ridge = (r - inner).abs() < 1.7 || (r - outer).abs() < 1;
      final groove = math.cos(r * 3.2) * .5 + .5;
      final luster = math.pow(math.cos(t * 2 + spin * .3).abs(), 13).toDouble();
      final light = ridge ? .92 : (groove * .26 + luster * (.27 + high * .24));
      _point(
        math.cos(t) * r,
        math.sin(t) * r,
        groove * 2 + beat * 7,
        ridge || u < luster * .74 ? 1 : 0,
        light,
      );
    }
    _drawCloud(
      canvas,
      const Color(0xff3b4048),
      const Color(0xfff4f2ed),
      1.22,
      halo: true,
    );
    final grid = (fx[LyricFx.coverResolution] * .56).toInt().clamp(
      27,
      economical ? 69 : 108,
    );
    final atlas = resources.cover..reset(grid * grid);
    cloud.reset();
    final side = image == null
        ? 0.0
        : math.min(image.width, image.height).toDouble();
    final texel = side / grid * .64;
    final c = math.cos(spin), s = math.sin(spin);
    for (var row = 0; row < grid; row++) {
      final v = (row + .5) / grid - .5;
      for (var col = 0; col < grid; col++) {
        final u = (col + .5) / grid - .5;
        if (u * u + v * v >= .246) continue;
        camera.put(
          (u * c - v * s) * inner * 2,
          (u * s + v * c) * inner * 2,
          1 + beat * 7 + _coverRelief(u + .5, v + .5, image),
        );
        if (image != null &&
            (fx.on(LyricFx.backCover) || camera.depth >= -18)) {
          atlas.add(
            camera: camera,
            cell: inner * 1.87 / grid * fx[LyricFx.point],
            textureSize: texel,
            textureX: image.width * .5 + side * u - texel * .5,
            textureY: image.height * .5 + side * v - texel * .5,
          );
        } else {
          cloud.add(camera, pigment: (row + col) % 2, glow: 2);
        }
      }
    }
    _drawCloud(canvas, const Color(0xffb25e47), const Color(0xff9b8ea0), 1.6);
    if (image != null) {
      atlas.draw(canvas, image, bounds, _coverPaint());
      _paint.colorFilter = null;
    }
  }

  void requiem(LyricSkullCloud? skull) {
    _ground(0xff191916, center: const Offset(0, -50));
    if (skull == null) return;
    cloud.reset();
    final points = skull.points;
    final step = economical ? 20 : 10;
    for (var i = 0; i < points.length; i += step) {
      final x = points[i];
      final y = points[i + 1];
      final z = points[i + 2];
      final jaw = points[i + 3] > 1.3;
      final noise = points[i + 4];
      // Shade the front surface with a soft upper-left key. Recessed areas
      // stay dark even where rear surface points project through a socket.
      final smoothZ = z + .075;
      final normal = math.sqrt(x * x + y * y + smoothZ * smoothZ);
      final lambert =
          (-x * .48 + y * .31 + smoothZ * .79) / math.max(.12, normal);
      final cavity =
          z < .33 && y > -.29 && y < .24 && x.abs() > .14 && x.abs() < .57;
      final light =
          (.09 + math.max(0, lambert) * .73 + beat * .15 + noise * .07) *
          (cavity
              ? .23
              : z < 0
              ? .36
              : 1);
      final jawDrop = jaw ? (bass * 7 + beat * 8) * (1 - (y + 1) * .42) : 0;
      final swell = 127 + bass * 4;
      _point(
        x * swell,
        -y * swell + 1 + jawDrop + z * 9,
        z * swell + math.sin(y * 7 + time) * (1 + high * 3),
        light > .48 ? 1 : 0,
        light,
      );
    }
    _drawCloud(
      canvas,
      const Color(0xff393c37),
      const Color(0xffb6b5a1),
      .71,
      halo: true,
    );
  }

  void galaxy() {
    _ground(0xff11171b, center: const Offset(0, 80));
    cloud.reset();
    final n = economical ? 4400 : 9200;
    for (var i = 0; i < n; i++) {
      final seed = _seed(i + 17);
      final noise = _seed(i + 2893);
      final lane = i % 5;
      final flow = (_seed(i + 258) + time * (.016 + lane * .002)) % 1;
      final spread = math.sin(flow * _turn + lane * .82);
      final x = (flow - .5) * (bounds.width + 350);
      final y =
          spread * (25 + 14.0 * lane) + (lane - 2) * 25 + (noise - .5) * 64;
      final z = (seed - .5) * 490 + math.cos(flow * 6.2 + lane) * 68;
      _point(
        x,
        y + beat * 11 * spread,
        z,
        i % 9 == 0 ? 1 : 0,
        .19 + seed * .43 + high * .25 + rhythm.bandAt(flow) * .18,
      );
    }
    _drawCloud(
      canvas,
      const Color(0xffc0cad1),
      const Color(0xffeed3b8),
      1.37,
      halo: true,
    );
  }

  // Both audio landscapes live in perspective. Topography builds a continuous
  // low floor with a raised wave front. Workshop projects spaced prisms,
  // low-end ripple pulses and delayed treble streaks into the same volume.
  double _terrainBand(double progress) {
    const eq = [
      LyricFx.subBass,
      LyricFx.bass,
      LyricFx.lowMid,
      LyricFx.mid,
      LyricFx.highMid,
      LyricFx.presence,
      LyricFx.brilliance,
      LyricFx.air,
    ];
    final weight = fx[eq[(progress * 8).floor().clamp(0, 7)]] / 50;
    return (rhythm.bandAt(progress) * weight * fx[LyricFx.intensity]).clamp(
      0.0,
      2.0,
    );
  }

  double _terrainPeak() {
    if (!fx.on(LyricFx.monitor)) return 0;
    final from = fx.on(LyricFx.autoTrack) ? 0.0 : fx[LyricFx.bandStart] / 512;
    final end = fx.on(LyricFx.autoTrack) ? .24 : fx[LyricFx.bandEnd] / 512;
    final signal = [
      for (var i = 0; i <= 8; i++) _terrainBand(from + (end - from) * i / 8),
    ].fold<double>(0, math.max);
    final peak =
        (signal * fx[LyricFx.sensitivity] / 50 - fx[LyricFx.threshold] / 100)
            .clamp(0.0, 1.3);
    return (peak * .55 + beat * .45) * fx[LyricFx.pulse] / 50;
  }

  void topography() {
    final base = fx.color(LyricFx.groundBase) ?? const Color(0xff121a20);
    final cool = fx.color(LyricFx.groundCool) ?? const Color(0xff78bbcc);
    final warm = fx.color(LyricFx.groundWarm) ?? const Color(0xffd9bdb0);
    final accent = fx.color(LyricFx.groundAccent) ?? const Color(0xffd2e7ed);
    _ground(base.toARGB32(), center: const Offset(0, 98));
    final amount = fx[LyricFx.groundAmplitude] / 50;
    final rate = .12 + fx[LyricFx.groundSpeed] / 58;
    final n =
        ((economical ? 34 : 48) +
                fx[LyricFx.groundDensity] * (economical ? .41 : .61))
            .round();
    final pulse = _terrainPeak();
    final resting = !rhythm.available;
    final waveAge = resting ? .13 : (time * .55 * rate) % 1;
    final span = 350 + fx[LyricFx.groundRange] * 5.74;
    final depth = 218 + fx[LyricFx.groundDepth] * 6.24;
    final floor = 51 + fx[LyricFx.groundLower] * 1.04;
    final light = fx[LyricFx.groundGlow] / 50;
    cloud.reset();
    for (var row = 0; row < n; row++) {
      final z = (row / (n - 1) - .57) * depth;
      for (var col = 0; col < n; col++) {
        final u = col / (n - 1);
        final x = (u - .5) * span;
        final radius = math.sqrt(x * x + z * z);
        final wave = math.sin(radius * .067 - time * 3.35 * rate);
        final ringN = (radius - (36 + waveAge * 110)) / 19;
        final angle = math.atan2(z, x);
        final contour = resting ? .7 + .3 * math.sin(2 * angle + .5) : 1.0;
        final ridge =
            math.exp(-ringN * ringN) *
            contour *
            (resting ? 1.04 : .49 + pulse * .90);
        final lift =
            amount *
            (11 * wave +
                (bass * 17 + _terrainBand(u) * 34 + ridge * 82) *
                    math.exp(-radius / 270));
        final far = floor - lift;
        _point(
          x,
          far,
          z,
          ridge > .35 ? 1 : 0,
          .13 + ridge * .74 * light + (wave + 1) * .15,
        );
        if (col % 2 == 0 && row % 2 == 0 && ridge > .22) {
          final tint = Color.lerp(
            Color.lerp(cool, warm, u)!,
            accent,
            (ridge * light * .73).clamp(0.0, 1.0),
          )!;
          final height = resting ? 10 + ridge * 32 : 11.0;
          _column(
            x,
            z,
            far + height,
            far,
            (span / n * .33).clamp(1.4, 6.8),
            tint,
          );
        }
      }
    }
    _drawCloud(
      canvas,
      Color.lerp(base, cool, .68)!,
      accent,
      1.24,
      halo: true,
      localGlow: light,
    );
    if (!fx.on(LyricFx.groundFloat)) return;
    final count = (fx[LyricFx.groundFloatCount] * (economical ? 2.4 : 5.2))
        .round();
    final rateFloat = .22 + fx[LyricFx.groundFloatSpeed] / 60;
    final min = .28 + fx[LyricFx.groundFloatMin] * .032;
    final max = math.max(min, .5 + fx[LyricFx.groundFloatMax] * .045);
    final gain = fx[LyricFx.groundFloatIntensity] / 50;
    for (var i = 0; i < count; i++) {
      final u = _seed(i + 917);
      final z = (_seed(i + 6763) - .53) * (depth + 65);
      final phase = _seed(i + 632) * _turn;
      final y =
          math.sin(phase + time * rateFloat) * 16 -
          10 +
          (_seed(i + 43) - .5) * 170;
      final width = min + (max - min) * _seed(i + 128);
      final tint = Color.lerp(
        base,
        i % 5 == 0 ? warm : cool,
        ((.20 + pulse * .42) * gain).clamp(0.0, 1.0),
      )!;
      _column(
        (u - .5) * (bounds.width + 205),
        z,
        y,
        y - width * 2,
        width,
        tint,
      );
    }
  }

  void _column(
    double x,
    double z,
    double low,
    double top,
    double width,
    Color color,
  ) {
    final a = camera.point(x - width, low, z + width);
    final b = camera.point(x + width, low, z + width);
    final c = camera.point(x + width, low, z - width);
    final at = camera.point(x - width, top, z + width);
    final bt = camera.point(x + width, top, z + width);
    final ct = camera.point(x + width, top, z - width);
    final dt = camera.point(x - width, top, z - width);
    if (fx.on(LyricFx.bloom) &&
        fx[LyricFx.bloomStrength] > 0 &&
        low - top > 47) {
      canvas.drawPath(
        Path()..addPolygon([at, bt, ct, dt], true),
        _paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 + fx[LyricFx.bloomStrength] * 2
          ..color = _pigment(
            color,
          ).withValues(alpha: .25 * fx[LyricFx.bloomStrength]),
      );
      _paint.style = PaintingStyle.fill;
    }
    _face([a, b, bt, at], color.withValues(alpha: .77));
    _face([b, c, ct, bt], Color.lerp(color, const Color(0xff07090e), .59)!);
    _face([at, bt, ct, dt], Color.lerp(color, Colors.white, .26)!);
    if (fx.on(LyricFx.edge)) {
      _line(at, bt, const Color(0xcc10141f), .75);
      _line(bt, ct, const Color(0xb310141f), .75);
      _line(bt, b, const Color(0xa610141f), .75);
    }
  }

  void spectrum() {
    final pair = const [
      (0xff7aafc7, 0xffdd856d),
      (0xff98cee1, 0xffed8a83),
      (0xff2464af, 0xff60e1ed),
      (0xff5c89d3, 0xffb3eeff),
      (0xffb076e1, 0xff79f2aa),
      (0xff2f8971, 0xffc8e485),
      (0xff07b58f, 0xffd0ee18),
      (0xff78818f, 0xfff3f3f2),
      (0xff62a7ff, 0xfff72eaa),
      (0xffd7ad71, 0xffffdb99),
      (0xff85304c, 0xffff8843),
      (0xff6d67e3, 0xffd68ff2),
    ][fx[LyricFx.workshopTheme].toInt()];
    final main = fx.color(LyricFx.workshopMain);
    final cool =
        fx.color(LyricFx.workshopCool) ??
        Color.lerp(Color(pair.$1), main ?? Color(pair.$1), .4)!;
    final warm = fx.color(LyricFx.workshopWarm) ?? main ?? Color(pair.$2);
    final ripple = fx.color(LyricFx.workshopRipple) ?? warm;
    final streak = fx.color(LyricFx.workshopStreak) ?? cool;
    _ground(
      (fx.color(LyricFx.workshopBase) ??
              Color.lerp(const Color(0xff15151e), warm, .06)!)
          .toARGB32(),
      center: const Offset(0, 92),
    );
    final response = fx[LyricFx.workshopRange];
    final sound = fx[LyricFx.workshopIntensity] * fx[LyricFx.workshopGain] / 70;
    final peak = fx[LyricFx.workshopPeak];
    final bands = economical ? 23 : 34;
    // The circles lie on XZ, so a portrait screen and a dragged viewpoint
    // both show the proper elliptical foreshortening.
    for (var i = 0; i < 4; i++) {
      final age = (i / 4 + time * .36) % 1;
      final radius = 26 + age * 240 * response;
      final ring = Path();
      for (var j = 0; j <= 96; j++) {
        final t = j / 96 * _turn;
        final p = camera.point(math.cos(t) * radius, 107, math.sin(t) * radius);
        if (j == 0) {
          ring.moveTo(p.dx, p.dy);
        } else {
          ring.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(
        ring,
        _paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3 + bass * 2
          ..color = ripple.withValues(
            alpha: ((.13 + beat * .72 * sound) * (1 - age)).clamp(0.0, 1.0),
          ),
      );
      _paint.style = PaintingStyle.fill;
    }
    for (var row = 0; row < (economical ? 9 : 16); row++) {
      final z = -250 + row * 24.0;
      for (var i = 0; i < bands; i++) {
        final u = i / (bands - 1);
        final x = (u - .5) * 443;
        final w = math.cos(i * .72 - row * .38 - time * 2.2) * .5 + .5;
        final volume = rhythm.bandAt((u - .5) / response + .5) * sound;
        final height =
            (5 + 18 * w + volume * 81) *
            (1 - (u - .5).abs()) *
            (1 - row * .025);
        _column(
          x,
          z,
          108,
          108 - height,
          5.6 * fx[LyricFx.point],
          Color.lerp(cool, warm, (w + u) * .5)!,
        );
      }
    }
    for (var i = 0; i < (economical ? 19 : 36); i++) {
      final seed = _seed(i + 85);
      final t = (time * (.38 + seed * .29) + seed) % 1;
      final x = (seed - .5) * (bounds.width + 210) + t * 72;
      final y = -190 + t * 230;
      final z = (_seed(i + 93) - .5) * 380;
      final head = camera.point(x, y, z);
      final tail = camera.point(x - 21, y - 34 - high * 28 * peak, z - 25);
      _line(
        head,
        tail,
        streak.withValues(
          alpha: (math.sin(t * math.pi) * (.12 + high * .70) * peak).clamp(
            0.0,
            1.0,
          ),
        ),
        .76 + high * 1.8,
      );
    }
  }

  void eclipse() {
    _ground(0xff0f1218);
    final core = camera.point(0, 0, -28);
    final disc = Rect.fromCircle(center: core, radius: 48 + bass * 6);
    canvas.drawOval(disc.inflate(5), _paint..color = const Color(0xff302819));
    canvas.drawOval(disc, _paint..color = const Color(0xff07080b));
    cloud.reset();
    final n = economical ? 4100 : 9000;
    for (var i = 0; i < n; i++) {
      final ring = i % 8;
      final dust = _seed(i + 8649) - .5;
      final theta = _seed(i + 2910) * _turn + time * (.22 + ring * .013);
      final radius = 48 + ring * 17 + dust * (4 + ring * 1.4) + bass * 8;
      final x = math.cos(theta) * radius;
      final y = math.sin(theta + ring * .15) * radius * (.50 + ring * .035);
      final z = 10 * ring - 33 + math.sin(theta * 2 + ring) * (15 + ring * 2);
      final ridge = .8 - dust.abs() * .55 + high * .19 * math.sin(theta * 13);
      _point(x, y, z, ring >= 3 ? 1 : 0, ridge);
    }
    _drawCloud(
      canvas,
      const Color(0xff92ccde),
      const Color(0xffe5c78c),
      1.09,
      halo: true,
    );
  }

  void rain() {
    _ground(0xff101421, center: const Offset(0, 96));
    cloud.reset();
    final n = economical ? 5100 : 8500;
    for (var i = 0; i < n; i++) {
      final column = i % 56;
      final seed = _seed(column + 2651);
      final fall =
          (_seed(i + 113) + time * (.051 + seed * .085 + bass * .06)) % 1;
      final stripe = math
          .pow((.5 + .5 * math.sin(fall * 95 + seed * 21)).clamp(0, 1), 7)
          .toDouble();
      final z = (_seed(column + 661) - .5) * 420;
      final x =
          (column / 55 - .5) * (bounds.width + 180) +
          math.sin(fall * 4 + seed * 5 + time) * 6;
      _point(
        x + (_seed(i + 8821) - .5) * 3.8,
        fall * 422 - 211,
        z,
        seed < .50 ? 0 : 1,
        .17 + stripe * (.55 + high * .22),
      );
    }
    _drawCloud(
      canvas,
      const Color(0xff68deea),
      const Color(0xffed78b0),
      1.12,
      halo: true,
    );
  }

  void butterflies() {
    _ground(0xff12101b);
    cloud.reset();
    final count = economical ? 245 : 500;
    for (var flock = 0; flock < 12; flock++) {
      final seed = _seed(flock + 400);
      final cx = (flock % 4 - 1.5) * 83 + math.sin(time * .27 + seed * 5) * 21;
      final cy = (flock ~/ 4 - 1) * 79 + math.cos(time * .22 + seed * 7) * 17;
      final cz = (seed - .5) * 190;
      final flap =
          math.sin(time * (1.35 + seed) + flock * 1.72) * (.58 + beat * .18);
      for (var i = 0; i < count; i++) {
        final x = _seed(i + flock * count + 6443) * 2 - 1;
        final y = _seed(i * 13 + flock) * 2 - 1;
        if (y.abs() + x.abs() * .45 > 1.07) continue;
        final rib = math.sin(y * 16 - x.abs() * 13).abs();
        final w = x * (30 + bass * 9);
        _point(
          cx + w,
          cy + y * (16 + (1 - x.abs()) * 14),
          cz + x.abs() * 41 * flap + rib * 2,
          x < 0 ? 0 : 1,
          .17 + rib * .37 + high * .15 + (1 - x.abs()) * .18,
        );
      }
    }
    _drawCloud(
      canvas,
      const Color(0xff91e7d6),
      const Color(0xfff1a9dd),
      1.13,
      halo: true,
    );
  }

  void bloom() {
    _ground(0xff0a181c);
    cloud.reset();
    final n = economical ? 6600 : 14000;
    for (var i = 0; i < n; i++) {
      final r = math.pow(_seed(i + 2481), .73).toDouble();
      final theta = i * 2.399963 + r * .79 + time * .13;
      final petal = .5 + .5 * math.cos(theta * 9 - r * 4.15);
      final radius = (94 + r * 55 + bass * 10) * r * (.66 + petal * .45);
      final fold = math.sin(theta * 9 - r * 6.3 + time * 1.2);
      final z = (1 - r) * 51 - r * r * 34 + fold * (9 + r * 28 + beat * 15);
      _point(
        math.cos(theta) * radius,
        math.sin(theta) * radius * .84 - z * .18,
        z,
        r < .69 ? 0 : 1,
        .11 + petal * .46 + high * .22 + r * .21,
      );
    }
    _drawCloud(
      canvas,
      const Color(0xff68f0cd),
      const Color(0xffa397ff),
      .97,
      halo: true,
    );
  }
}
