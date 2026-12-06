// The transform must match the vendored renderer's compositing coordinates.
// ignore_for_file: implementation_imports

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_transform_tracking.dart';

void main() {
  testWidgets('backdrop geometry follows moving clips and enabled filters', (
    tester,
  ) async {
    const target = ValueKey('lens');
    final backdrop = LiquidGlassBackdropTransform();
    final transform = backdrop.matrix;

    Future<void> verify({
      required bool insideFilter,
      required Offset shift,
    }) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: Transform.rotate(
              angle: .17,
              child: ImageFiltered(
                enabled: insideFilter,
                imageFilter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
                child: ClipRect(
                  child: Transform.translate(
                    offset: shift,
                    child: const SizedBox(
                      key: target,
                      height: 50,
                      width: 90,
                      child: ColoredBox(color: Color(0xFFFFFFFF)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final lens = tester.renderObject(find.byKey(target));
      final expected = liquidGlassFilterSubpassAncestor(lens);
      expect(expected, insideFilter ? isNotNull : isNull);
      expect(backdrop.update(lens), same(expected));
      expect(backdrop.matrix, same(transform));
      expect(
        backdrop.matrix.storage,
        orderedEquals(lens.getTransformTo(expected).storage),
      );
    }

    await verify(insideFilter: false, shift: const Offset(4, 16));
    await verify(insideFilter: true, shift: const Offset(8, 31));
    await verify(insideFilter: false, shift: const Offset(2, 42));
  });
}
