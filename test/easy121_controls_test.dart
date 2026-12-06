// Pinned upstream type is inspected to exercise the live scrub pipeline.
// ignore_for_file: implementation_imports
import 'package:liquid_glass_easy/src/widgets/components/bottom_nav_bar/liquid_glass_animated_nav_bar.dart'
    show LiquidGlassAnimatedNavBar;
import 'package:liquid_glass_easy/src/widgets/components/bottom_nav_bar/liquid_glass_nav_bar_animated_shell.dart'
    show LiquidGlassAnimatedBottomNavBarShell;
import 'package:liquid_glass_easy/src/widgets/components/bottom_nav_bar/liquid_glass_nav_bar_icon_row.dart'
    show NavBarIconRow;
import 'support/release_145_qa.dart' show initialize145QA, theme145;
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/features/themes/style_option_grid.dart';
import 'package:mesting_music/features/experience/presentation/beta_bottom_bar.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:mesting_music/shared/widgets/music_glass_inputs.dart';
import 'package:mesting_music/shared/widgets/music_glass_segments.dart';

const capture = String.fromEnvironment('CAPTURE121_OUTPUT');
final _captureKey = GlobalKey();

Widget harness(
  GlassRenderingMode mode,
  Widget child, {
  bool dark = false,
  bool reduced = false,
  ValueNotifier<bool>? interaction,
}) => GlassRenderingModeScope(
  mode: mode,
  child: GlassRendererScope(
    performance: mode == GlassRenderingMode.performance,
    interaction: interaction,
    child: MaterialApp(
      theme: theme145(dark),
      builder: (context, app) => RepaintBoundary(
        key: _captureKey,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: GlassMotionPreferences(child: app!),
        ),
      ),
      home: Scaffold(body: child),
    ),
  ),
);

Future<void> screenshot(WidgetTester tester, String name) async {
  if (capture.isEmpty) return;
  await tester.pump(const Duration(milliseconds: 40));
  final future =
      (_captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary)
          .toImage();
  await tester.runAsync(() async {
    final image = await future;
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$capture/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(initialize145QA);

  testWidgets(
    'adaptive motion retains the tab gesture and restores its reveal',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final moving = ValueNotifier(false);
      addTearDown(moving.dispose);
      final selections = <int>[];
      await tester.pumpWidget(
        harness(
          GlassRenderingMode.adaptive,
          Align(
            alignment: Alignment.bottomCenter,
            child: BetaMusicBottomBar(
              selectedIndex: 0,
              onTabSelected: selections.add,
              searchConfig: GlassSearchBarConfig(onSearchToggle: (_) {}),
            ),
          ),
          interaction: moving,
        ),
      );
      await tester.pumpAndSettle();

      final overlay = find.byKey(
        const ValueKey('lg-animated-nav-gesture-overlay'),
      );
      final gestureOwner = tester.element(overlay);
      final region = tester.getRect(overlay);
      final touch = Offset(region.left + region.width * .38, region.center.dy);
      final gesture = await tester.startGesture(touch);
      await tester.pump(const Duration(milliseconds: 60));

      LiquidGlassAnimatedBottomNavBarShell shell() =>
          tester.widget(find.byType(LiquidGlassAnimatedBottomNavBarShell));
      expect(shell().highlightFrac, isNotNull);
      moving.value = true;
      await tester.pump(const Duration(milliseconds: 16));
      expect(shell().highlightFrac, isNull);
      expect(tester.element(overlay), same(gestureOwner));
      final icons = find.byType(NavBarIconRow);
      final row = tester.widget<NavBarIconRow>(icons);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.widget<NavBarIconRow>(icons), same(row));
      await gesture.up();
      await tester.pump();
      expect(selections, [1]);

      moving.value = false;
      await tester.pump(const Duration(milliseconds: 16));
      expect(shell().highlightFrac, isNotNull);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final mode in GlassRenderingMode.values) {
    testWidgets(
      '${mode.name}: glyphs remain visible while scrubbing; controls commit',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var selected = 0;
        var value = .3;
        var switched = false;
        var starts = 0, ends = 0;
        await tester.pumpWidget(
          harness(
            mode,
            StatefulBuilder(
              builder: (context, set) => Column(
                children: [
                  const SizedBox(height: 40),
                  StyleOptionGrid(
                    values: const ['current', 'focus'],
                    labels: const ['当前样式', '聚焦歌词'],
                    selected: 'current',
                    onSelected: (_) {},
                    keyPrefix: 'style121',
                    preview: (_) => const Center(child: Text('此刻，让音乐靠近')),
                  ),
                  MusicSwitch(
                    value: switched,
                    onChanged: (v) => set(() => switched = v),
                  ),
                  MusicSlider(
                    value: value,
                    onChangeStart: (_) => starts++,
                    onChangeEnd: (_) => ends++,
                    onChanged: (v) => set(() => value = v),
                  ),
                  const Spacer(),
                  BetaMusicBottomBar(
                    selectedIndex: selected,
                    onTabSelected: (v) => set(() => selected = v),
                    searchConfig: GlassSearchBarConfig(onSearchToggle: (_) {}),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(easy.LiquidGlassSwitch), findsOneWidget);
        expect(find.byType(easy.LiquidGlassSlider), findsOneWidget);
        await tester.tap(find.byType(easy.LiquidGlassSwitch));
        await tester.pumpAndSettle();
        expect(switched, isTrue);
        await tester.drag(
          find.byType(easy.LiquidGlassSlider),
          const Offset(80, 0),
        );
        await tester.pumpAndSettle();
        expect(value, greaterThan(.3));
        expect(starts, 1);
        expect(ends, 1);
        await screenshot(tester, '${mode.name}-controls');
        final bar = find.byType(LiquidGlassAnimatedNavBar);
        expect(bar, findsOneWidget);
        final rect = tester.getRect(bar);
        final gesture = await tester.startGesture(
          Offset(rect.left + 44, rect.bottom - 42),
        );
        await tester.pump(const Duration(milliseconds: 120));
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.moveBy(const Offset(123, 0));
        await tester.pump(const Duration(milliseconds: 140));
        // Easy draws both glyph rows under its lifted lens, not a hole cut in
        // the page. The labels remain mounted throughout the finger's travel.
        for (final label in ['发现', '功能', '音乐库', '我的']) {
          expect(find.text(label), findsWidgets);
        }
        if (mode == GlassRenderingMode.performance) {
          expect(find.byType(BackdropFilter), findsNothing);
          expect(easy.LiquidGlassEngine.liteGlassOnImpeller, isTrue);
          expect(easy.LiquidGlassEngine.liteGlassOnSkia, isTrue);
        }
        await screenshot(tester, '${mode.name}-drag');
        await gesture.up();
        await tester.pumpAndSettle();
        expect(selected, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('${mode.name}: menu opens, reverses and dispatches once', (
      tester,
    ) async {
      late BuildContext owner;
      final dispatched = <String?>[];
      await tester.pumpWidget(
        harness(
          mode,
          Builder(
            builder: (context) {
              owner = context;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      Future<String?> open() => showBetaGlassPopover<String>(
        context: owner,
        anchor: const Rect.fromLTWH(260, 60, 48, 48),
        width: 240,
        builder: (dialog) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 4; i++)
              ListTile(
                title: Text('操作 $i'),
                onTap: () => Navigator.pop(dialog, '$i'),
              ),
          ],
        ),
      );
      final pending = open().then(dispatched.add);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      if (mode == GlassRenderingMode.fullGlass) {
        expect(find.byType(easy.LiquidGlassMorph), findsOneWidget);
      }
      await tester.pumpAndSettle();
      await screenshot(tester, '${mode.name}-menu');
      await tester.tap(find.text('操作 1'));
      await tester.pump();
      expect(dispatched, isEmpty);
      await tester.pumpAndSettle();
      await pending;
      expect(dispatched, ['1']);
      final reverse = open();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 45));
      Navigator.of(owner, rootNavigator: true).pop();
      await tester.pumpAndSettle();
      expect(await reverse, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('dark selected segment retains readable ink on its light pill', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        GlassRenderingMode.performance,
        Center(
          child: MusicGlassSegments<int>(
            children: const {0: Text('套装'), 1: Text('歌词')},
            groupValue: 1,
            onValueChanged: (_) {},
          ),
        ),
        dark: true,
      ),
    );
    await tester.pumpAndSettle();
    final ink = DefaultTextStyle.of(
      tester.element(find.text('歌词')),
    ).style.color;
    expect(ink, const Color(0xFF1C1C1E));
    expect(tester.takeException(), isNull);
  });

  testWidgets('performance retains task motion; system preference still wins', (
    tester,
  ) async {
    late BuildContext owner;
    Widget content() => Builder(
      builder: (context) {
        owner = context;
        return const SizedBox();
      },
    );
    await tester.pumpWidget(harness(GlassRenderingMode.performance, content()));
    expect(MediaQuery.disableAnimationsOf(owner), isFalse);
    expect(
      PlayerMotionPolicy.durationOf(owner, const Duration(milliseconds: 360)),
      const Duration(milliseconds: 180),
    );
    expect(GlassMotionPreferences.decorationsDisabledOf(owner), isTrue);
    await tester.pumpWidget(
      harness(GlassRenderingMode.performance, content(), reduced: true),
    );
    expect(
      PlayerMotionPolicy.durationOf(owner, const Duration(milliseconds: 360)),
      Duration.zero,
    );
  });
}
