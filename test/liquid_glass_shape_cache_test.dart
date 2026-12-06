// The warm-cache ownership contract belongs to the vendored renderer.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_shape_cache.dart';

List<ui.Image> _texture() {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder);
  final picture = recorder.endRecording();
  try {
    return [picture.toImageSync(1, 1)];
  } finally {
    picture.dispose();
  }
}

void main() {
  tearDown(() {
    LiquidGlassShapeCache.enabled = false;
    LiquidGlassShapeCache.enabled = true;
  });

  test('an idle shape is reused and disabling the cache spares borrowers', () {
    final key = Object();
    final first = LiquidGlassShapeCache.acquire(key, 1, 1, _texture);
    LiquidGlassShapeCache.release(first);
    final reused = LiquidGlassShapeCache.acquire(key, 1, 1, _texture);
    expect(reused, same(first));

    LiquidGlassShapeCache.enabled = false;
    expect(reused.images.single.debugDisposed, isFalse);
    LiquidGlassShapeCache.release(reused);
    expect(reused.images.single.debugDisposed, isTrue);
  });

  test('the warm cache removes its oldest idle outline at capacity', () {
    final entries = [
      for (var index = 0; index < 13; index++)
        LiquidGlassShapeCache.acquire(Object(), 1, 1, _texture),
    ];
    for (final entry in entries) {
      LiquidGlassShapeCache.release(entry);
    }

    expect(entries.first.images.single.debugDisposed, isTrue);
    expect(LiquidGlassShapeCache.holds(entries.first.key), isFalse);
    expect(LiquidGlassShapeCache.holds(entries.last.key), isTrue);
    LiquidGlassShapeCache.enabled = false;
    expect(entries.last.images.single.debugDisposed, isTrue);
  });
}
