import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// Execute the actual packaged geometry shader on the host renderer. Both
/// original and candidate run this identical fixture; their raw RGBA results
/// are compared outside the test. This does not measure Android GPU speed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('full geometry preserves corners, normals and blended necks', () async {
    final program = await ui.FragmentProgram.fromAsset(
      'packages/liquid_glass_widgets/shaders/liquid_glass_geometry_blended.frag',
    );
    const output = String.fromEnvironment('PERF242_GEOMETRY_OUTPUT');
    for (final dpr in [1.0, 2.625, 3.0]) {
      for (final kind in [
        'roundrect',
        'asymmetric',
        'squircle',
        'neck',
        'wide-menu',
        'overlapping-neck',
      ]) {
        for (final nativeEdge in [0.0, 1.0]) {
          final shader = program.fragmentShader();
          final width = (120 * dpr).ceil();
          final height = (96 * dpr).ceil();
          shader.setFloat(0, width.toDouble());
          shader.setFloat(1, height.toDouble());
          final settings = [
            1.5,
            .01,
            12 * dpr / 3,
            8 * dpr,
            {'neck', 'wide-menu', 'overlapping-neck'}.contains(kind)
                ? 3.0
                : 1.0,
            dpr,
          ];
          for (var i = 0; i < settings.length; i++) {
            shader.setFloat(2 + i, settings[i]);
          }
          final shapes = <List<double>>[
            [
              kind == 'squircle' ? 1 : 3,
              60 * dpr,
              52 * dpr,
              92 * dpr,
              68 * dpr,
              18 * dpr,
              (kind == 'asymmetric' ? 5 : 18) * dpr,
            ],
            [2, 60 * dpr, 10 * dpr, 26 * dpr, 16 * dpr, 0, 0],
            [
              2,
              60 * dpr,
              (kind == 'overlapping-neck' ? 49 : 22) * dpr,
              12 * dpr,
              25 * dpr,
              0,
              0,
            ],
          ];
          if (kind == 'wide-menu') {
            shapes[0][3] = 110 * dpr;
            shapes[0][4] = 78 * dpr;
          }
          for (var slot = 0; slot < 16; slot++) {
            for (var field = 0; field < 7; field++) {
              shader.setFloat(
                8 + slot * 7 + field,
                slot < shapes.length ? shapes[slot][field] : 0,
              );
            }
          }
          shader.setFloat(120, nativeEdge);
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawRect(
            Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
            Paint()..shader = shader,
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(width, height);
          picture.dispose();
          final bytes = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          expect(bytes, isNotNull);
          expect(bytes!.buffer.asUint8List().any((byte) => byte != 0), isTrue);
          if (output.isNotEmpty) {
            final dir = Directory(output)..createSync(recursive: true);
            final name = '$kind-$dpr-edge$nativeEdge';
            File(
              '${dir.path}/$name.rgba',
            ).writeAsBytesSync(bytes.buffer.asUint8List());
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            File(
              '${dir.path}/$name.png',
            ).writeAsBytesSync(png!.buffer.asUint8List());
          }
          image.dispose();
          shader.dispose();
        }
      }
    }
  });
}
