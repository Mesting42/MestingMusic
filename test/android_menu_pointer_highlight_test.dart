import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/shared/widgets/beta_glass_menu_item.dart';

void main() {
  testWidgets('a pointer left on an Android menu entry does not select it', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BetaGlassMenuItem(
              onTap: () => taps++,
              child: const Text('歌词时间调整'),
            ),
          ),
        ),
      );
      final row = find.byType(BetaGlassMenuItem);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(row));
      await tester.pumpAndSettle();
      final decoration =
          tester
                  .widget<AnimatedContainer>(
                    find.descendant(
                      of: row,
                      matching: find.byType(AnimatedContainer),
                    ),
                  )
                  .decoration!
              as BoxDecoration;
      final gradient = decoration.gradient! as LinearGradient;
      expect(gradient.colors.every((color) => color.a == 0), isTrue);
      expect(taps, 0);
      await tester.tap(row);
      expect(taps, 1);
      await mouse.removePointer();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
