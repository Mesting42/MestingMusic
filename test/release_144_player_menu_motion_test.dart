import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/features/experience/presentation/player_more_menu.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';

import 'release_120_shadow_test.dart' as glass;

void main() {
  setUpAll(LiquidGlassWidgets.initialize);

  testWidgets(
    'tall player menu starts dismissing promptly and dispatches after closing',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final selected = <String>[];
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          adaptiveQuality: false,
          child: MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.only(top: 36, right: 16),
                child: Align(
                  alignment: Alignment.topRight,
                  child: PlayerMoreMenu(
                    trigger: const Text('更多'),
                    groups: [
                      for (var group = 0; group < 3; group++)
                        [
                          for (var item = 0; item < 3; item++)
                            PlayerMenuAction(
                              '$group-$item',
                              '歌曲操作 $group-$item',
                              CupertinoIcons.music_note,
                            ),
                        ],
                    ],
                    onSelected: selected.add,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('更多'));
      await tester.pumpAndSettle();
      expect(find.byType(easy.LiquidGlassMorph), findsOneWidget);
      expect(find.text('歌曲操作 0-0'), findsOneWidget);
      await tester.tap(find.text('歌曲操作 0-0'));
      await tester.pump();
      expect(selected, isEmpty);
      expect(find.byType(BetaLiquidMenu), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 55));
      expect(
        selected,
        isEmpty,
        reason: 'Business action waits for the actual spring, not a route fade',
      );
      await tester.pumpAndSettle();
      expect(selected, ['0-0']);
      expect(find.byType(BetaLiquidMenu), findsNothing);
      await tester.tap(find.text('更多'));
      for (var frame = 0; frame < 7; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.byType(BetaLiquidMenu), findsOneWidget);
      await tester.tapAt(const Offset(20, 800));
      await tester.pumpAndSettle();
      expect(find.byType(BetaLiquidMenu), findsNothing);
      expect(selected, ['0-0']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('full player disclosure resizes the same lens and can close', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const disclosure = ValueKey('player-style-disclosure');
    final choices = <String>[];
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        adaptiveQuality: false,
        child: GlassRenderingModeScope(
          mode: GlassRenderingMode.fullGlass,
          child: MaterialApp(
            builder: (_, child) => GlassMotionPreferences(child: child!),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topRight,
                child: PlayerMoreMenu(
                  trigger: const Text('更多'),
                  groups: const [
                    [
                      PlayerMenuAction('save', '收藏', CupertinoIcons.heart),
                      PlayerMenuAction('info', '歌曲资料', CupertinoIcons.info),
                      PlayerMenuAction('share', '分享', CupertinoIcons.share),
                    ],
                  ],
                  disclosure: const PlayerMenuDisclosure(
                    title: '封面样式',
                    current: '标准',
                    actions: [
                      PlayerMenuAction('vinyl', '黑胶', CupertinoIcons.circle),
                    ],
                  ),
                  onSelected: choices.add,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('更多'));
    await tester.pumpAndSettle();
    final lens = find.byType(easy.LiquidGlassMorph);
    final original = tester.state(lens);
    final menu = tester.widget<easy.LiquidGlassMorph>(lens);
    expect(menu.style.blur, greaterThan(0));
    expect(menu.style.refractionWidth, greaterThan(0));
    expect(menu.motion.stiffness, easy.LiquidGlassMorphMotion.plain.stiffness);
    expect(menu.motion.blended, isFalse);
    expect(menu.motion.advanced.contentBlur, 0);
    await tester.tap(find.byKey(disclosure));
    await tester.pumpAndSettle();
    expect(tester.state(lens), same(original));
    expect(
      tester.widget<easy.LiquidGlassMorph>(lens).height,
      lessThan(menu.height!),
    );
    await tester.tap(find.byKey(disclosure));
    await tester.pumpAndSettle();
    expect(tester.widget<easy.LiquidGlassMorph>(lens).height, menu.height);
    await tester.tap(find.byKey(disclosure));
    await tester.pumpAndSettle();
    await tester.tap(find.text('黑胶'));
    await tester.pump();
    expect(choices, isEmpty);
    await tester.pumpAndSettle();
    expect(choices, ['vinyl']);
    expect(lens, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'large morphing glass caps intermediate matte pixels and restores the endpoint',
    () {
      final lens = glass.lens();
      final motion = ValueNotifier<double>(0);
      final animation = Animation<double>.fromValueListenable(motion);
      addTearDown(lens.dispose);
      addTearDown(motion.dispose);
      lens.matteAnimation = animation;
      const panel = Size(236, 420);
      expect(lens.debugMatteResolution(panel), 3);
      motion.value = .5;
      final moving = lens.debugMatteResolution(panel);
      expect(
        moving * moving * panel.width * panel.height,
        closeTo(256 * 1024, .01),
      );
      expect(lens.debugMatteResolution(const Size(80, 38)), 3);
      motion.value = 1;
      expect(lens.debugMatteResolution(panel), 3);
      motion.value = .8;
      expect(lens.debugMatteResolution(panel), moving);
      lens.matteAnimation = null;
      expect(lens.debugMatteResolution(panel), 3);
    },
  );

  testWidgets(
    'full glass delegates shape evolution to upstream Morph through reversal',
    (tester) async {
      final motion = AnimationController(vsync: tester);
      var rowBuilds = 0;
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          adaptiveQuality: false,
          child: MaterialApp(
            home: GlassRenderingModeScope(
              mode: GlassRenderingMode.fullGlass,
              child: Scaffold(
                body: Builder(
                  builder: (context) => BetaLiquidMenu(
                    animation: motion,
                    motion: BetaMenuMotion.player,
                    layout: BetaMenuLayout(
                      anchor: const Rect.fromLTWH(720, 40, 48, 48),
                      media: MediaQuery.of(context),
                      width: 280,
                    ),
                    child: Builder(
                      builder: (_) {
                        rowBuilds++;
                        return const SizedBox(
                          width: 280,
                          height: 350,
                          child: Text('menu item'),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(easy.LiquidGlassMorph), findsOneWidget);
      for (final value in [.1, .6, .3, 1.0, .2, 0.0]) {
        motion.value = value;
        await tester.pump();
      }
      // The upstream morph replaces the retired manual source/neck geometry.
      // Content must remain bounded and the route must still reverse cleanly.
      expect(find.byKey(const ValueKey('beta105-liquid-neck')), findsNothing);
      expect(rowBuilds, lessThanOrEqualTo(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      motion.dispose();
    },
  );

  testWidgets(
    'player menu can reverse during opening without moving or rebuilding its rows',
    (tester) async {
      final motion = AnimationController(
        vsync: tester,
        duration: BetaMenuMotion.player.openDuration,
        reverseDuration: BetaMenuMotion.player.closeDuration,
      );
      var builds = 0;
      try {
        await tester.pumpWidget(
          LiquidGlassWidgets.wrap(
            adaptiveQuality: false,
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => BetaLiquidMenu(
                    animation: motion,
                    motion: BetaMenuMotion.player,
                    layout: BetaMenuLayout(
                      anchor: const Rect.fromLTWH(720, 40, 48, 48),
                      media: MediaQuery.of(context),
                      width: 280,
                      fromInnerEdge: true,
                    ),
                    child: Builder(
                      builder: (_) {
                        builds++;
                        return const SizedBox(width: 280, height: 440);
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        // Seed the native measured source before reversing its keyed children.
        await tester.pump();
        await tester.pump();
        await tester.pump();
        for (final elapsed in [40, 90, 180]) {
          motion.value = 0;
          motion.forward();
          await tester.pump();
          await tester.pump(Duration(milliseconds: elapsed));
          final before = tester.getRect(find.byType(easy.LiquidGlassMorph));
          motion.reverse();
          await tester.pump();
          final after = tester.getRect(find.byType(easy.LiquidGlassMorph));
          expect((after.topLeft - before.topLeft).distance, lessThan(.01));
          expect(after.size.width, closeTo(before.width, .01));
          expect(after.size.height, closeTo(before.height, .01));
          await tester.pump(const Duration(milliseconds: 15));
          expect(
            tester
                .widget<easy.LiquidGlassMorph>(
                  find.byType(easy.LiquidGlassMorph),
                )
                .child!
                .key,
            const ValueKey('menu-closed'),
          );
          // The bounded sampling field stays put while the two internal
          // shapes drain. Resizing that field would jump their coordinates.
          expect(tester.getRect(find.byType(easy.LiquidGlassMorph)), before);
        }
        expect(builds, lessThanOrEqualTo(4));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        motion.dispose();
      }
    },
  );
}
