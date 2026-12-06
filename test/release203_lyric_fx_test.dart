import 'dart:async';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/app/windows/desktop_glass.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/music_rhythm.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/lyrics/domain/lrc_parser.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';
import 'package:mesting_music/features/lyrics/lyric_timing.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_fx_panel.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_fx_settings.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_stage_content.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_stage_font.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_stage_options.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_visual_painter.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_visual_preferences.dart';
import 'package:mesting_music/shared/widgets/music_glass_inputs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_tracks.dart';

const _sample = MusicRhythmFrame(
  level: .57,
  pulse: .65,
  bands: [.75, .65, .55, .31, .43, .52, .15, .21, .31, .19, .56, .47],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(LiquidGlassWidgets.initialize);

  test('YRC end survives LRC merge and leaves a silent gap', () {
    const parser = LrcParser();
    final document = parser.parse(
      '[offset:100]\n'
      '[00:01.00]First phrase\n'
      '[1000,400](1000,180,0)First (1180,220,0)phrase\n'
      '[00:02.00]Next phrase\n',
    );
    expect(document.lines.first.endTime, const Duration(milliseconds: 1500));
    expect(stageLyricCue(document, const Duration(milliseconds: 1480)), (
      index: 0,
      singing: true,
    ));
    expect(stageLyricCue(document, const Duration(milliseconds: 1500)), (
      index: 0,
      singing: false,
    ));
    expect(stageLyricCue(document, const Duration(milliseconds: 2100)), (
      index: 1,
      singing: true,
    ));
    final lrc = parser.parse('[00:01.00]First phrase\n[00:02.00]Next phrase');
    expect(stageLyricCue(lrc, const Duration(milliseconds: 1999)), (
      index: 0,
      singing: true,
    ));
    expect(stageLyricCue(lrc, const Duration(milliseconds: 2000)), (
      index: 1,
      singing: true,
    ));
  });

  test(
    'common and specific settings persist and reset only in the edited scene',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer open() => ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      final first = open();
      final edit = first.read(lyricFxSettingsProvider.notifier);
      edit.preview(LyricVisual.emily, LyricFx.intensity, 1.32);
      edit.preview(LyricVisual.emily, LyricFx.coverResolution, 165);
      edit.preview(LyricVisual.topography, LyricFx.groundAccent, 0x98ccf9);
      edit.preview(LyricVisual.spectrum, LyricFx.workshopPeak, 1.11);
      edit.preview(LyricVisual.none, LyricFx.point, 1.7);
      await edit.commit();
      first.dispose();

      final second = open();
      addTearDown(second.dispose);
      final saved = second.read(lyricFxSettingsProvider);
      expect(saved.forScene(LyricVisual.requiem)[LyricFx.intensity], 1);
      expect(saved.forScene(LyricVisual.emily)[LyricFx.intensity], 1.32);
      expect(saved.forScene(LyricVisual.tunnel)[LyricFx.coverResolution], 140);
      expect(saved.forScene(LyricVisual.emily)[LyricFx.coverResolution], 165);
      expect(
        saved.forScene(LyricVisual.topography).color(LyricFx.groundAccent),
        const Color(0xff98ccf9),
      );
      expect(saved.forScene(LyricVisual.spectrum)[LyricFx.workshopPeak], 1.11);
      expect(saved.forScene(LyricVisual.none)[LyricFx.point], 1.7);
      expect(saved.forScene(LyricVisual.emily)[LyricFx.point], 1);
      second
          .read(lyricFxSettingsProvider.notifier)
          .reset(LyricVisual.emily, local: true);
      final reset = second.read(lyricFxSettingsProvider);
      expect(reset.forScene(LyricVisual.emily)[LyricFx.coverResolution], 140);
      expect(reset.forScene(LyricVisual.spectrum)[LyricFx.workshopPeak], 1.11);
      expect(reset.forScene(LyricVisual.emily)[LyricFx.intensity], 1.32);
      expect(
        LyricFxSettings.decode(
          'not-json',
        ).forScene(LyricVisual.emily)[LyricFx.speed],
        1,
      );
      expect(
        LyricStageFont.sans.style(22).fontFamilyFallback,
        contains('StageSansSC'),
      );
    },
  );

  test('legacy globals migrate once to the scene selected at upgrade', () async {
    SharedPreferences.setMockInitialValues({
      LyricVisualController.preferenceKey: LyricVisual.topography.id,
      LyricFxController.key:
          '{"shared":{"intensity":1.32},"scenes":'
          '{"sonic-topography":{"groundDensity":63},"emily":{"coverResolution":151}}}',
    });
    final prefs = await SharedPreferences.getInstance();
    final first = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    final loaded = first.read(lyricFxSettingsProvider);
    expect(loaded.forScene(LyricVisual.topography)[LyricFx.intensity], 1.32);
    expect(loaded.forScene(LyricVisual.topography)[LyricFx.groundDensity], 63);
    expect(loaded.forScene(LyricVisual.emily)[LyricFx.intensity], 1);
    expect(loaded.forScene(LyricVisual.emily)[LyricFx.coverResolution], 151);
    await Future<void>.delayed(Duration.zero);
    await first.read(lyricVisualProvider.notifier).select(LyricVisual.emily);
    first.dispose();

    final next = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(next.dispose);
    expect(prefs.getString(LyricFxController.key), contains('"schema":2'));
    final saved = next.read(lyricFxSettingsProvider);
    expect(saved.forScene(LyricVisual.emily)[LyricFx.intensity], 1);
    expect(saved.forScene(LyricVisual.topography)[LyricFx.intensity], 1.32);
  });

  test(
    'scene renderer reacts to geometry, palette, terrain and spectrum controls',
    () async {
      final clock = ValueNotifier<double>(2.2);
      addTearDown(clock.dispose);
      Future<int> render(LyricVisual visual, LyricFxValues fx) async {
        const size = Size(280, 160);
        final recorder = ui.PictureRecorder();
        LyricVisualPainter(
          visual: visual,
          rhythm: _sample,
          clock: clock,
          economical: true,
          fx: fx,
        ).paint(Canvas(recorder), size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(280, 160);
        try {
          return Object.hashAll(
            (await image.toByteData())!.buffer.asUint8List(),
          );
        } finally {
          image.dispose();
          picture.dispose();
        }
      }

      for (final (visual, parameter, changed) in [
        (LyricVisual.emily, LyricFx.coverResolution, 52),
        (LyricVisual.planet, LyricFx.depth, 1.72),
        (LyricVisual.galaxy, LyricFx.point, 1.8),
        (LyricVisual.galaxy, LyricFx.background, 0x392593),
        (LyricVisual.galaxy, LyricFx.tint, 0xff5e9a),
        (LyricVisual.topography, LyricFx.groundDensity, 5),
        (LyricVisual.topography, LyricFx.groundFloatCount, 2),
        (LyricVisual.topography, LyricFx.subBass, 75),
        (LyricVisual.spectrum, LyricFx.workshopTheme, 8),
        (LyricVisual.spectrum, LyricFx.workshopGain, 98),
      ]) {
        final values = parameter.group.local
            ? LyricFxValues(const {}, {parameter: changed})
            : LyricFxValues({parameter: changed});
        expect(
          await render(visual, values),
          isNot(await render(visual, const LyricFxValues())),
          reason: parameter.name,
        );
      }
    },
  );

  testWidgets(
    'void uses old layout and scatters at a timed gap before gathering the next line',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        LyricVisualController.preferenceKey: 'void',
      });
      final prefs = await SharedPreferences.getInstance();
      final positions = StreamController<Duration>();
      addTearDown(positions.close);
      const document = LyricsDocument(
        isSynced: true,
        lines: [
          LyricsLine(
            time: Duration.zero,
            endTime: Duration(seconds: 1),
            text: 'Morning light',
          ),
          LyricsLine(
            time: Duration(milliseconds: 1600),
            text: 'Evening arrives',
          ),
          LyricsLine(time: Duration(seconds: 4), text: 'Night follows'),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            currentTrackProvider.overrideWithValue(testTracks.first),
            playbackStateProvider.overrideWith(
              (_) => Stream.value(PlaybackState(playing: true)),
            ),
            positionProvider.overrideWith((_) => positions.stream),
            currentTimedLyricsProvider.overrideWith((_) async => document),
          ],
          child: const MaterialApp(home: Scaffold(body: LyricStageContent())),
        ),
      );
      positions.add(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('legacy-fullscreen-lyrics')),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(find.text('Morning light')).style!.color,
        const Color(0xffdfb2c5),
      );
      Future<void> awaitMasks() async {
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
      }

      await awaitMasks();
      final particles = find.byKey(const ValueKey('lyric-glyph-particles'));
      positions.add(const Duration(milliseconds: 1000));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      expect(find.text('Morning light'), findsNothing);
      expect(particles, findsOneWidget);

      positions.add(const Duration(milliseconds: 1600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.text('Evening arrives'), findsOneWidget);
      expect(particles, findsOneWidget);
      await tester.pumpAndSettle();
      expect(particles, findsNothing);
      positions.add(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(particles, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('parameter tab edits a real scene setting with a live preview', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 390);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      LyricVisualController.preferenceKey: 'sonic-topography',
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            currentTrackProvider.overrideWithValue(testTracks.first),
            playbackStateProvider.overrideWith(
              (_) => Stream.value(PlaybackState()),
            ),
            positionProvider.overrideWith((_) => Stream.value(Duration.zero)),
            currentTimedLyricsProvider.overrideWith(
              (_) async => const LyricsDocument(lines: [], isSynced: false),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => Center(
                  child: TextButton(
                    onPressed: () => showLyricVisualOptions(context, ref),
                    child: const Text('Open lyric options'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open lyric options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('参数'));
    await tester.pumpAndSettle();
    expect(find.text('预览'), findsOneWidget);
    final slider = tester.widget<MusicSlider>(
      find.byKey(const ValueKey('lyric-fx-intensity')),
    );
    slider.onChanged!(1.45);
    slider.onChangeEnd!(1.45);
    await tester.pumpAndSettle();
    expect(
      LyricFxSettings.decode(
        prefs.getString(LyricFxController.key),
      ).forScene(LyricVisual.topography)[LyricFx.intensity],
      1.45,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Windows lyric parameter controls use glass and save slider, reset and toggle values',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1266, 713);
      addTearDown(tester.view.reset);
      const scene = LyricVisual.emily;
      SharedPreferences.setMockInitialValues({
        LyricVisualController.preferenceKey: scene.id,
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          child: ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              audioHandlerProvider.overrideWithValue(_LyricPreviewAudio()),
              currentTrackProvider.overrideWithValue(testTracks.first),
              playbackStateProvider.overrideWith(
                (_) => Stream.value(PlaybackState()),
              ),
              positionProvider.overrideWith((_) => Stream.value(Duration.zero)),
              currentTimedLyricsProvider.overrideWith(
                (_) async => const LyricsDocument(lines: [], isSynced: false),
              ),
            ],
            child: const MaterialApp(home: Scaffold(body: LyricFxPanel())),
          ),
        ),
      );
      // Emily's preview animates continuously while the controls are visible.
      Future<void> paintControls() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      await paintControls();
      LyricFxValues saved() => LyricFxSettings.decode(
        prefs.getString(LyricFxController.key),
      ).forScene(scene);

      final intensity = find.byKey(const ValueKey('lyric-fx-intensity'));
      final slider = tester.widget<GlassSlider>(intensity);
      expect(
        find.descendant(
          of: intensity,
          matching: find.byType(easy.LiquidGlassSlider),
        ),
        findsOneWidget,
      );
      final defaultIntensity = saved()[LyricFx.intensity];
      slider.onChanged!(1.45);
      expect(saved()[LyricFx.intensity], defaultIntensity);
      slider.onChangeEnd!(1.45);
      await paintControls();
      expect(saved()[LyricFx.intensity], 1.45);

      final reset = find.byTooltip('恢复${LyricFx.intensity.label}');
      expect(
        find.ancestor(of: reset, matching: find.byType(DesktopGlass)),
        findsOneWidget,
      );
      final resetGroup = find.text('恢复默认').first;
      expect(
        find.ancestor(of: resetGroup, matching: find.byType(DesktopGlass)),
        findsOneWidget,
      );
      await tester.tap(reset);
      await paintControls();
      expect(saved()[LyricFx.intensity], defaultIntensity);

      final particles = find.byKey(
        const PageStorageKey('lyric-fx-group-particles'),
      );
      await tester.ensureVisible(particles);
      await tester.tap(particles);
      await paintControls();
      final edge = find.byKey(const ValueKey('lyric-fx-edge'));
      final bloom = find.byKey(const ValueKey('lyric-fx-bloom'));
      for (final toggle in [edge, bloom]) {
        expect(
          find.descendant(
            of: toggle,
            matching: find.byType(easy.LiquidGlassSwitch),
          ),
          findsOneWidget,
        );
      }
      await tester.ensureVisible(edge);
      final defaultEdge = saved().on(LyricFx.edge);
      await tester.tap(edge);
      await paintControls();
      expect(saved().on(LyricFx.edge), !defaultEdge);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}

class _LyricPreviewAudio extends Fake implements MestingAudioHandler {
  @override
  Duration get currentPosition => Duration.zero;
}
