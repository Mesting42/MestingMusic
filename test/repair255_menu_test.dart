import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:mesting_music/shared/widgets/beta_popup_menu_button.dart';
import 'package:mesting_music/shared/widgets/beta_text_editing.dart';
import 'support/ui_fix_capture.dart';

Future<void> frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize();
    await initializeUiFixCapture();
  });
  for (final mode in GlassRenderingMode.values) {
    testWidgets(
      '${mode.name} menu borrows actual trigger, measures rows and drains before dispatch',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final selected = <String>[];
        await tester.pumpWidget(
          RepaintBoundary(
            key: uiFixCaptureKey,
            child: LiquidGlassWidgets.wrap(
              adaptiveQuality: false,
              child: GlassRenderingModeScope(
                mode: mode,
                child: MaterialApp(
                  builder: (context, child) =>
                      GlassMotionPreferences(child: child!),
                  home: Scaffold(
                    body: Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 60, right: 20),
                        child: BetaPopupMenuButton<String>(
                          tooltip: '账号选项',
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('编辑个人资料')),
                            PopupMenuItem(
                              value: 'switch',
                              child: Text('切换音乐平台'),
                            ),
                          ],
                          onSelected: selected.add,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byType(BetaPopupMenuButton<String>));
        await frames(tester, 12);
        expect(tester.takeException(), isNull);
        final morph = tester.widget<easy.LiquidGlassMorph>(
          find.byType(easy.LiquidGlassMorph),
        );
        expect(
          morph.motion.stiffness,
          easy.LiquidGlassMorphMotion.fluid.stiffness,
        );
        expect(morph.motion.damping, easy.LiquidGlassMorphMotion.fluid.damping);
        expect(morph.motion.stretch, easy.LiquidGlassMorphMotion.fluid.stretch);
        if (mode == GlassRenderingMode.performance) {
          expect(
            find.descendant(
              of: find.byType(easy.LiquidGlassMorph),
              matching: find.byType(ImageFiltered),
            ),
            findsNothing,
            reason:
                'Lite must apply the host budget, not reset it to an 8px foreground blur',
          );
        }
        expect(morph.child!.key, const ValueKey('menu-open'));
        final menu = tester.getRect(
          find.byWidgetPredicate(
            (widget) =>
                widget is SizedBox && widget.key == const ValueKey('menu-open'),
          ),
        );
        expect(
          menu.height,
          lessThan(160),
          reason: 'Two rows do not reserve the entire available viewport',
        );
        await captureUiFix(
          tester,
          '122-${mode.name}-opening',
          settleAnimations: false,
        );
        await frames(tester, 100);
        final settled = tester.getRect(
          find.byWidgetPredicate(
            (widget) =>
                widget is SizedBox && widget.key == const ValueKey('menu-open'),
          ),
        );
        expect(settled.top, closeTo(60, 1));
        expect(settled.right, closeTo(370, 1));
        await tester.tap(find.text('编辑个人资料'));
        await tester.pump();
        expect(selected, isEmpty);
        expect(find.byType(BetaLiquidMenu), findsOneWidget);
        await frames(tester, 7);
        await captureUiFix(
          tester,
          '122-${mode.name}-closing',
          settleAnimations: false,
        );
        await tester.pumpAndSettle();
        expect(selected, ['edit']);
        expect(find.byType(BetaLiquidMenu), findsNothing);
        await tester.tap(find.byType(BetaPopupMenuButton<String>));
        await frames(tester, 7);
        await tester.tapAt(const Offset(20, 500));
        await tester.pumpAndSettle();
        expect(selected, ['edit']);
        expect(find.byType(BetaLiquidMenu), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets(
    'paste-only selection toolbar sizes to content above keyboard and preserves selection',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final text = TextEditingController();
      addTearDown(text.dispose);
      await tester.pumpWidget(
        RepaintBoundary(
          key: uiFixCaptureKey,
          child: LiquidGlassWidgets.wrap(
            adaptiveQuality: false,
            child: MaterialApp(
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 320),
                    child: TextField(
                      controller: text,
                      contextMenuBuilder: buildBetaEditingMenu,
                      selectionControls: mestingTextSelectionControls,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      editable.showToolbar();
      await frames(tester, 100);
      expect(tester.takeException(), isNull);
      final menu = tester.getRect(
        find.byWidgetPredicate(
          (widget) =>
              widget is SizedBox && widget.key == const ValueKey('menu-open'),
        ),
      );
      expect(menu.width, lessThan(220));
      expect(menu.bottom, lessThan(tester.getRect(find.byType(TextField)).top));
      await captureUiFix(tester, '122-editing-paste', settleAnimations: false);
      editable.hideToolbar();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
