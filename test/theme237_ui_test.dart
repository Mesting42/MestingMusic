import 'package:mesting_music/features/experience/presentation/player_glass_button.dart';
import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/features/experience/presentation/beta_music_shell.dart';
import 'package:mesting_music/features/experience/presentation/beta_now_playing_page.dart';
import 'package:mesting_music/features/experience/presentation/music_landing_page.dart';
import 'package:mesting_music/features/music_platform/presentation/beta_personal_profile.dart';
import 'package:mesting_music/features/music_platform/retained_kugou_scope.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/platform_catalog_providers.dart';
import 'package:mesting_music/features/music_platform/platform_explore_providers.dart';
import 'package:mesting_music/features/music_platform/platform_recommendation_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_page.dart';
import 'package:mesting_music/features/music_platform/netease/together/netease_together_controller.dart';
import 'package:mesting_music/features/history/listening_history_providers.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack.dart';
import 'package:mesting_music/features/themes/theme_pack/bikini_scene.dart';
import 'package:mesting_music/features/themes/theme_pack/bikini_heading.dart';
import 'package:mesting_music/features/themes/theme_pack/bikini_pose_mesh.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'support/personal_profile_fixture.dart';
import 'support/deterministic_audio_player.dart';
import 'support/release_145_qa.dart';
import 'support/pump_artwork_ready.dart';

const _track = Track(
  id: 'netease_17',
  platformSongId: '17',
  source: TrackSource.netease,
  title: '主题布局样本',
  artist: '本地合成数据',
  album: '界面回归',
  duration: Duration(minutes: 4),
  coverAsset: profileFixtureCover,
  audioAsset: '',
  lyricsAsset: '',
);

void main() {
  setUpAll(() async {
    await initialize145QA();
    if (capture145) {
      for (final family in [
        'Noto Sans SC',
        'Microsoft YaHei',
        'sans-serif',
        '.SF UI Text',
        '.SF UI Display',
        '.SF Pro Text',
        '.SF Pro Display',
      ]) {
        await (FontLoader(family)..addFont(
              File(
                'C:/Windows/Fonts/msyh.ttc',
              ).readAsBytes().then(ByteData.sublistView),
            ))
            .load();
      }
    }
  });
  for (final surface in [
    'discover',
    'player',
    'profile',
    'player-short-dark',
    'profile-large',
    'player-motion',
  ]) {
    testWidgets('production theme composition $surface', (tester) async {
      tester.view.physicalSize = surface == 'player-short-dark'
          ? const Size(320, 568)
          : const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 36, bottom: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 36, bottom: 24);
      addTearDown(tester.view.reset);
      final playbackEvents = StreamController<PlaybackState>.broadcast();
      addTearDown(playbackEvents.close);
      final dependencies = (await tester.runAsync(() async {
        final handler = MestingAudioHandler(
          tracks: [],
          player: DeterministicAudioPlayer(),
        );
        final fixture = await PersonalProfileFixture.create(
          audioHandler: handler,
          extraOverrides: [
            usesNeteaseProvider.overrideWithValue(true),
            savedKugouSessionProvider.overrideWith((ref) async => null),
            currentTrackProvider.overrideWithValue(_track),
            neteaseTogetherControllerProvider.overrideWith((ref) => null),
            currentMediaItemProvider.overrideWith(
              (ref) => Stream.value(
                const MediaItem(
                  id: 'netease_17',
                  title: '主题布局样本',
                  artist: '本地合成数据',
                ),
              ),
            ),
            playbackStateProvider.overrideWith((ref) async* {
              yield PlaybackState(processingState: AudioProcessingState.ready);
              yield* playbackEvents.stream;
            }),
            positionProvider.overrideWith(
              (ref) => Stream.value(const Duration(seconds: 86)),
            ),
            durationProvider.overrideWith(
              (ref) => Stream.value(_track.duration),
            ),
            platformDailyProvider.overrideWith((ref) async => [_track]),
            platformFmProvider.overrideWith((ref) async => [_track]),
            platformNewSongsProvider.overrideWith((ref) async => []),
            platformDiscoveryProvider.overrideWith((ref) async => []),
            platformFeaturedProvider.overrideWith((ref) async => []),
            platformExploreProvider.overrideWith((ref, kind) async => []),
            neteaseFeedPreviewProvider.overrideWith(
              (ref, feed) async => NeteaseBatch([
                if (feed == NeteaseFeed.recommended)
                  for (final id in [1, 2, 3])
                    NeteaseItem(
                      id: '$id',
                      name: '示例歌单 $id',
                      kind: NeteaseEntity.playlist,
                      cover: profileFixtureCover,
                    ),
              ]),
            ),
            recentPlaybackProvider.overrideWith((ref) => Stream.value([])),
          ],
        );
        await fixture.container
            .read(appThemePackProvider.notifier)
            .select(AppThemePack.bikiniBottom);
        return (handler, fixture);
      }))!;
      final (handler, fixture) = dependencies;
      final player = surface.startsWith('player');
      final profile = surface.startsWith('profile');
      final page = player
          ? const BetaNowPlayingPage()
          : BetaMusicShell(
              location: profile ? '/profile' : '/music/recommend',
              child: profile
                  ? const BetaPersonalProfile()
                  : const MusicLandingPage(),
            );
      final boundary = GlobalKey();
      final router = GoRouter(
        routes: [GoRoute(path: '/', builder: (_, _) => page)],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        router.dispose();
        await tester.runAsync(() async {
          await fixture.dispose();
          await handler.debugDispose();
        });
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fixture.container,
          child: MaterialApp.router(
            routerConfig: router,
            theme: applyAppThemePack(
              theme145(false),
              AppThemePack.bikiniBottom,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: surface != 'player-motion',
                textScaler: TextScaler.linear(
                  surface.endsWith('large') ? 1.6 : 1,
                ),
              ),
              child: RepaintBoundary(key: boundary, child: child!),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        final context = tester.element(find.byType(MaterialApp));
        for (final asset in [
          bikiniScenesAsset,
          bikiniCharactersAsset,
          bikiniShorePosesAsset,
          profileFixtureCover,
        ]) {
          await precacheImage(AssetImage(asset), context);
        }
      });
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await pumpArtworkReady(tester);
      await tester.runAsync(() async {
        final images = tester.widgetList<Image>(find.byType(Image)).toList();
        final context = tester.element(find.byType(MaterialApp));
        await Future.wait([
          for (final image in images) precacheImage(image.image, context),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 70));
      });
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
      if (player) {
        final buttons = tester
            .widgetList<PlayerGlassButton>(find.byType(PlayerGlassButton))
            .toList();
        final close = buttons
            .where((b) => b.key == const ValueKey('player-dismiss-glass'))
            .singleOrNull;
        if (close != null) {
          final more = buttons.where((b) => b.label == '更多操作').single;
          expect(
            more.foreground,
            close.foreground,
            reason: 'The two navigation glyphs share contrast.',
          );
        }
      }
      if (!player) {
        expect(find.byType(BikiniHeading), findsOneWidget);
      }
      if (profile) {
        expect(
          find.byWidgetPredicate(
            (w) => w is BikiniSceneView && w.layout == BikiniSceneLayout.footer,
          ),
          findsNothing,
        );
      }
      expect(find.byType(BikiniSceneHeader), findsNothing);
      if (surface == 'player-motion') {
        final shore = find.byWidgetPredicate(
          (w) => w is BikiniSceneView && w.layout == BikiniSceneLayout.shore,
        );
        playbackEvents.add(
          PlaybackState(
            playing: true,
            processingState: AudioProcessingState.ready,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(tester.widget<BikiniSceneView>(shore).playing, true);
        dynamic scene = tester.state(shore);
        expect(scene.strumming, true);
        playbackEvents.add(
          PlaybackState(
            playing: false,
            processingState: AudioProcessingState.ready,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(scene.strumming, false);
      }

      const output = String.fromEnvironment('MESTING_THEME_SCREENSHOTS');
      if (output.isNotEmpty) {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(output).create(recursive: true);
          await File(
            '$output/$surface.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
    });
  }
  testWidgets('export actual three page comparison', (tester) async {
    const output = String.fromEnvironment('MESTING_THEME_SCREENSHOTS');
    if (output.isEmpty) return;
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(const Color(0xFFECECE8), BlendMode.src);
      var x = 12.0;
      for (final surface in ['discover', 'player', 'profile']) {
        final codec = await ui.instantiateImageCodec(
          await File('$output/$surface.png').readAsBytes(),
        );
        final frame = await codec.getNextFrame();
        canvas.drawImageRect(
          frame.image,
          Rect.fromLTWH(
            0,
            0,
            frame.image.width.toDouble(),
            frame.image.height.toDouble(),
          ),
          Rect.fromLTWH(x, 12, 390, 844),
          Paint(),
        );
        x += 402;
        frame.image.dispose();
        codec.dispose();
      }
      final picture = recorder.endRecording();
      final composite = await picture.toImage(1218, 868);
      final bytes = await composite.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '$output/theme-three-pages.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      composite.dispose();
      picture.dispose();
    });
  });

  testWidgets('strumming pauses immediately and resumes only while visible', (
    tester,
  ) async {
    final playing = ValueNotifier(false);
    addTearDown(playing.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: playing,
          builder: (context, value, child) => SizedBox(
            width: 390,
            height: 100,
            child: BikiniSceneView(
              playing: value,
              scene: BikiniScene.player,
              layout: BikiniSceneLayout.shore,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    dynamic state = tester.state(find.byType(BikiniSceneView));
    expect(state.strumming, false);
    playing.value = true;
    await tester.pump();
    expect(state.strumming, true);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    playing.value = false;
    await tester.pump();
    final pausedAt = state.strumElapsed;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(state.strumElapsed, pausedAt);
    playing.value = true;
    await tester.pump();
    expect(state.strumming, true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(state.strumming, false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(state.strumming, true);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('record static eyes and playing hand frames', (tester) async {
    const output = String.fromEnvironment('MESTING_THEME_SCREENSHOTS');
    await tester.runAsync(() async {
      final data = await rootBundle.load(bikiniShorePosesAsset);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      for (final sample in [
        (name: 'poses-open', seconds: 0.0, strum: 0.0),
        (name: 'poses-strum', seconds: 0.0, strum: 1.0),
      ]) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(const Color(0xFFFFF4D9), BlendMode.src);
        for (var cell = 0; cell < 3; cell++) {
          paintBikiniPose(
            canvas,
            frame.image,
            cell,
            Rect.fromLTWH(cell * 240, 0, 240, 240),
            strum: sample.strum,
          );
        }
        final picture = recorder.endRecording();
        final image = await picture.toImage(720, 240);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (output.isNotEmpty) {
          await File(
            '$output/${sample.name}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
        }
        image.dispose();
        picture.dispose();
      }

      if (output.isNotEmpty) {
        for (var i = 0; i < 96; i++) {
          final seconds = i / 12;
          final paused = seconds >= 2.5 && seconds < 4;
          final handTime = seconds < 2.5
              ? seconds
              : seconds < 4
              ? 2.5
              : seconds - 1.5;
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          canvas.drawColor(const Color(0xFFFFF4D9), BlendMode.src);
          for (var cell = 0; cell < 3; cell++) {
            paintBikiniPose(
              canvas,
              frame.image,
              cell,
              Rect.fromLTWH(cell * 240, 0, 240, 240),
              strum: cell == 1 ? math.sin(handTime * math.pi * 4) : 0,
            );
          }
          final label = TextPainter(
            text: TextSpan(
              text: paused ? '暂停 · 拨弦停住' : '播放 · 海绵宝宝拨弦',
              style: const TextStyle(
                fontFamily: 'MestingQA',
                fontSize: 16,
                color: Color(0xFF302613),
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          label.paint(canvas, const Offset(250, 245));
          final picture = recorder.endRecording();
          final image = await picture.toImage(720, 280);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '$output/motion-${i.toString().padLeft(3, '0')}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
          picture.dispose();
        }
      }
      frame.image.dispose();
      codec.dispose();
    });
  });
}
