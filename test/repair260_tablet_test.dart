import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/experience/presentation/beta_bottom_bar.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'support/ui_fix_capture.dart';

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize(enablePerformanceMonitor: false);
    await initializeUiFixCapture();
  });
  testWidgets(
    'phone tabs keep the track clear while tapping and dragging to the edges',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final text = TextEditingController();
      final focus = FocusNode();
      addTearDown(text.dispose);
      addTearDown(focus.dispose);
      var tab = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: GlassRenderingModeScope(
            mode: GlassRenderingMode.performance,
            child: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: StatefulBuilder(
                  builder: (context, setState) => BetaMusicBottomBar(
                    selectedIndex: tab,
                    onTabSelected: (value) => setState(() => tab = value),
                    searchConfig: GlassSearchBarConfig(
                      controller: text,
                      focusNode: focus,
                      onSearchToggle: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tabs = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
      expect(tabs.settings!.glassColor, Colors.transparent);
      expect(tabs.settings!.shadowElevation, 0);
      expect(tabs.pressScale, 1);
      expect(tabs.indicatorExpansion.horizontal, 12);
      final first = tester.getCenter(find.text('发现').hitTestable().first);
      final last = tester.getCenter(find.text('我的').hitTestable().first);
      await tester.tapAt(last);
      await tester.pumpAndSettle();
      expect(tab, 3);
      final gesture = await tester.startGesture(last);
      await tester.pump(const Duration(milliseconds: 500));
      await gesture.moveTo(first);
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tab, 0);
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in GlassRenderingMode.values) {
    for (final soda in [false, true]) {
      testWidgets(
        'generous centered tablet tabs retain phone width mode=$mode soda=$soda',
        (tester) async {
          final text = TextEditingController();
          final focus = FocusNode();
          addTearDown(text.dispose);
          addTearDown(focus.dispose);
          addTearDown(tester.view.reset);
          var selected = -1;
          for (final size in [
            const Size(1280, 800),
            const Size(800, 1280),
            const Size(390, 844),
            const Size(560, 800),
          ]) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            await tester.pumpWidget(
              RepaintBoundary(
                key: uiFixCaptureKey,
                child: GlassRenderingModeScope(
                  mode: mode,
                  child: GlassRendererScope(
                    performance: mode == GlassRenderingMode.performance,
                    child: MaterialApp(
                      debugShowCheckedModeBanner: false,
                      theme: ThemeData.dark(),
                      builder: (_, child) =>
                          GlassMotionPreferences(child: child!),
                      home: Scaffold(
                        body: Align(
                          alignment: Alignment.bottomCenter,
                          child: BetaMusicBottomBar(
                            selectedIndex: 0,
                            soda: soda,
                            onTabSelected: (value) => selected = value,
                            accessory: const Center(child: Text('正在播放')),
                            searchConfig: GlassSearchBarConfig(
                              controller: text,
                              focusNode: focus,
                              autoFocusOnExpand: false,
                              onSearchToggle: (_) {},
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final rect = tester.getRect(
              find.byKey(const ValueKey('beta6-official-music-bar')),
            );
            final tablet = size.shortestSide >= 600;
            expect(rect.width, tablet ? 720 : size.width);
            expect(rect.center.dx, closeTo(size.width / 2, .01));
            expect(tester.takeException(), isNull);
            if (tablet && size.width > size.height) {
              await tester.tap(find.text('我的').first);
              await tester.pumpAndSettle();
              expect(
                selected,
                3,
                reason: 'real tab hit testing is still in bounded coordinates',
              );
              await captureUiFix(
                tester,
                '125-tablet-${mode.name}-${soda ? 'soda' : 'music'}',
              );
            }
          }
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
