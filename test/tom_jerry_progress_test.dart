import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/player/domain/tom_jerry_chase.dart';
import 'package:mesting_music/features/player/presentation/tom_jerry_progress.dart';
import 'package:mesting_music/features/player/presentation/ip_progress_decoration.dart';
import 'package:mesting_music/features/themes/theme_controller.dart';
import 'package:mesting_music/features/themes/music_theme_preset.dart';
import 'package:mesting_music/features/themes/progress_outfit_picker.dart';
import 'support/ui_fix_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeUiFixCapture);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'opening, expression cadence, one-shot wipe, seated hold and restart',
    () {
      final chase = TomJerryChase(playing: true, trackId: 'a');
      expect(chase.phase, ChasePhase.opening);
      chase.advance(const Duration(seconds: 1));
      expect(chase.phase, ChasePhase.running);
      chase.advance(const Duration(seconds: 4));
      expect(chase.frame, inInclusiveRange(48, 71));
      chase.advance(const Duration(seconds: 4));
      expect(chase.frame, inInclusiveRange(72, 95));
      chase.update(playing: false, trackId: 'a');
      expect(chase.phase, ChasePhase.stopping);
      chase.advance(const Duration(seconds: 1));
      expect(chase.frame, 144);
      chase.advance(const Duration(minutes: 5));
      expect(chase.phase, ChasePhase.resting);
      expect(chase.frame, 144);
      chase.update(playing: true, trackId: 'a');
      expect(chase.phase, ChasePhase.restarting);
      chase.advance(const Duration(seconds: 1));
      expect(chase.phase, ChasePhase.running);
    },
  );
  test(
    'rapid pause/resume interrupts acting, repeated states and seeking do not reset',
    () {
      final chase = TomJerryChase(playing: true, trackId: 'a');
      chase.update(playing: false, trackId: 'a');
      chase.update(playing: true, trackId: 'a');
      expect(chase.phase, ChasePhase.restarting);
      chase.advance(const Duration(milliseconds: 500));
      final frame = chase.frame;
      chase.update(playing: true, trackId: 'a', opening: false);
      expect(chase.frame, frame);
      chase.update(playing: true, trackId: 'b');
      expect(chase.phase, ChasePhase.opening);
      chase.update(playing: false, trackId: 'c');
      expect(chase.phase, ChasePhase.resting);
      chase.update(playing: true, trackId: 'c');
      expect(chase.phase, ChasePhase.opening);
      chase.settle();
      expect(chase.phase, ChasePhase.running);
    },
  );
  test(
    'outfit defaults to matching rail and custom rail preserves character across restart',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      final controller = container.read(themeVisualSettingsProvider.notifier);
      await controller.setProgressOutfit(ProgressDecoration.tomJerry);
      expect(
        container.read(themeVisualSettingsProvider).progressStyle,
        ProgressDecoration.tomJerry,
      );
      await controller.setProgressStyle(ProgressDecoration.kuromi);
      expect(
        container.read(themeVisualSettingsProvider).progressCharacter,
        ProgressDecoration.tomJerry,
      );
      final restored = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(restored.dispose);
      expect(
        restored.read(themeVisualSettingsProvider).progressCharacter,
        ProgressDecoration.tomJerry,
      );
      expect(
        restored.read(themeVisualSettingsProvider).progressStyle,
        ProgressDecoration.kuromi,
      );
    },
  );
  test('pair remains in bounds and outside destination at both edges', () {
    for (final width in [160.0, 280.0, 500.0]) {
      for (final progress in [0.0, .5, 1.0]) {
        final left = progressCompanionLeft(
          ip: MusicThemeIp.tomJerry,
          progress: progress,
          availableWidth: width,
          companionWidth: 80,
        );
        expect(left, greaterThanOrEqualTo(0));
        expect(left + 80, lessThanOrEqualTo(width - 12));
      }
    }
  });
  test(
    'atlas contains all 145 transparent frames in a bounded decoded image',
    () async {
      final data = await rootBundle.load(TomJerryProgress.atlasAsset);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final image = (await codec.getNextFrame()).image;
      expect(image.width, 1024);
      expect(image.height, 1520);
      final pixels = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      for (var i = 0; i < 145; i++) {
        final corner = ((i ~/ 8) * 80 * image.width + (i % 8) * 128) * 4 + 3;
        expect(pixels.getUint8(corner), 0, reason: 'atlas gutter $i');
      }
      image.dispose();
      codec.dispose();
    },
  );
  int frame(WidgetTester tester) {
    final paint = tester.widget<CustomPaint>(
      find
          .descendant(
            of: find.byType(TomJerryProgress),
            matching: find.byType(CustomPaint),
          )
          .first,
    );
    return (paint.painter as dynamic).frame as int;
  }

  Future<void> awaitArtwork(WidgetTester tester) async {
    for (var attempt = 0; attempt < 30; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      final paint = tester.widget<CustomPaint>(
        find
            .descendant(
              of: find.byType(TomJerryProgress),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      if ((paint.painter as dynamic).image != null) return;
    }
    fail('The production atlas must finish decoding before visual assertions');
  }

  testWidgets(
    'live acting respects pause, reduced motion, TickerMode and lifecycle',
    (tester) async {
      final playing = ValueNotifier(true),
          visible = ValueNotifier(true),
          reduced = ValueNotifier(false);
      addTearDown(playing.dispose);
      addTearDown(visible.dispose);
      addTearDown(reduced.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder(
            valueListenable: visible,
            builder: (_, show, _) => ValueListenableBuilder(
              valueListenable: reduced,
              builder: (_, reduce, _) => MediaQuery(
                data: MediaQueryData(
                  size: const Size(800, 600),
                  disableAnimations: reduce,
                ),
                child: TickerMode(
                  enabled: show,
                  child: Center(
                    child: SizedBox(
                      width: 80,
                      height: 50,
                      child: ValueListenableBuilder(
                        valueListenable: playing,
                        builder: (_, play, _) =>
                            TomJerryProgress(playing: play, trackId: 'a'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await awaitArtwork(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(frame(tester), inInclusiveRange(0, 23));
      await tester.pump(const Duration(seconds: 2));
      expect(frame(tester), inInclusiveRange(24, 47));
      playing.value = false;
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(frame(tester), 144);
      await tester.pump(const Duration(seconds: 3));
      expect(frame(tester), 144);
      playing.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(frame(tester), inInclusiveRange(120, 143));
      visible.value = false;
      await tester.pump();
      final frozen = frame(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(frame(tester), frozen);
      visible.value = true;
      await tester.pump();
      reduced.value = true;
      await tester.pump();
      expect(frame(tester), 24);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 2));
      expect(frame(tester), 24);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('scrolling the companion offscreen stops acting', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: const [
                SizedBox(
                  width: 80,
                  height: 50,
                  child: TomJerryProgress(playing: true, trackId: 'scroll'),
                ),
                SizedBox(height: 2000),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    scroll.jumpTo(600);
    await tester.pump();
    await tester.pump();
    final frozen = frame(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(frame(tester), frozen);
    scroll.jumpTo(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(frame(tester), inInclusiveRange(24, 47));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
  for (final dark in [false, true]) {
    testWidgets(
      'production cheese rail and companion light/dark narrow large text dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(360, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(container.dispose);
        await container
            .read(themeVisualSettingsProvider.notifier)
            .setProgressOutfit(ProgressDecoration.tomJerry);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: dark ? ThemeData.dark() : ThemeData.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: true,
                  textScaler: TextScaler.linear(1.8),
                ),
                child: child!,
              ),
              home: RepaintBoundary(
                key: uiFixCaptureKey,
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: const ProgressOutfitPicker(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();
        expect(find.textContaining('汤姆追杰瑞'), findsWidgets);
        await awaitArtwork(tester);
        await captureUiFix(tester, 'tom-jerry-outfit-$dark');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
