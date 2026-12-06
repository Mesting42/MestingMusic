import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/experience/presentation/beta_bottom_bar.dart';
import 'package:mesting_music/features/experience/presentation/player_content_transition.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:mesting_music/shared/widgets/music_glass_material.dart';

Widget harness(GlassRenderingMode mode, Widget child) =>
    GlassRenderingModeScope(
      mode: mode,
      child: GlassRendererScope(
        performance: mode == GlassRenderingMode.performance,
        child: MaterialApp(
          builder: (_, child) => GlassMotionPreferences(child: child!),
          home: Scaffold(body: child),
        ),
      ),
    );

void main() {
  setUpAll(
    () => LiquidGlassWidgets.initialize(enablePerformanceMonitor: false),
  );

  testWidgets(
    'mode changes preserve the live editor and select the Easy renderer',
    (tester) async {
      final mode = ValueNotifier(GlassRenderingMode.performance);
      final text = TextEditingController(text: '保留编辑状态');
      final focus = FocusNode();
      addTearDown(mode.dispose);
      addTearDown(text.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder(
          valueListenable: mode,
          builder: (_, value, _) => harness(
            value,
            Column(
              children: [
                BetaGlassField(
                  child: TextField(controller: text, focusNode: focus),
                ),
                BetaGlassButton(onPressed: () {}, child: const Text('操作')),
                const BetaGlassMenuSurface(
                  child: SizedBox(width: 200, height: 60),
                ),
                const MusicGlassMaterial(
                  child: SizedBox(width: 200, height: 60),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(easy.LiquidGlassLens), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      focus.requestFocus();
      await tester.pump();
      text.selection = const TextSelection(baseOffset: 1, extentOffset: 4);
      final editor = tester.state<EditableTextState>(find.byType(EditableText));
      mode.value = GlassRenderingMode.fullGlass;
      await tester.pumpAndSettle();
      expect(find.byType(easy.LiquidGlassLens), findsAtLeastNWidgets(3));
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(editor),
      );
      expect(focus.hasFocus, isTrue);
      expect(
        text.selection,
        const TextSelection(baseOffset: 1, extentOffset: 4),
      );
      mode.value = GlassRenderingMode.performance;
      await tester.pumpAndSettle();
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(editor),
      );
      expect(find.byType(easy.LiquidGlassLens), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('performance restores elevation on raised controls only', (
    tester,
  ) async {
    const elevated = ValueKey('elevated-button');
    const flat = ValueKey('flat-button');
    await tester.pumpWidget(
      harness(
        GlassRenderingMode.performance,
        Row(
          children: [
            BetaGlassButton(
              key: elevated,
              onPressed: () {},
              child: const Text('好友'),
            ),
            BetaGlassButton(
              key: flat,
              castShadow: false,
              onPressed: () {},
              child: const Text('普通按钮'),
            ),
          ],
        ),
      ),
    );

    Finder shadowInside(Key key) => find.descendant(
      of: find.byKey(key),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is ShapeDecoration &&
            (widget.decoration as ShapeDecoration).shadows?.length == 1,
      ),
    );
    expect(shadowInside(elevated), findsOneWidget);
    expect(shadowInside(flat), findsNothing);
    expect(find.byType(easy.LiquidGlassLens), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.getSize(find.byKey(elevated)).height, 52);
  });

  for (final mode in GlassRenderingMode.values) {
    testWidgets(
      '${mode.name} compact navigation never opens IME before explicit search',
      (tester) async {
        final searching = ValueNotifier(false);
        final focus = FocusNode();
        final text = TextEditingController();
        addTearDown(searching.dispose);
        addTearDown(focus.dispose);
        addTearDown(text.dispose);
        await tester.pumpWidget(
          harness(
            mode,
            ValueListenableBuilder(
              valueListenable: searching,
              builder: (_, value, _) => Align(
                alignment: Alignment.bottomCenter,
                child: BetaMusicBottomBar(
                  selectedIndex: 0,
                  onTabSelected: (_) {},
                  // The compact bar is already in the shared search-shaped slot.
                  isSearchActive: true,
                  inline: !value,
                  searchConfig: GlassSearchBarConfig(
                    controller: text,
                    focusNode: focus,
                    autoFocusOnExpand: value,
                    expandWhenActive: value,
                    onSearchToggle: (value) => searching.value = value,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(focus.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        final editorFinder = find.byType(EditableText, skipOffstage: false);
        expect(editorFinder, findsNothing);
        final glass = find.byKey(const ValueKey('tab-pill-collapsed-glass'));
        final lens = tester.widget<AdaptiveGlass>(glass);
        expect(lens.useOwnLayer, isTrue);
        expect(lens.settings.bodyMode, GlassBodyMode.clear);
        expect(tester.getSize(glass).aspectRatio, closeTo(1, .02));
        searching.value = true;
        await tester.pumpAndSettle();
        expect(focus.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        final editor = tester.state<EditableTextState>(editorFinder);
        focus.unfocus();
        searching.value = false;
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(tester.state<EditableTextState>(editorFinder), same(editor));
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${mode.name} keeps visible cover/lyrics/queue transitions and bounds rapid reversals',
      (tester) async {
        final surface = ValueNotifier(0);
        addTearDown(surface.dispose);
        await tester.pumpWidget(
          harness(
            mode,
            ValueListenableBuilder(
              valueListenable: surface,
              builder: (_, value, _) => Center(
                child: PlayerContentTransition(
                  child: SizedBox(
                    key: ValueKey('surface-$value'),
                    width: 200,
                    height: 260,
                    child: Text(['封面', '歌词', '待播'][value]),
                  ),
                ),
              ),
            ),
          ),
        );
        for (final next in [1, 2, 0]) {
          surface.value = next;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 70));
          // Both surfaces visibly participate between the endpoints, including
          // performance mode whose ordinary animations are disabled globally.
          final opacity = tester
              .widgetList<Opacity>(find.byType(Opacity))
              .where((widget) => widget.opacity > 0 && widget.opacity < 1);
          expect(opacity.length, greaterThanOrEqualTo(2));
          await tester.pumpAndSettle();
          expect(find.byKey(ValueKey('surface-$next')), findsOneWidget);
          expect(find.text(['封面', '歌词', '待播'][next]), findsOneWidget);
        }
        for (final next in [1, 2, 1, 0, 2, 0]) {
          surface.value = next;
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            find.text('封面').evaluate().length +
                find.text('歌词').evaluate().length +
                find.text('待播').evaluate().length,
            lessThanOrEqualTo(2),
          );
        }
        await tester.pumpAndSettle();
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${mode.name} search opens the IME and cancels focus after close',
      (tester) async {
        final active = ValueNotifier(false);
        final focus = FocusNode();
        final text = TextEditingController();
        addTearDown(active.dispose);
        addTearDown(focus.dispose);
        addTearDown(text.dispose);
        await tester.pumpWidget(
          harness(
            mode,
            ValueListenableBuilder(
              valueListenable: active,
              builder: (_, value, _) => Align(
                alignment: Alignment.bottomCenter,
                child: BetaMusicBottomBar(
                  selectedIndex: 0,
                  onTabSelected: (_) {},
                  isSearchActive: value,
                  searchConfig: GlassSearchBarConfig(
                    controller: text,
                    focusNode: focus,
                    autoFocusOnExpand: true,
                    onSearchToggle: (value) => active.value = value,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        active.value = true;
        await tester.pump();
        await tester.pump();
        expect(focus.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        active.value = false;
        await tester.pumpAndSettle();
        expect(focus.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        // Close during expansion. A previously queued frame must not reopen IME.
        active.value = true;
        await tester.pump();
        active.value = false;
        await tester.pumpAndSettle();
        expect(focus.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'system remove-animations preference still stops essential player motion',
    (tester) async {
      final surface = ValueNotifier(false);
      addTearDown(surface.dispose);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: ValueListenableBuilder(
              valueListenable: surface,
              builder: (_, value, _) => PlayerMotionPolicy(
                systemDisabled: true,
                performance: true,
                child: PlayerContentTransition(
                  child: Text('$value', key: ValueKey(value)),
                ),
              ),
            ),
          ),
        ),
      );
      surface.value = true;
      await tester.pump();
      expect(find.text('false'), findsNothing);
      expect(find.text('true'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );
}
