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
