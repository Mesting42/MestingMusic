import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/experience/presentation/beta_bottom_bar.dart';
import 'package:mesting_music/features/settings/presentation/settings_page.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_control_material.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:mesting_music/shared/widgets/beta_glass_rendering.dart';
import 'package:mesting_music/shared/widgets/liquid_glass_sheet.dart';
import 'support/ui_fix_capture.dart';

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize();
    await initializeUiFixCapture();
  });

  testWidgets('performance tab bar keeps a lightweight translucent backing', (
    tester,
  ) async {
    final text = TextEditingController();
    final focus = FocusNode();
    addTearDown(text.dispose);
    addTearDown(focus.dispose);
    Widget bar(GlassRenderingMode mode) => MaterialApp(
      home: Scaffold(
        bottomNavigationBar: GlassRenderingModeScope(
          mode: mode,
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
    Future<GlassTabBar> material(GlassRenderingMode mode) async {
      await tester.pumpWidget(bar(mode));
      await tester.pump();
      return tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    }

    final lightweight = await material(GlassRenderingMode.performance);
    expect(lightweight.quality, GlassQuality.standard);
    expect(lightweight.settings!.blur, 0);
    expect(lightweight.settings!.glassColor.a, closeTo(.82, .001));
    final premium = await material(GlassRenderingMode.fullGlass);
    expect(premium.settings!.glassColor.a, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'adaptive search pill keeps its ${brightness.name} tint in motion',
      (tester) async {
        final interaction = ValueNotifier(false);
        addTearDown(interaction.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: GlassRenderingModeScope(
              mode: GlassRenderingMode.adaptive,
              child: GlassRendererScope(
                performance: false,
                interaction: interaction,
                child: Scaffold(
                  bottomNavigationBar: BetaMusicBottomBar(
                    selectedIndex: 0,
                    onTabSelected: (_) {},
                    searchConfig: GlassSearchBarConfig(onSearchToggle: (_) {}),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final pill = find.byKey(const ValueKey('pill-collapsed'));
        final lens = find.descendant(
          of: pill,
          matching: find.byType(easy.LiquidGlassLens),
        );
        final motionSurface = find.descendant(
          of: pill,
          matching: find.byType(PerformanceGlassSurface),
        );
        final idleStyle = tester.widget<easy.LiquidGlassLens>(lens).style;
        expect(idleStyle.color.a, 0);
        expect(idleStyle.blur, greaterThan(0));

        interaction.value = true;
        await tester.pump();
        expect(lens, findsNothing);
        final movingTint = tester
            .widget<PerformanceGlassSurface>(motionSurface)
            .color;
        final expectedTint = brightness == Brightness.light
            ? const Color(0xFFF2F2F7)
            : const Color(0xFF1C1C1E);
        expect(movingTint.withValues(alpha: 1), expectedTint);
        expect(movingTint.a, closeTo(.82, .001));

        interaction.value = false;
        await tester.pump();
        expect(motionSurface, findsNothing);
        final settledStyle = tester.widget<easy.LiquidGlassLens>(lens).style;
        expect(settledStyle.color, idleStyle.color);
        expect(settledStyle.blur, idleStyle.blur);
        expect(settledStyle.refractionIndex, idleStyle.refractionIndex);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  test(
    'default, invalid preference and rapid saved selections restore',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      ProviderContainer makeContainer() => ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
      );
      final first = makeContainer();
      expect(
        first.read(glassRenderingModeProvider),
        GlassRenderingMode.performance,
      );
      final controller = first.read(glassRenderingModeProvider.notifier);
      await Future.wait([
        controller.select(GlassRenderingMode.fullGlass),
        controller.select(GlassRenderingMode.performance),
        controller.select(GlassRenderingMode.fullGlass),
      ]);
      expect(
        first.read(glassRenderingModeProvider),
        GlassRenderingMode.fullGlass,
      );
      expect(
        preferences.getString(glassRenderingModePreferenceKey),
        'fullGlass',
      );
      first.dispose();
      final restored = makeContainer();
      expect(
        restored.read(glassRenderingModeProvider),
        GlassRenderingMode.fullGlass,
      );
      restored.dispose();
      await preferences.setString(glassRenderingModePreferenceKey, 'unknown');
      final invalid = makeContainer();
      expect(
        invalid.read(glassRenderingModeProvider),
        GlassRenderingMode.performance,
      );
      invalid.dispose();
    },
  );

  testWidgets('settings switches live materials and preserves form state', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
    final field = TextEditingController(text: '保持输入');
    field.selection = const TextSelection(baseOffset: 1, extentOffset: 3);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: uiFixCaptureKey,
          child: GlassRenderingPreferences(
            child: MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    const GlassRenderingModeSettings(),
                    BetaControlMaterial.uniform(
                      child: BetaGlassField(
                        key: const ValueKey('preserved-field'),
                        child: TextField(controller: field),
                      ),
                    ),
                    const BetaGlassMenuSurface(
                      child: SizedBox(width: 200, height: 80),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final element = tester.element(
      find.byKey(const ValueKey('preserved-field')),
    );
    final menu = find.byKey(const ValueKey('beta13-glass-menu-surface'));
    expect(tester.widget<GlassContainer>(menu).quality, GlassQuality.standard);
    expect(tester.widget<GlassContainer>(menu).settings!.blur, 0);
    await captureUiFix(tester, '112-settings-performance');
    await tester.tap(
      find.byKey(const ValueKey('glass-rendering-mode-fullGlass')),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(glassRenderingModeProvider),
      GlassRenderingMode.fullGlass,
    );
    final full = tester.widget<GlassContainer>(menu);
    expect(full.quality, GlassQuality.premium);
    expect(full.settings!.blur, 2.5);
    expect(full.settings!.glassColor.a, closeTo(217 / 255, .001));
    await captureUiFix(tester, '112-settings-full-glass');
    final restoredField = tester.widget<GlassContainer>(
      find.descendant(
        of: find.byKey(const ValueKey('preserved-field')),
        matching: find.byType(GlassContainer),
      ),
    );
    expect(restoredField.quality, GlassQuality.premium);
    expect(restoredField.settings!.blur, 2);
    expect(
      tester.element(find.byKey(const ValueKey('preserved-field'))),
      same(element),
    );
    expect(field.text, '保持输入');
    expect(
      field.selection,
      const TextSelection(baseOffset: 1, extentOffset: 3),
    );
    await tester.tap(
      find.byKey(const ValueKey('glass-rendering-mode-performance')),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(glassRenderingModeProvider),
      GlassRenderingMode.performance,
    );
    expect(tester.widget<GlassContainer>(menu).settings!.blur, 0);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    field.dispose();
    container.dispose();
  });

  for (final mode in GlassRenderingMode.values) {
    testWidgets('sheet and navigation honor ${mode.label}', (tester) async {
      late BuildContext page;
      await tester.pumpWidget(
        GlassRenderingModeScope(
          mode: mode,
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                page = context;
                return Scaffold(
                  body: TextButton(
                    onPressed: () => showLiquidGlassBottomSheet<void>(
                      context: context,
                      builder: (_) =>
                          const SizedBox(height: 180, child: Text('测试抽屉')),
                    ),
                    child: const Text('打开'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      expect(
        BetaGlassRendering.chromeOf(page),
        mode == GlassRenderingMode.performance
            ? GlassQuality.standard
            : GlassQuality.premium,
      );
      expect(
        betaMusicPillGlass(page).blur,
        mode == GlassRenderingMode.performance ? 0 : 2,
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      final sheet = tester.widget<LiquidGlassSurface>(
        find.byKey(liquidGlassSheetSurfaceKey),
      );
      expect(sheet.lightweightFrost, mode == GlassRenderingMode.performance);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('测试抽屉'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
