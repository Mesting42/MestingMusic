import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const stageFocalLength = 540.0;

/// Requiem's original, unmodified point data. Each XYZ position is followed
/// by a material tag and seed. Retaining that shape preserves the silhouette
/// from oblique viewing angles and lets the bottom jaw respond to audio.
class LyricSkullCloud {
  LyricSkullCloud(ByteData data)
    : points = Float32List.view(
        data.buffer,
        data.offsetInBytes,
        data.lengthInBytes ~/ 4,
      ) {
    if (data.lengthInBytes % 20 != 0 || points.isEmpty) {
      throw const FormatException('Invalid lyric skull point cloud');
    }
  }

  final Float32List points;
}

final lyricSkullCloudProvider = FutureProvider<LyricSkullCloud>(
  (_) async => LyricSkullCloud(
    await rootBundle.load('assets/lyric_stage/skull-decimation-points.bin'),
  ),
);

/// Allocation-free perspective projection for the thousands of particles.
/// The rotation order and focal distance match the Flutter lyric plane.
class LyricStageProjection {
  LyricStageProjection(
    Offset pose, {
    this.depthScale = 1,
    this.twist = 0,
    this.scatter = 0,
  }) : _yawCos = math.cos(pose.dx),
       _yawSin = math.sin(pose.dx),
       _pitchCos = math.cos(pose.dy),
       _pitchSin = math.sin(pose.dy);

  final double depthScale, twist, scatter;
  final double _yawCos, _yawSin, _pitchCos, _pitchSin;
  double x = 0, y = 0, depth = 0, scale = 1;

  void put(double u, double v, double w) {
    if (twist != 0 || scatter != 0) {
      final curl = twist * w / 220;
      u += curl * v + scatter * 15 * math.sin(u * .13 + w * .08);
      v -= curl * u + scatter * 15 * math.cos(v * .12 + w * .09);
    }
    w *= depthScale;
    final z = w * _yawCos - u * _yawSin;
    depth = v * _pitchSin + z * _pitchCos;
    scale = stageFocalLength / (stageFocalLength - depth).clamp(76, 2000);
    x = (u * _yawCos + w * _yawSin) * scale;
    y = (v * _pitchCos - z * _pitchSin) * scale;
  }

  Offset point(double u, double v, double w) {
    put(u, v, w);
    return Offset(x, y);
  }
}

/// Group points by pigment and depth. Flutter gets one point draw per batch
/// instead of a separate circle/path allocation for every vertex.
class LyricParticleBuffer {
  static const _buckets = 8;
  final _positions = List.generate(_buckets, (_) => Float32List(2048));
  final _lengths = Int32List(_buckets);
  final _paint = Paint()..strokeCap = StrokeCap.round;

  void reset() => _lengths.fillRange(0, _buckets, 0);

  void add(
    LyricStageProjection camera, {
    required int pigment,
    required int glow,
  }) {
    final bucket = pigment * 4 + glow;
    final index = _lengths[bucket];
    var storage = _positions[bucket];
    if (index == storage.length) {
      storage = Float32List(index * 2)..setAll(0, storage);
      _positions[bucket] = storage;
    }
    storage[index] = camera.x;
    storage[index + 1] = camera.y;
    _lengths[bucket] = index + 2;
  }

  void draw(
    Canvas canvas,
    Color low,
    Color high,
    double size, {
    double halo = 0,
    bool edge = false,
  }) {
    for (var bucket = 0; bucket < _buckets; bucket++) {
      final length = _lengths[bucket];
      if (length == 0) continue;
      final glow = bucket % 4;
      final color = bucket < 4 ? low : high;
      final points = Float32List.sublistView(_positions[bucket], 0, length);
      final width = size * (.61 + glow * .32);
      if (halo > 0 && glow >= 2) {
        canvas.drawRawPoints(
          PointMode.points,
          points,
          _paint
            ..strokeWidth = width * (1.4 + halo * 1.7)
            ..color = color.withValues(alpha: .09 * halo),
        );
      }
      if (edge) {
        canvas.drawRawPoints(
          PointMode.points,
          points,
          _paint
            ..strokeWidth = width * 1.63
            ..color = const Color(0xff202731),
        );
      }
      canvas.drawRawPoints(
        PointMode.points,
        points,
        _paint
          ..strokeWidth = width
          ..color = color.withValues(alpha: .19 + glow * .23),
      );
    }
  }
}

/// Two typed arrays reused by album-driven presets. Capacity grows at most
/// when the quality mode changes. A write cursor covers the visible tiles.
class LyricCoverAtlas {
  Float32List _positions = Float32List(0);
  Float32List _source = Float32List(0);
  int _length = 0;

  void reset(int capacity) {
    _length = 0;
    if (_positions.length < capacity * 4) {
      _positions = Float32List(capacity * 4);
      _source = Float32List(capacity * 4);
    }
  }

  void add({
    required LyricStageProjection camera,
    required double cell,
    required double textureSize,
    required double textureX,
    required double textureY,
  }) {
    final i = _length;
    final side = cell * camera.scale;
    _positions[i] = side / textureSize;
    _positions[i + 1] = 0;
    _positions[i + 2] = camera.x - side * .5;
    _positions[i + 3] = camera.y - side * .5;
    _source[i] = textureX;
    _source[i + 1] = textureY;
    _source[i + 2] = textureX + textureSize;
    _source[i + 3] = textureY + textureSize;
    _length += 4;
  }

  void draw(Canvas canvas, Image image, Rect bounds, Paint paint) {
    if (_length == 0) return;
    canvas.drawRawAtlas(
      image,
      Float32List.sublistView(_positions, 0, _length),
      Float32List.sublistView(_source, 0, _length),
      null,
      null,
      bounds,
      paint,
    );
  }
}

class LyricVisualResources {
  final cloud = LyricParticleBuffer();
  final cover = LyricCoverAtlas();
}
