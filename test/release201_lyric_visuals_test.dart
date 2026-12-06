import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/audio/music_rhythm.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/experience/presentation/fullscreen_lyrics_stage.dart';
import 'package:mesting_music/features/experience/presentation/immersive_lyrics.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';
import 'package:mesting_music/features/lyrics/lyric_timing.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_glyph_transition.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_stage_font.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_stage_points.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_visual_layer.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_visual_painter.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_visual_preferences.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_whale_stage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_tracks.dart';

const _soft = MusicRhythmFrame(
  available: true,
  bands: [.03, .05, .1, .1, .2, .1, .07, .05, .09, .04, .08, .12],
);
const _beat = MusicRhythmFrame(
  available: true,
  level: .84,
  pulse: .92,
  bands: [.91, .8, .86, .4, .6, .5, .3, .6, .4, .72, .65, .74],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(LiquidGlassWidgets.initialize);

  test('fullscreen typography and effect persist independently', () async {
    SharedPreferences.setMockInitialValues({
      LyricVisualController.preferenceKey: 17,
      'lyric_visual_player': 'requiem',
    });
    final preferences = await SharedPreferences.getInstance();
    ProviderContainer open() => ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
    final before = open();
    expect(before.read(lyricVisualProvider), LyricVisual.emily);
    expect(before.read(lyricStageFontProvider), LyricStageFont.sans);
    await Future.wait([
      before.read(lyricVisualProvider.notifier).select(LyricVisual.topography),
      before
          .read(lyricStageFontProvider.notifier)
          .select(LyricStageFont.stoneSong),
      before.read(lyricVisualProvider.notifier).select(LyricVisual.bloom),
    ]);
    before.dispose();
    final after = open();
    addTearDown(after.dispose);
    expect(after.read(lyricVisualProvider), LyricVisual.bloom);
    expect(after.read(lyricStageFontProvider), LyricStageFont.stoneSong);
    expect(
      LyricVisual.values.map((preset) => preset.id).toSet(),
      hasLength(15),
    );
    expect(
      LyricStageFont.values.map((preset) => preset.id).toSet(),
      hasLength(13),
    );
  });

  test(
    'the original thirteen render uniquely and twelve respond to audio input',
    () async {
      final bytes = await rootBundle.load(
        'assets/images/theme_playlists/shinchan/cover-01.jpg',
      );
      final labelPath = File('assets/lyric_stage/NotoSerifSC.ttf');
      if (await labelPath.exists()) {
        await ui.loadFontFromList(
          await labelPath.readAsBytes(),
          fontFamily: 'PreviewLabels',
        );
      }
      final codec = await ui.instantiateImageCodec(
        bytes.buffer.asUint8List(),
        targetWidth: 192,
        targetHeight: 192,
      );
      final art = (await codec.getNextFrame()).image;
      final skull = LyricSkullCloud(
        await rootBundle.load('assets/lyric_stage/skull-decimation-points.bin'),
      );
      expect(skull.points.length ~/ 5, 52416);
      final pose = ValueNotifier<Offset>(Offset.zero);
      addTearDown(pose.dispose);
      final clock = ValueNotifier<double>(1.65);
      addTearDown(() {
        art.dispose();
        codec.dispose();
        clock.dispose();
      });
      const size = Size(208, 144);

      final collage = ui.PictureRecorder();
      final grid = Canvas(collage);
      grid.drawColor(const Color(0xff13151f), BlendMode.src);
      final hashes = <int>{};
      for (final visual in LyricVisual.values) {
        // Native animals have separate stage renderers and orbit tests.
        if (visual == LyricVisual.blueWhale ||
            visual == LyricVisual.iridescentPhoenix) {
          continue;
        }
        LyricVisualPainter painter(MusicRhythmFrame frame) =>
            LyricVisualPainter(
              visual: visual,
              rhythm: frame,
              clock: clock,
              economical: true,
              artwork: art,
              skull: skull,
              orbit: pose,
            );

        Future<int> render(MusicRhythmFrame frame) async {
          final recorder = ui.PictureRecorder();
          painter(frame).paint(Canvas(recorder), size);
          final picture = recorder.endRecording();
          final image = await picture.toImage(
            size.width.toInt(),
            size.height.toInt(),
          );
          final pixels = (await image.toByteData())!.buffer.asUint8List();
          final fingerprint = Object.hashAll(pixels);
          picture.dispose();
          image.dispose();
          return fingerprint;
        }

        pose.value = Offset.zero;
        final ambient = await render(_soft);
        final loud = await render(_beat);
        pose.value = const Offset(.82, -.24);
        final oblique = await render(_beat);
        expect(
          oblique == loud,
          visual == LyricVisual.none,
          reason: 'camera movement',
        );
        pose.value = Offset.zero;
        expect(hashes.add(loud), isTrue, reason: 'distinct ${visual.label}');
        expect(
          loud == ambient,
          visual == LyricVisual.none,
          reason: visual.label,
        );

        grid.save();
        grid.translate(
          (visual.index % 3) * 224 + 8,
          (visual.index ~/ 3) * 175 + 8,
        );
        painter(_beat).paint(grid, size);
        final title = TextPainter(
          text: TextSpan(
            text: visual.label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontFamily: 'PreviewLabels',
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        title.paint(grid, const Offset(4, 147));
        title.dispose();
        grid.restore();
      }

      final path = Platform.environment['MESTING_LYRIC_VISUAL_GRID'];
      final sheet = collage.endRecording();
      if (path != null) {
        final image = await sheet.toImage(672, 875);
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File(path).writeAsBytes(png.buffer.asUint8List());
        image.dispose();
      }
      sheet.dispose();
    },
  );

  testWidgets(
    'regular has no visual layer, fullscreen stages lyrics and both settings',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'lyric_visual_player': 'requiem',
      });
      final preferences = await SharedPreferences.getInstance();
      final sampler = MusicRhythmSampler((_) async => const {});
      addTearDown(sampler.dispose);
      final positions = StreamController<Duration>();
      addTearDown(positions.close);
      final pendingLyrics = Completer<LyricsDocument>();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(600, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          child: ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(preferences),
              currentTrackProvider.overrideWithValue(testTracks.first),
              playbackStateProvider.overrideWith(
                (_) => Stream.value(PlaybackState()),
              ),
              musicRhythmSamplerProvider.overrideWithValue(sampler),
              positionProvider.overrideWith((_) => positions.stream),
              currentTimedLyricsProvider.overrideWith(
                (_) => pendingLyrics.future,
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      TextButton(
                        onPressed: () => openFullscreenLyricsRoute(context),
                        child: const Text('Open full screen'),
                      ),
                      const Expanded(
                        child: ImmersiveLyrics(referenceDesign: true),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      positions.add(Duration.zero);
      await tester.pumpAndSettle();
      final lyricsState = tester.state(find.byType(ImmersiveLyrics));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ImmersiveLyrics)),
      );
      expect(find.byType(LyricVisualLayer), findsNothing);
      expect(find.byTooltip('歌词特效'), findsNothing);
      expect(container.read(lyricVisualProvider), LyricVisual.emily);
      await tester.tap(find.text('Open full screen'));
      await tester.pump();
      final fullscreen = find.byType(FullscreenLyricsStage);
      expect(fullscreen, findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('fullscreen-lyric-stage'))),
        const Rect.fromLTWH(0, 0, 600, 800),
      );
      await tester.pump(const Duration(milliseconds: 48));
      expect(find.byType(LyricVisualLayer), findsNothing);
      expect(find.byTooltip('退出全屏歌词'), findsOneWidget);
      expect(
        find.descendant(of: fullscreen, matching: find.text('正在寻找歌词…')),
        findsNothing,
      );
      expect(find.byType(LyricGlyphTransition), findsNothing);

      pendingLyrics.complete(
        const LyricsDocument(
          isSynced: true,
          lines: [
            LyricsLine(time: Duration.zero, text: 'First lyric'),
            LyricsLine(time: Duration(seconds: 3), text: 'Second lyric'),
          ],
        ),
      );
      await tester.pump();
      final glyph = find.byType(LyricGlyphTransition);
      expect(glyph, findsNothing);
      tester.view.physicalSize = const Size(900, 360);
      await tester.pump();
      expect(find.byType(LyricVisualLayer), findsNothing);
      expect(tester.widget<LyricGlyphTransition>(glyph).animate, isFalse);
      expect(
        find.descendant(of: fullscreen, matching: find.text('First lyric')),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(find.byType(LyricVisualLayer), findsOneWidget);
      expect(tester.widget<LyricGlyphTransition>(glyph).animate, isTrue);

      // The landscape scene retains its timeline across a window resize.
      tester.view.physicalSize = const Size(920, 380);
      positions.add(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Second lyric'), findsOneWidget);
      expect(find.text('First lyric'), findsOneWidget);
      expect(
        tester.getCenter(find.text('First lyric')).dy,
        lessThan(tester.getCenter(find.text('Second lyric')).dy),
      );
      final orbit = find.byKey(const ValueKey('fullscreen-lyric-orbit'));
      final stage = find.byType(LyricVisualLayer);
      final angles = tester.widget<LyricVisualLayer>(stage).orbit!;
      final drag = await tester.startGesture(tester.getCenter(orbit));
      await drag.moveBy(const Offset(150, 22));
      await tester.pump();
      expect(angles.value.dx, greaterThan(.2));
      expect(find.text('Second lyric'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();

      Future<void> showOptions() async {
        await tester.tap(find.byTooltip('更多操作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('歌词特效'));
        await tester.pumpAndSettle();
      }

      await showOptions();
      final bloom = find.byKey(const ValueKey('lyric-visual-bloom'));
      await tester.scrollUntilVisible(
        bloom,
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(bloom);
      await tester.pumpAndSettle();
      await tester.tap(bloom);
      await tester.pumpAndSettle();
      expect(find.text('Second lyric'), findsOneWidget);
      expect(container.read(lyricVisualProvider), LyricVisual.bloom);

      await showOptions();
      final whale = find.byKey(const ValueKey('lyric-visual-blue-whale'));
      await tester.scrollUntilVisible(
        whale,
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(whale);
      await tester.pumpAndSettle();
      await tester.tap(whale);
      await tester.pumpAndSettle();
      expect(container.read(lyricVisualProvider), LyricVisual.blueWhale);
      expect(find.byType(LyricWhaleStage), findsOneWidget);
      expect(find.text('Second lyric'), findsOneWidget);

      final currentLyric = find.text('Second lyric');
      final viewport = find.byKey(const ValueKey('fullscreen-lyric-stage'));
      expect(
        tester.getCenter(currentLyric).dy,
        closeTo(tester.getCenter(viewport).dy, 12),
      );
      final whaleStage = tester.widget<LyricWhaleStage>(
        find.byType(LyricWhaleStage),
      );
      final whaleOrbit = whaleStage.orbit!;
      expect(
        tester.widget<LyricGlyphTransition>(glyph).cameraPose,
        same(whaleOrbit),
      );
      final whaleDrag = await tester.startGesture(
        tester.getCenter(orbit),
        kind: ui.PointerDeviceKind.mouse,
      );
      await whaleDrag.moveBy(const Offset(102, -26));
      await tester.pump();
      expect(whaleOrbit.value.dx, greaterThan(.2));
      await whaleDrag.up();
      await tester.pumpAndSettle();
      expect(whaleOrbit.value.distance, lessThan(.015));

      await showOptions();
      await tester.tap(find.text('字体'));
      await tester.pumpAndSettle();
      final song = find.byKey(const ValueKey('lyric-font-song'));
      await tester.ensureVisible(song);
      await tester.pumpAndSettle();
      await tester.tap(song);
      await tester.pumpAndSettle();
      expect(container.read(lyricStageFontProvider), LyricStageFont.song);
      expect(
        tester.widget<Text>(find.text('Second lyric')).style!.fontFamily,
        'StageSerif',
      );
      await tester.tap(find.byTooltip('退出全屏歌词'));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(ImmersiveLyrics)), same(lyricsState));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'animation follows playback and stops when covered or motion is reduced',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        LyricVisualController.preferenceKey: LyricVisual.rain.id,
      });
      final preferences = await SharedPreferences.getInstance();
      final playback = StreamController<PlaybackState>();
      addTearDown(playback.close);
      var polls = 0;
      var stops = 0;
      final sampler = MusicRhythmSampler((enabled) async {
        if (!enabled) {
          stops++;
          return const {};
        }
        return {
          'available': true,
          'rms': .23,
          'peak': .6,
          'bands': [.6, .4, .1, .09, .7, .2, .4, .3, .8, .2, .02, .5],
          'frameId': ++polls,
        };
      });
      addTearDown(sampler.dispose);

      final hidden = ValueNotifier<bool>(false);
      final reduced = ValueNotifier<bool>(false);
      addTearDown(hidden.dispose);
      addTearDown(reduced.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            playbackStateProvider.overrideWith((_) => playback.stream),
            musicRhythmSamplerProvider.overrideWithValue(sampler),
          ],
          child: MaterialApp(
            home: ValueListenableBuilder(
              valueListenable: reduced,
              builder: (context, disableAnimations, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: disableAnimations),
                child: child!,
              ),
              child: ValueListenableBuilder(
                valueListenable: hidden,
                builder: (_, covered, child) =>
                    TickerMode(enabled: !covered, child: child!),
                child: Scaffold(
                  body: LyricVisualLayer(track: testTracks.first),
                ),
              ),
            ),
          ),
        ),
      );

      double frameTime() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget) => widget.painter)
          .whereType<LyricVisualPainter>()
          .single
          .clock
          .value;
      Future<void> tick() async {
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 55));
        }
      }

      final playing = PlaybackState(
        playing: true,
        processingState: AudioProcessingState.ready,
      );
      playback.add(playing);
      await tick();
      expect(frameTime(), greaterThan(0));

      playback.add(playing.copyWith(playing: false));
      await tick();
      final paused = frameTime();
      final pausedPolls = polls;
      await tick();
      expect(frameTime(), paused);
      expect(polls, pausedPolls);
      expect(stops, greaterThan(0));

      playback.add(playing);
      await tick();
      expect(frameTime(), greaterThan(paused));
      hidden.value = true;
      await tick();
      final covered = frameTime();
      final coveredPolls = polls;
      await tick();
      expect(frameTime(), covered);
      expect(polls, coveredPolls);

      hidden.value = false;
      reduced.value = true;
      await tick();
      expect(frameTime(), covered);
      expect(polls, coveredPolls);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('the whale samples music only while visible and playing', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      LyricVisualController.preferenceKey: LyricVisual.blueWhale.id,
    });
    final prefs = await SharedPreferences.getInstance();
    final playback = StreamController<PlaybackState>();
    addTearDown(playback.close);

    var polls = 0;
    final meter = MusicRhythmSampler(
      (enabled) async => enabled
          ? {
              'available': true,
              'rms': .35,
              'bands': [.8, .6, .42],
              'frameId': ++polls,
            }
          : const {},
    );
    addTearDown(meter.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playbackStateProvider.overrideWith((_) => playback.stream),
          musicRhythmSamplerProvider.overrideWithValue(meter),
        ],
        child: MaterialApp(
          home: Scaffold(body: LyricVisualLayer(track: testTracks.first)),
        ),
      ),
    );
    final stage = find.byType(LyricWhaleStage);
    final renderer = tester.state(stage);
    expect(polls, 0);

    Future<void> tick() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 55));
      }
    }

    final playing = PlaybackState(
      playing: true,
      processingState: AudioProcessingState.ready,
    );
    playback.add(playing);
    await tick();
    expect(polls, greaterThan(0));
    expect(meter.value.available, isTrue);
    expect(tester.state(stage), same(renderer));

    playback.add(playing.copyWith(playing: false));
    await tick();
    final pausedPolls = polls;
    await tick();
    expect(polls, pausedPolls);
    expect(tester.state(stage), same(renderer));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
