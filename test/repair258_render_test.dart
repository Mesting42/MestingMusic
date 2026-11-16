import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/experience/presentation/beta_bottom_bar.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'support/ui_fix_capture.dart';

Widget host(GlassRenderingMode mode, Widget child) => RepaintBoundary(
  key: uiFixCaptureKey,
  child: GlassRenderingModeScope(
    mode: mode,
    child: GlassRendererScope(
      performance: mode == GlassRenderingMode.performance,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        builder: (_, child) => GlassMotionPreferences(child: child!),
        home: Scaffold(body: child),
      ),
    ),
  ),
);

Future<void> frames(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize(enablePerformanceMonitor: false);
    await initializeUiFixCapture();
  });
  testWidgets(
    'performance navigation uses one retained row without native dual-layer views',
    (tester) async {
      final focus = FocusNode();
      final text = TextEditingController();
      addTearDown(focus.dispose);
      addTearDown(text.dispose);
      for (final mode in GlassRenderingMode.values) {
        await tester.pumpWidget(
          host(
            mode,
            Align(
              alignment: Alignment.bottomCenter,
              child: BetaMusicBottomBar(
                selectedIndex: 0,
                onTabSelected: (_) {},
                searchConfig: GlassSearchBarConfig(
                  controller: text,
                  focusNode: focus,
                  onSearchToggle: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.binding.transientCallbackCount, 0);
        if (mode == GlassRenderingMode.performance) {
          // A single glyph row plus the selected glyph, rather than two full
          // rows clipped through a lifted lens. Gestures remain production's.
          for (final label in ['发现', '功能', '音乐库', '我的']) {
            expect(find.text(label), findsOneWidget);
          }
          expect(find.byType(PerformanceGlassSurface), findsWidgets);
          expect(find.byType(BackdropFilter), findsNothing);
          expect(find.byType(ImageFiltered), findsNothing);
          expect(find.byType(easy.LiquidGlassLite), findsNothing);
        }
        await captureUiFix(
          tester,
          '124-${mode.name}-navigation',
          settleAnimations: false,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final mode in GlassRenderingMode.values) {
    testWidgets(
      '${mode.name} capsule drains behind the live edge without a floating seed',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var completed = false;
        final anchor = const Rect.fromLTWH(60, 720, 270, 54);
        await tester.pumpWidget(
          host(
            mode,
            Builder(
              builder: (context) => Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fromRect(
                    rect: anchor,
                    child: const ColoredBox(
                      color: Color(0xff303036),
                      child: Center(child: Text('正在播放')),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      unawaited(
                        showBetaGlassPopover<String>(
                          context: context,
                          anchor: anchor,
                          anchorBehavior: BetaMenuAnchorBehavior.keepVisible,
                          builder: (dialog) => Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.of(dialog).pop('queue'),
                                child: const Text('待播列表'),
                              ),
                              TextButton(
                                onPressed: () =>
                                    Navigator.of(dialog).pop('close'),
                                child: const Text('关闭'),
                              ),
                            ],
                          ),
                        ).then((_) => completed = true),
                      );
                    },
                    child: const Text('打开菜单'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开菜单'));
        await frames(tester, 110);
        expect(find.byType(BetaLiquidMenu), findsOneWidget);
        await captureUiFix(
          tester,
          '124-${mode.name}-capsule-open',
          settleAnimations: false,
        );
        await tester.tap(find.text('待播列表'));
        await tester.pump();
        // Morph retains outgoing and incoming originals during its crossfade;
        // the incoming 1px destination is deliberately behind the live pill.
        final source = tester.getRect(
          find.byKey(const ValueKey('menu-closed')).last,
        );
        expect(source.center.dy, greaterThan(anchor.top));
        expect(source.width, lessThanOrEqualTo(1));
        expect(source.height, lessThanOrEqualTo(1));
        final menu = find.byType(BetaLiquidMenu);
        final clips = tester
            .widgetList<ClipRect>(
              find.descendant(of: menu, matching: find.byType(ClipRect)),
            )
            .where((clip) => clip.clipper != null);
        expect(
          clips.any(
            (clip) =>
                clip.clipper!.getClip(const Size(390, 844)).bottom ==
                anchor.top,
          ),
          isTrue,
        );
        await frames(tester, 14);
        await captureUiFix(
          tester,
          '124-${mode.name}-capsule-closing',
          settleAnimations: false,
        );
        await frames(tester, 110);
        expect(completed, isTrue);
        expect(find.byType(BetaLiquidMenu), findsNothing);
        expect(find.text('正在播放'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
