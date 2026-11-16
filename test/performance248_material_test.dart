import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';
import 'package:mesting_music/shared/widgets/beta_page_motion.dart';

void main() {
  setUpAll(LiquidGlassWidgets.initialize);

  testWidgets(
    'performance glass has tint and rim with no shadow or scene read',
    (tester) async {
      final mode = ValueNotifier(GlassRenderingMode.fullGlass);
      addTearDown(mode.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<GlassRenderingMode>(
            valueListenable: mode,
            builder: (_, mode, child) => GlassRenderingModeScope(
              mode: mode,
              child: GlassRendererScope(
                performance: mode == GlassRenderingMode.performance,
                child: child!,
              ),
            ),
            child: Scaffold(
              body: Center(
                child: BetaGlassButton(
                  onPressed: () {},
                  child: const Text('玻璃按钮'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final surface = find.byType(BetaGlassButton);
      final full = tester.widget<easy.LiquidGlassLens>(
        find.descendant(
          of: surface,
          matching: find.byType(easy.LiquidGlassLens),
        ),
      );
      expect(full.style.blur, greaterThan(0));
      expect(full.style.shadow, isNotNull);
      mode.value = GlassRenderingMode.performance;
      await tester.pumpAndSettle();
      final lite = tester.widget<PerformanceGlassSurface>(
        find.descendant(
          of: surface,
          matching: find.byType(PerformanceGlassSurface),
        ),
      );
      expect(lite.color.a, greaterThan(0));
      expect(lite.lightIntensity, greaterThan(0));
      for (final type in [
        easy.LiquidGlassShadow,
        BackdropFilter,
        ImageFiltered,
        easy.LiquidGlassLite,
      ]) {
        expect(
          find.descendant(of: surface, matching: find.byType(type)),
          findsNothing,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'route paints its clip during motion and releases it when settled',
    (tester) async {
      final progress = AnimationController(vsync: tester, value: .5);
      await tester.pumpWidget(
        MaterialApp(
          home: BetaPageMotion(
            animation: progress,
            child: const Center(child: Text('目标页面')),
          ),
        ),
      );
      Iterable<ClipRectLayer> clips() =>
          tester.layers.whereType<ClipRectLayer>();
      final during = clips().length;
      final text = find.text('目标页面');
      final translatedX = tester.getCenter(text).dx;
      expect(during, greaterThan(0));
      progress.value = 1;
      await tester.pump();
      final settledX = tester.getCenter(text).dx;
      expect(translatedX - settledX, inInclusiveRange(370, 410));
      final after = clips().length;
      debugPrint('Window clip layers: moving=$during settled=$after');
      expect(after, during - 1);
      await tester.pumpWidget(const SizedBox.shrink());
      progress.dispose();
    },
  );
}
