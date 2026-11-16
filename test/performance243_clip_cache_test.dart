import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/src/engine/rendering/glass_shape_path_cache.dart';
import 'package:liquid_glass_widgets/src/engine/rendering/glass_clip_path_cache.dart';

class _ClipPaintingContext extends PaintingContext {
  _ClipPaintingContext(super.containerLayer, super.estimatedBounds);
  void finish() => stopRecordingIfNeeded();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'composited and canvas clips match Flutter while a resting clip retains identity',
    () async {
      final cache = GlassClipPathCache();
      final path = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(2, 3, 70, 44),
            const Radius.circular(15),
          ),
        );
      final retained = cache.shift(path, const Offset(9, 7));
      for (var frame = 0; frame < 60; frame++) {
        expect(
          identical(cache.shift(path, const Offset(9, 7)), retained),
          true,
        );
      }
      for (final clip in [
        Clip.antiAlias,
        Clip.hardEdge,
        Clip.antiAliasWithSaveLayer,
        Clip.none,
      ]) {
        for (final offset in [Offset.zero, const Offset(9.25, 7.5)]) {
          for (final composited in [false, true]) {
            Future<List<int>> render(bool optimized) async {
              final root = OffsetLayer();
              final handle = LayerHandle<OffsetLayer>(root);
              final context = _ClipPaintingContext(
                root,
                const Rect.fromLTWH(0, 0, 100, 80),
              );
              void paint(PaintingContext context, Offset offset) {
                context.canvas.drawRect(
                  const Rect.fromLTWH(0, 0, 90, 70).shift(offset),
                  Paint()..color = const Color(0xffaf4b25),
                );
              }

              if (optimized) {
                cache.push(
                  context,
                  composited,
                  offset,
                  const Rect.fromLTWH(0, 0, 90, 70),
                  path,
                  paint,
                  clipBehavior: clip,
                );
              } else {
                context.pushClipPath(
                  composited,
                  offset,
                  const Rect.fromLTWH(0, 0, 90, 70),
                  path,
                  paint,
                  clipBehavior: clip,
                );
              }
              context.finish();
              final image = await root.toImage(
                const Rect.fromLTWH(0, 0, 100, 80),
              );
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              );
              final pixels = bytes!.buffer.asUint8List().toList();
              image.dispose();
              handle.layer = null;
              return pixels;
            }

            expect(
              await render(true),
              await render(false),
              reason: '$clip $offset $composited',
            );
          }
        }
      }
      cache.clear();
      expect(identical(cache.shift(path, const Offset(9, 7)), retained), false);
    },
  );
  test(
    'live backdrop can reuse its clip; geometry and in-place matrix edits invalidate it',
    () async {
      final cache = GlassShapePathCache();
      final round = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(8, 8, 90, 48),
            const Radius.circular(22),
          ),
        );
      final neck = Path()..addOval(const Rect.fromLTWH(40, 0, 24, 24));
      final transform = Matrix4.identity();
      final parts = [(round, transform), (neck, Matrix4.identity())];
      final first = cache.resolve(parts);
      for (var frame = 0; frame < 60; frame++) {
        expect(identical(cache.resolve(parts), first), true);
      }
      // A new transform instance with identical values is still the same pose.
      expect(
        identical(
          cache.resolve([(round, Matrix4.identity()), parts[1]]),
          first,
        ),
        true,
      );
      for (final x in [1.0, 12.0, 3.0, 0.0]) {
        transform.setTranslationRaw(x, 2, 0);
        final clipped = cache.resolve(parts);
        expect(identical(clipped, first), false);
        final fresh = Path();
        for (final part in parts) {
          fresh.addPath(part.$1, Offset.zero, matrix4: part.$2.storage);
        }
        Future<List<int>> pixels(Path path) async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder)..clipPath(path);
          canvas.drawPaint(Paint()..color = const Color(0xff58a9fd));
          final picture = recorder.endRecording();
          final image = await picture.toImage(128, 80);
          final bytes = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          final result = bytes!.buffer.asUint8List().toList();
          image.dispose();
          picture.dispose();
          return result;
        }

        expect(await pixels(clipped), await pixels(fresh));
      }
      final replaced = cache.resolve([(Path.from(round), transform)]);
      expect(identical(replaced, first), false);
      expect(identical(cache.resolve(const []), replaced), false);
      cache.clear();
      expect(identical(cache.resolve(parts), first), false);
    },
  );
}
