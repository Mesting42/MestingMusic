import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/themes/glass_interaction.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/features/themes/music_theme_tokens.dart';
import 'package:mesting_music/shared/widgets/liquid_glass_sheet.dart';
import 'package:mesting_music/shared/widgets/beta_content_insets.dart';

void main() {
  for (final finishAtDismissal in [false, true]) {
    final policyName = finishAtDismissal ? 'opted-in' : 'default';
    testWidgets(
      '$policyName adaptive sheet dismissal keeps the route contract',
      (tester) async {
        final activity = GlassInteraction();
        addTearDown(activity.dispose);
        String? selection;
        await tester.pumpWidget(
          MaterialApp(
            builder: (_, child) => GlassRenderingModeScope(
              mode: GlassRenderingMode.adaptive,
              child: GlassInteractionScope(controller: activity, child: child!),
            ),
            home: Scaffold(
              body: Builder(
                builder: (page) => TextButton(
                  onPressed: () async {
                    selection = await showLiquidGlassBottomSheet<String>(
                      context: page,
                      waitForExit: true,
                      finishGlassAtDismissal: finishAtDismissal,
                      blurSigma: 0,
                      builder: (sheet) => TextButton(
                        onPressed: () => Navigator.pop(sheet, 'selected'),
                        child: const Text('Close fixture'),
                      ),
                    );
                  },
                  child: const Text('Open fixture'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open fixture'));
        await tester.pump();
        expect(activity.value, isTrue);
        await tester.pump(const Duration(milliseconds: 321));
        // Opening keeps the shared hysteresis in both configurations.
        expect(activity.value, isTrue);
        await tester.pump(GlassInteraction.quietPeriod);
        expect(activity.value, isFalse);

        await tester.tap(find.text('Close fixture'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(activity.value, isTrue);
        expect(selection, isNull);
        await tester.pump(const Duration(milliseconds: 161));
        expect(activity.value, !finishAtDismissal);
        await tester.pump();
        expect(selection, 'selected');
        expect(find.text('Close fixture'), findsNothing);

        await tester.pump(GlassInteraction.quietPeriod);
        expect(activity.value, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('root drawer captures the secondary page clearance', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 700);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    double? inheritedByContent;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BetaContentInsets(
            bottom: 182,
            child: Builder(
              builder: (page) => TextButton(
                onPressed: () => showLiquidGlassBottomSheet<void>(
                  context: page,
                  useRootNavigator: true,
                  aboveMusicChrome: true,
                  isScrollControlled: true,
                  builder: (sheet) {
                    inheritedByContent = BetaContentInsets.bottomOf(sheet);
                    return const SizedBox(height: 180, child: Text('批量管理下载任务'));
                  },
                ),
                child: const Text('打开批量抽屉'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开批量抽屉'));
    await tester.pumpAndSettle();
    expect(inheritedByContent, 182);
    expect(
      tester.getBottomLeft(find.byKey(liquidGlassSheetSurfaceKey)).dy,
      closeTo(518, .1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('batch drawer stays above the live music clearance', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 700);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final clearance = ValueNotifier<double>(190);
    addTearDown(clearance.dispose);
    const chromeKey = ValueKey('test-music-chrome');
    String? picked;

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => ValueListenableBuilder<double>(
          valueListenable: clearance,
          child: child,
          builder: (context, bottom, child) => BetaContentInsets(
            bottom: bottom,
            child: Stack(
              fit: StackFit.expand,
              children: [
                child!,
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SizedBox(key: chromeKey, height: bottom),
                ),
              ],
            ),
          ),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  picked = await showLiquidGlassBottomSheet<String>(
                    context: context,
                    aboveMusicChrome: true,
                    isScrollControlled: true,
                    builder: (sheet) => ListTile(
                      title: const Text('重试失败任务'),
                      onTap: () => Navigator.pop(sheet, 'retry'),
                    ),
                  );
                },
                child: const Text('批量管理'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('批量管理'));
    await tester.pumpAndSettle();
    final sheet = find.byKey(liquidGlassSheetSurfaceKey);
    final chrome = find.byKey(chromeKey);
    expect(
      tester.getBottomLeft(sheet).dy,
      closeTo(tester.getTopLeft(chrome).dy, .1),
    );

    clearance.value = 112;
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(sheet).dy,
      closeTo(tester.getTopLeft(chrome).dy, .1),
    );
    await tester.tap(find.text('重试失败任务'));
    await tester.pumpAndSettle();
    expect(picked, 'retry');
    expect(sheet, findsNothing);
    expect(chrome, findsOneWidget);
  });

  testWidgets('liquid glass sheet uses its configured material and closes', (
    tester,
  ) async {
    await tester.pumpWidget(
      fullGlassHost(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.pink),
            extensions: [MusicThemeTokens.forBrightness(Brightness.light)],
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showLiquidGlassBottomSheet<void>(
                    context: context,
                    showDragHandle: true,
                    builder: (_) => const SizedBox(
                      height: 220,
                      child: Center(child: Text('液态玻璃抽屉')),
                    ),
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.byKey(liquidGlassSheetSurfaceKey), findsOneWidget);
    final filters = find.descendant(
      of: find.byKey(liquidGlassSheetSurfaceKey),
      matching: find.byType(easy.LiquidGlassLens),
    );
    final lightweight = tester
        .widget<LiquidGlassSurface>(find.byKey(liquidGlassSheetSurfaceKey))
        .lightweightFrost;
    if (lightweight) {
      expect(filters, findsNothing);
      final surface = tester.widget<DecoratedBox>(
        find.byKey(liquidGlassSurfaceBodyKey),
      );
      final decoration = surface.decoration as BoxDecoration;
      final gradient = decoration.gradient! as LinearGradient;
      expect(gradient.colors.every((color) => color.a >= .985), isTrue);
    } else {
      expect(tester.widget<easy.LiquidGlassLens>(filters).style.blur, 3);
    }
    expect(find.text('液态玻璃抽屉'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(liquidGlassSheetSurfaceKey), findsNothing);
  });

  testWidgets(
    'full glass stays live through reversal and drag and retains its panel',
    (tester) async {
      const panelKey = ValueKey('song-menu-test-panel');
      await tester.pumpWidget(
        fullGlassHost(
          GlassRenderingModeScope(
            mode: GlassRenderingMode.fullGlass,
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showLiquidGlassBottomSheet<void>(
                      context: context,
                      builder: (_) => const SizedBox(
                        key: panelKey,
                        height: 240,
                        child: Center(child: Text('歌曲操作')),
                      ),
                    ),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final panel = find.byKey(panelKey);
      final filter = find.descendant(
        of: find.byKey(liquidGlassSheetSurfaceKey),
        matching: find.byType(easy.LiquidGlassLens),
      );

      Future<void> openPartway() async {
        await tester.tap(find.text('打开'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(panel, findsOneWidget);
        expect(tester.widget<easy.LiquidGlassLens>(filter).visibility, isTrue);
      }

      await openPartway();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(tester.widget<easy.LiquidGlassLens>(filter).visibility, isTrue);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);

      await openPartway();
      final content = tester.element(panel);
      await tester.pumpAndSettle();
      expect(tester.widget<easy.LiquidGlassLens>(filter).visibility, isTrue);
      expect(tester.element(panel), same(content));

      final drag = await tester.startGesture(tester.getCenter(panel));
      await drag.moveBy(const Offset(0, 24));
      await tester.pump(const Duration(milliseconds: 20));
      await drag.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.widget<easy.LiquidGlassLens>(filter).visibility, isTrue);
      await tester.pump(const Duration(milliseconds: 150));
      await drag.up();
      await tester.pumpAndSettle();
      expect(tester.widget<easy.LiquidGlassLens>(filter).visibility, isTrue);
      expect(tester.element(panel), same(content));

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(tester.widget<easy.LiquidGlassLens>(filter).visibility, isTrue);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('dark liquid glass omits the bright top edge', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.pink,
            brightness: Brightness.dark,
          ),
          extensions: [MusicThemeTokens.forBrightness(Brightness.dark)],
        ),
        home: const Scaffold(
          body: LiquidGlassSurface(child: SizedBox(height: 220)),
        ),
      ),
    );

    final surface = tester.widget<DecoratedBox>(
      find.byKey(liquidGlassSurfaceBodyKey),
    );
    final decoration = surface.decoration as BoxDecoration;
    final border = decoration.border! as Border;
    expect(border.top, BorderSide.none);
  });

  test('all modal bottom sheets use the shared liquid glass route', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.endsWith('liquid_glass_sheet.dart')) continue;
      // These content sheets deliberately remain opaque. Beta.10 login-method
      // buttons own independent premium glass layers inside their stable sheet,
      // so the sheet itself must not add a second nested glass surface.
      if (entity.path.endsWith('playlist_editor_dialog.dart')) continue;
      if (entity.path.endsWith('beta_welcome_page.dart')) continue;
      // The update route selects the channel's existing material: Beta owns
      // one premium BetaGlassMenuSurface; stable retains the shared route.
      // Its rendered states and navigation are exercised by release_101_ui_test.
      if (entity.path.endsWith('app_update_sheet.dart')) continue;
      if (entity.readAsStringSync().contains('showModalBottomSheet')) {
        offenders.add(entity.path);
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('the left navigation panel uses the liquid glass surface', () {
    final source = File(
      'lib/features/player/presentation/music_hub_top_bar.dart',
    ).readAsStringSync();
    expect(source, contains('liquidGlassSidePanelSurfaceKey'));
    expect(source, contains('LiquidGlassSurface('));
  });

  test(
    'the playback queue does not cover the shared glass with an old panel',
    () {
      final source = File(
        'lib/features/queue/presentation/queue_page.dart',
      ).readAsStringSync();
      expect(source, contains('liquidGlassQueuePageSurfaceKey'));
      expect(source, contains('LiquidGlassSurface('));
      expect(source, isNot(contains('ImageFilter.blur')));
      expect(
        source,
        isNot(contains('tokens.glassStrong.withValues(alpha: .95)')),
      );
    },
  );
}

// Optical assertions target the selected renderer rather than a retired
// BackdropFilter implementation. These tests still exercise reversal, drag,
// dismissal and stable panel state on the actual shared sheet route.
Widget fullGlassHost(Widget child) => GlassRenderingModeScope(
  mode: GlassRenderingMode.fullGlass,
  child: GlassRendererScope(performance: false, child: child),
);
