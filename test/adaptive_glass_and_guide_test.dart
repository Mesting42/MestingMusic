// This regression checks the fallback style in the pinned Easy renderer.
// ignore_for_file: invalid_use_of_internal_member

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_blender.dart'
    show LiquidGlassBlenderScope;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/auth/presentation/beta_onboarding_page.dart';
import 'package:mesting_music/features/themes/glass_interaction.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:mesting_music/shared/widgets/beta_page_motion.dart';

import 'support/ui_fix_capture.dart';

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize();
    await initializeUiFixCapture();
  });

  testWidgets('a Lite blend keeps its motion material on individual lenses', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: easy.LiquidGlassBlender(
          style: const easy.LiquidGlassStyle(liteGlass: true, blur: 0),
          child: Builder(
            builder: (context) {
              final group = LiquidGlassBlenderScope.maybeOf(context)!;
              expect(group.canBlend, isFalse);
              final member = group.soloStyleFor(const easy.LiquidGlassStyle());
              expect(member.liteGlass, isTrue);
              expect(member.blur, 0);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
  });

  testWidgets('adaptive mode tracks route, a real scroll and the menu spring', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      glassRenderingModePreferenceKey: GlassRenderingMode.adaptive.id,
    });
    final preferences = await SharedPreferences.getInstance();
    late BuildContext page;
    const marker = ValueKey('test-glass-quality');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: GlassRenderingPreferences(
          child: MaterialApp(
            builder: (_, child) => Stack(
              children: [
                child!,
                Positioned(
                  child: GlassMotionMaterial(
                    builder: (context, quality, _) => Opacity(
                      key: marker,
                      opacity: quality,
                      child: const SizedBox.shrink(),
                    ),
                  ),
                ),
              ],
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  page = context;
                  return ListView.builder(
                    itemCount: 40,
                    itemExtent: 64,
                    itemBuilder: (_, index) => Text('第 $index 行'),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    double quality() => tester.widget<Opacity>(find.byKey(marker)).opacity;
    expect(quality(), 1);
    final activity = GlassInteractionScope.of(page)!;

    Navigator.of(
      page,
    ).push(betaContentRoute<void>(const Scaffold(body: Text('设置'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 48));
    expect(quality(), 0);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 95));
    expect(quality(), 0);
    await tester.pump(const Duration(milliseconds: 2));
    expect(quality(), 1);
    Navigator.of(page).pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    final drag = await tester.startGesture(const Offset(230, 380));
    await drag.moveBy(const Offset(0, -160));
    await tester.pump();
    expect(quality(), 0);
    await drag.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(quality(), 1);

    final metrics = FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 1000,
      pixels: 80,
      viewportDimension: 480,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1,
    );
    activity.observeScroll(
      ScrollStartNotification(metrics: metrics, context: page),
    );
    activity.observeScroll(
      ScrollEndNotification(metrics: metrics, context: page),
    );
    await tester.pump(const Duration(milliseconds: 145));
    expect(quality(), 0);
    activity.observeScroll(
      ScrollStartNotification(metrics: metrics, context: page),
    );
    await tester.pump(const Duration(milliseconds: 60));
    expect(quality(), 0);
    activity.observeScroll(
      ScrollEndNotification(metrics: metrics, context: page),
    );
    await tester.pump(const Duration(milliseconds: 97));
    await tester.pump(const Duration(milliseconds: 97));
    expect(quality(), 1);

    showBetaGlassPopover<void>(
      context: page,
      anchor: const Rect.fromLTWH(190, 70, 48, 48),
      builder: (_) => const SizedBox(height: 180, child: Text('歌曲菜单')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 48));
    expect(quality(), 0);
    final lens = find.byKey(const ValueKey('easy122-anchored-menu-morph'));
    expect(tester.widget<easy.LiquidGlassMorph>(lens).style.liteGlass, isTrue);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(activity.value, false);
    expect(quality(), 1);
    expect(tester.widget<easy.LiquidGlassMorph>(lens).style.liteGlass, isFalse);
    Navigator.of(page).pop();
    await tester.pump();
    expect(quality(), 0);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('歌曲菜单'), findsNothing);
    expect(quality(), 1);
    expect(preferences.getString(glassRenderingModePreferenceKey), 'adaptive');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'arriving guide heading follows swipe before illustration and summary',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: RepaintBoundary(
              key: uiFixCaptureKey,
              child: BetaOnboardingPage(onFinish: () {}),
            ),
          ),
        ),
      );
      double opacity(int page, int stage) => tester
          .widget<Opacity>(
            find
                .descendant(
                  of: find.byKey(ValueKey('guide-module-$page-$stage')),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;

      expect(opacity(0, 0), 0);
      await tester.pump(const Duration(milliseconds: 92));
      expect(opacity(0, 0), inExclusiveRange(0, 1));
      expect(opacity(0, 1), 0);
      expect(opacity(0, 2), 0);
      await captureUiFix(
        tester,
        '151-guide-title-only',
        settleAnimations: false,
      );
      await tester.pump(const Duration(milliseconds: 170));
      expect(opacity(0, 0), 1);
      expect(opacity(0, 1), inExclusiveRange(0, 1));
      expect(opacity(0, 2), 0);
      await tester.pumpAndSettle();
      await captureUiFix(tester, '151-guide-discovery');
      expect(opacity(0, 2), 1);

      await tester.tap(find.byKey(const ValueKey('guide-next')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(opacity(1, 0), greaterThan(0));
      expect(opacity(1, 1), 0);
      expect(opacity(1, 2), 0);
      await captureUiFix(
        tester,
        '151-guide-page-handoff',
        settleAnimations: false,
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 32));
      expect(opacity(1, 0), 1);
      expect(opacity(1, 1), inExclusiveRange(0, 1));
      expect(opacity(1, 2), 0);
      await tester.pumpAndSettle();
      await captureUiFix(tester, '151-guide-player');
      expect(opacity(1, 2), 1);
      await tester.tap(find.bySemanticsLabel('上一页'));
      await tester.pumpAndSettle();
      expect(opacity(0, 2), 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
