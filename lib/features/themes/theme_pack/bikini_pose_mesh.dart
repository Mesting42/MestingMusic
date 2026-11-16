import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Only the ukulele hand moves over the strings. Full-body sprites retain
/// their approved open eyes and baseline throughout playback and pause.
void paintBikiniPose(
  Canvas canvas,
  ui.Image image,
  int cell,
  Rect destination, {
  required double strum,
}) {
  final width = image.width / 3;
  final source = Rect.fromLTWH(cell * width, 0, width, image.height.toDouble());

  if (strum == 0) {
    canvas.drawImageRect(
      image,
      source,
      destination,
      Paint()..filterQuality = FilterQuality.low,
    );
    return;
  }
  // The grid deforms only the small strumming-hand patch.
  // A single triangle batch remains confined to this decorative boundary.
  const divisions = 24;
  final positions = Float32List((divisions + 1) * (divisions + 1) * 2);
  final texture = Float32List(positions.length);
  final indices = Uint16List(divisions * divisions * 6);
  for (var row = 0; row <= divisions; row++) {
    for (var col = 0; col <= divisions; col++) {
      final x = col / divisions, y = row / divisions;
      var dx = 0.0, dy = 0.0;
      if (cell == 1 && strum != 0) {
        final distance =
            math.pow((x - .410) / .15, 2) + math.pow((y - .670) / .10, 2);
        final influence = math
            .pow((1 - distance).clamp(0.0, 1.0), 2)
            .toDouble();
        dy += strum * .030 * influence;
        dx += strum * .012 * influence;
      }
      final index = (row * (divisions + 1) + col) * 2;
      positions[index] = destination.left + (x + dx) * destination.width;
      positions[index + 1] = destination.top + (y + dy) * destination.height;
      texture[index] = source.left + x * source.width;
      texture[index + 1] = source.top + y * source.height;
    }
  }
  var next = 0;
  for (var row = 0; row < divisions; row++) {
    for (var col = 0; col < divisions; col++) {
      final a = row * (divisions + 1) + col;
      for (final vertex in [
        a,
        a + 1,
        a + divisions + 1,
        a + 1,
        a + divisions + 2,
        a + divisions + 1,
      ]) {
        indices[next++] = vertex;
      }
    }
  }
  final vertices = ui.Vertices.raw(
    ui.VertexMode.triangles,
    positions,
    textureCoordinates: texture,
    indices: indices,
  );
  final shader = ui.ImageShader(
    image,
    ui.TileMode.clamp,
    ui.TileMode.clamp,
    Float64List.fromList([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
    filterQuality: ui.FilterQuality.low,
  );
  canvas.drawVertices(vertices, BlendMode.srcOver, Paint()..shader = shader);
  vertices.dispose();
  shader.dispose();
}
