import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/music_platform/netease/netease_listening_reporter.dart';
import 'package:mesting_music/features/music_platform/netease/netease_playback_settings_page.dart';
import 'package:mesting_music/features/music_platform/retained_kugou_scope.dart';
import 'package:mesting_music/features/themes/app_theme.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/features/themes/music_theme_preset.dart';
import 'package:mesting_music/shared/widgets/beta_selection_controls.dart';
import 'package:mesting_music/shared/widgets/beta_page_motion.dart';

import 'support/personal_profile_fixture.dart';

void main() {
  setUpAll(LiquidGlassWidgets.initialize);
  testWidgets('parent route clips only its live exposed strip through reversal', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final progress = AnimationController(vsync: tester);
    addTearDown(progress.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: BetaParentPageMotion(
          animation: progress,
          child: const RepaintBoundary(
            child: SizedBox.expand(child: ColoredBox(color: Colors.indigo)),
          ),
        ),
      ),
    );
    for (final value in [.25, .5, .8, .5, .1, 0.0]) {
      progress.value = value;
      await tester.pump();
      final fraction = Curves.easeInOutCubic.transform(value);
      final translation = tester.renderObject<RenderFractionalTranslation>(
        find.byType(BetaParentPageMotion),
      );
      expect(translation.translation.dx, closeTo(-fraction, 1e-9));
      final expected = Rect.fromLTRB(0, 0, 390 * (1 - fraction), 844);
      expect(
        tester.layers.whereType<ClipRectLayer>().any((layer) {
          final rect = layer.clipRect;
          return rect != null &&
              (rect.left - expected.left).abs() < 1e-6 &&
              (rect.top - expected.top).abs() < 1e-6 &&
              (rect.width - expected.width).abs() < 1e-6 &&
              (rect.height - expected.height).abs() < 1e-6;
        }),
        value == 0 ? isFalse : isTrue,
        reason:
            'value=$value expected=$expected actual='
            '${tester.layers.whereType<ClipRectLayer>().map((layer) => layer.clipRect).toList()}',
      );
    }
    await tester.pumpWidget(const SizedBox());
  });
  for (final mode in GlassRenderingMode.values) {
    testWidgets('NetEase settings mount only the first visible options $mode', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = (await tester.runAsync(
        () => PersonalProfileFixture.create(
          extraOverrides: [
            retainedKugouScopeProvider.overrideWith((ref) => null),
            savedKugouSessionProvider.overrideWith((ref) async => null),
            neteaseListeningSummaryProvider.overrideWith(
              (ref) => Stream.value((
                accepted: 0,
                confirmed: 0,
                uncertain: 0,
                pendingSeconds: 0,
                held: 0,
              )),
            ),
          ],
        ),
      ))!;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(fixture.dispose);
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fixture.container,
          child: MaterialApp(
            theme: buildMestingTheme(musicThemePresetById('classic')),
            home: GlassRenderingModeScope(
              mode: mode,
              child: const NeteasePlaybackSettingsPage(),
            ),
          ),
        ),
      );
      await tester.pump();
      final firstScreenOptions = find.byType(BetaSwitchTile).evaluate().length;
      debugPrint(
        'PERF247_SETTINGS ${jsonEncode({'mode': mode.name, 'mountedSwitchRows': firstScreenOptions, 'mountedDeepDiagnosticRow': find.text('音源诊断日志').evaluate().length})}',
      );
      if (const bool.fromEnvironment('PERF247_ASSERT_LAZY')) {
        expect(firstScreenOptions, lessThanOrEqualTo(2));
        expect(find.text('音源诊断日志'), findsNothing);
      }
      // Every deferred row must still appear through ordinary scrolling.
      await tester.scrollUntilVisible(
        find.text('玉宁熙 · yuningxi'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('玉宁熙 · yuningxi'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('音源诊断日志'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('音源诊断日志'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
