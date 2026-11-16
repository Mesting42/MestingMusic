import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/themes/app_theme.dart';
import 'package:mesting_music/features/themes/music_theme_preset.dart';
import 'package:mesting_music/features/themes/theme_pack/bikini_scene.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack_host.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack_motion.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_appearance.dart';
import 'package:mesting_music/features/themes/music_theme_background.dart';
import 'package:mesting_music/features/themes/theme_controller.dart';
import 'package:mesting_music/shared/widgets/beta_root_tab_viewport.dart';
import 'package:mesting_music/shared/widgets/beta_entrance_readiness.dart';

class _FailOncePreferences extends Fake implements SharedPreferences {
  bool fail = true;
  final values = <String, String>{};
  @override
  String? getString(String key) => values[key];
  @override
  Future<bool> setString(String key, String value) async {
    if (fail) {
      fail = false;
      return false;
    }
    values[key] = value;
    return true;
  }
}

Future<SharedPreferences> preferences([
  Map<String, Object> values = const {},
]) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

Future<void> warmAtlases(WidgetTester tester) async {
  await tester.runAsync(() async {
    final context = tester.element(find.byType(Scaffold).first);
    for (final asset in [bikiniCharactersAsset, bikiniScenesAsset, bikiniShorePosesAsset]) {
      Object? failure;
      await precacheImage(
        AssetImage(asset),
        context,
        onError: (Object error, StackTrace? _) => failure = error,
      );
      expect(failure, isNull);
    }
  });
}

Widget harness(SharedPreferences prefs, {bool reduced = false, Widget? body}) =>
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: Consumer(
        builder: (context, ref, _) => MaterialApp(
          theme: applyAppThemePack(
            buildMestingTheme(musicThemePresetById('classic')),
            ref.watch(appThemePackProvider),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: ThemePackHost(child: child!),
          ),
          home: Scaffold(
            body:
                body ??
                const Column(
                  children: [
                    TextField(key: ValueKey('retained-field')),
                    BikiniSceneHeader(),
                  ],
                ),
          ),
        ),
      ),
    );

void main() {
  testWidgets(
    'Soda white lyrics retain a dark reading surface with the sea pack',
    (tester) async {
      final daytime = applyAppThemePack(
        buildMestingTheme(musicThemePresetById('classic')),
        AppThemePack.bikiniBottom,
      );
      late ThemeData lyricTheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: daytime,
          home: QishuiArtworkAppearance(
            active: true,
            child: Builder(
              builder: (context) {
                lyricTheme = Theme.of(context);
                return const Text('歌词');
              },
            ),
          ),
        ),
      );
      expect(daytime.brightness, Brightness.light);
      expect(lyricTheme.brightness, Brightness.dark);
      expect(lyricTheme.extension<ThemePackMarker>(), isNotNull);
      expect(
        lyricTheme.colorScheme.onSurface.computeLuminance(),
        greaterThan(.7),
      );
      expect(lyricTheme.colorScheme.primary, const Color(0xFFFFD65B));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'cold-start built-in pack does not run the hidden legacy motion background',
    (tester) async {
      final prefs = await preferences({themePackPreferenceKey: 'bikiniBottom'});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            effectiveMusicThemeProvider.overrideWithValue(
              const MusicThemePreset(
                id: 'test-motion',
                ip: MusicThemeIp.classic,
                name: '测试',
                caption: '',
                description: '',
                backgroundAsset: null,
                colors: [Colors.white, Colors.blue],
                accent: Colors.blue,
                motion: ThemeMotion.drift,
              ),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: MusicThemeBackground(child: Text('内容'))),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.binding.transientCallbackCount, 0);
      final context = tester.element(find.byType(MusicThemeBackground));
      await ProviderScope.containerOf(
        context,
      ).read(appThemePackProvider.notifier).select(AppThemePack.original);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  test(
    'unknown pack restores default; a new selection leaves existing dress choices intact',
    () async {
      final prefs = await preferences({
        themePackPreferenceKey: 'future-pack',
        'music_progress_character': 'tomJerry',
        'music_theme_preset': 'classic-dark',
      });
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      expect(container.read(appThemePackProvider), AppThemePack.original);
      await container
          .read(appThemePackProvider.notifier)
          .select(AppThemePack.bikiniBottom);
      expect(prefs.getString(themePackPreferenceKey), 'bikiniBottom');
      expect(prefs.getString('music_progress_character'), 'tomJerry');
      expect(prefs.getString('music_theme_preset'), 'classic-dark');
      await container
          .read(appThemePackProvider.notifier)
          .select(AppThemePack.original);
      expect(container.read(appThemePackProvider), AppThemePack.original);
    },
  );

  test(
    'write failure preserves active pack and does not poison later writes',
    () async {
      final prefs = _FailOncePreferences();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      await expectLater(
        container
            .read(appThemePackProvider.notifier)
            .select(AppThemePack.bikiniBottom),
        throwsStateError,
      );
      expect(container.read(appThemePackProvider), AppThemePack.original);
      await container
          .read(appThemePackProvider.notifier)
          .select(AppThemePack.bikiniBottom);
      expect(container.read(appThemePackProvider), AppThemePack.bikiniBottom);
    },
  );

  test(
    'pack preserves semantic colors and light/dark contrast; original restores caller theme',
    () {
      for (final id in ['classic', 'classic-dark']) {
        final original = buildMestingTheme(musicThemePresetById(id));
        final sea = applyAppThemePack(original, AppThemePack.bikiniBottom);
        expect(sea.brightness, original.brightness);
        expect(sea.colorScheme.error, original.colorScheme.error);
        final contrast =
            (sea.colorScheme.surface.computeLuminance() + .05) /
            (sea.colorScheme.onSurface.computeLuminance() + .05);
        expect(contrast > 1 ? contrast : 1 / contrast, greaterThan(7));
        expect(
          identical(
            applyAppThemePack(original, AppThemePack.original),
            original,
          ),
          isTrue,
        );
      }
    },
  );

  testWidgets(
    'wave switches once and retains text/focus state across pack changes',
    (tester) async {
      await tester.pumpWidget(harness(await preferences()));
      await warmAtlases(tester);
      await tester.enterText(
        find.byKey(const ValueKey('retained-field')),
        '保留输入',
      );
      final field = tester.state(find.byType(EditableText));
      final context = tester.element(find.byType(TextField));
      final change = ThemePackHost.select(context, AppThemePack.bikiniBottom);
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await change;
      expect(find.text('保留输入'), findsOneWidget);
      expect(identical(field, tester.state(find.byType(EditableText))), isTrue);
      expect(hasBikiniTheme(tester.element(find.byType(TextField))), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'scroll, covered route, TickerMode and background stop decorative clocks',
    (tester) async {
      await tester.pumpWidget(
        harness(
          await preferences({themePackPreferenceKey: 'bikiniBottom'}),
          body: SingleChildScrollView(
            child: Column(
              children: [
                const BikiniSceneHeader(),
                Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const AlertDialog(content: Text('弹层')),
                    ),
                    child: const Text('打开弹层'),
                  ),
                ),
                const SizedBox(height: 1800),
              ],
            ),
          ),
        ),
      );
      await warmAtlases(tester);
      await tester.pump();
      dynamic scene = tester.state(find.byType(BikiniSceneView));
      expect(scene.motionRunning, isTrue);
      await tester.tap(find.text('打开弹层'));
      await tester.pump();
      expect(scene.motionRunning, isFalse);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 400));
      expect(scene.motionRunning, isTrue);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -900),
      );
      expect(scene.motionRunning, isFalse);
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        scene.motionRunning,
        isFalse,
        reason: 'Offscreen header must not resume after scrolling',
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(scene.motionRunning, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('reduced motion changes pack without a wave or idle ticker', (
    tester,
  ) async {
    await tester.pumpWidget(harness(await preferences(), reduced: true));
    await warmAtlases(tester);
    final context = tester.element(find.byType(TextField));
    final change = ThemePackHost.select(context, AppThemePack.bikiniBottom);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await change;
    await tester.pump(const Duration(milliseconds: 300));
    final dynamic scene = tester.state(find.byType(BikiniSceneView));
    expect(scene.motionRunning, isFalse);
    expect(find.byType(ThemePackMotionScope), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('retained tab relays consumed ballistic scroll activity', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        await preferences({themePackPreferenceKey: 'bikiniBottom'}),
        body: BetaRootTabViewport(
          index: 0,
          children: [
            Stack(
              children: [
                const Positioned.fill(child: BikiniSceneView()),
                ListView.builder(
                  itemExtent: 80,
                  itemCount: 150,
                  itemBuilder: (_, i) => Text('歌曲 $i'),
                ),
              ],
            ),
            const SizedBox.expand(),
          ],
        ),
      ),
    );
    await warmAtlases(tester);
    await tester.pump();
    final dynamic scene = tester.state(find.byType(BikiniSceneView));
    expect(scene.motionRunning, isTrue);
    await tester.fling(find.byType(ListView), const Offset(0, -300), 2200);
    await tester.pump(const Duration(milliseconds: 100));
    expect(scene.motionRunning, isFalse);
    await tester.pump(const Duration(milliseconds: 450));
    expect(
      scene.motionRunning,
      isFalse,
      reason: 'Inertia still owns the interaction budget',
    );
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(milliseconds: 400));
    expect(scene.motionRunning, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'retained scenes stop while their tab is hidden or still moving',
    (tester) async {
      late StateSetter update;
      bool visible = true, settled = true, entrance = true;
      await tester.pumpWidget(
        harness(
          await preferences({themePackPreferenceKey: 'bikiniBottom'}),
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return BetaTabVisibility(
                visible: visible,
                motionSettled: settled,
                child: BetaEntranceReadiness(
                  ready: entrance,
                  child: TickerMode(
                    enabled: visible,
                    child: const SizedBox(
                      height: 150,
                      width: 390,
                      child: BikiniSceneView(),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await warmAtlases(tester);
      await tester.pump();
      final dynamic scene = tester.state(find.byType(BikiniSceneView));
      expect(scene.motionRunning, isTrue);
      update(() => entrance = false);
      await tester.pump();
      expect(scene.motionRunning, isFalse);
      update(() => entrance = true);
      await tester.pump();
      expect(scene.motionRunning, isTrue);
      update(() => settled = false);
      await tester.pump();
      expect(scene.motionRunning, isFalse);
      update(() {
        settled = true;
        visible = false;
      });
      await tester.pump();
      expect(scene.motionRunning, isFalse);
      update(() => visible = true);
      await tester.pump();
      expect(scene.motionRunning, isTrue);
      expect(
        identical(scene, tester.state(find.byType(BikiniSceneView))),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
