import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:mesting_music/features/experience/presentation/fullscreen_lyrics_stage.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_visual_layer.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_stage_content.dart';
import 'package:flutter/services.dart';
import 'package:mesting_music/features/experience/presentation/player_compact_menu.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/music_rhythm.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/core/platform/lyrics_overlay_bridge.dart';
import 'package:mesting_music/features/auth/account_capabilities.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';
import 'package:mesting_music/features/lyrics/lyrics_providers.dart';
import 'package:mesting_music/features/experience/presentation/beta_now_playing_page.dart';
import 'package:mesting_music/features/experience/presentation/immersive_lyrics.dart';
import 'package:mesting_music/features/experience/presentation/player_glass_button.dart';
import 'package:mesting_music/features/experience/presentation/player_fullscreen_backdrop.dart';
import 'package:mesting_music/features/experience/presentation/player_album_backdrop.dart';
import 'package:mesting_music/features/music_platform/data/linked_music_recordings.dart';
import 'package:mesting_music/features/music_platform/linked_music_providers.dart';
import 'package:mesting_music/features/player/player_fullscreen_cover.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_quality_button.dart';
import 'package:mesting_music/features/player/presentation/now_playing_page.dart';
import 'package:mesting_music/features/player/presentation/player_visual_stages.dart';
import 'package:mesting_music/features/themes/app_theme.dart';
import 'package:mesting_music/features/themes/mesting_palette.dart';
import 'package:mesting_music/features/themes/music_theme_preset.dart';
import 'package:mesting_music/features/themes/theme_controller.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/deterministic_audio_player.dart';
import 'support/ui_fix_capture.dart';

class _HiddenLyricsOverlayController extends LyricsOverlayController {
  @override
  LyricsOverlaySettings build() => const LyricsOverlaySettings();
}

class _TestAudioHandler extends MestingAudioHandler {
  _TestAudioHandler({
    required bool deterministic,
    List<Track> pendingTracks = const [],
  }) : super(
         tracks: [_track, ...pendingTracks],
         player: deterministic ? DeterministicAudioPlayer() : null,
       );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeUiFixCapture);

  testWidgets('quality waveform ticks without PCM and settles on pause', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final playback = StreamController<PlaybackState>.broadcast();
    var pcmCalls = 0;
    final meter = MusicRhythmSampler((_) async {
      pcmCalls++;
      return {};
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          currentTrackProvider.overrideWithValue(_track),
          playbackStateProvider.overrideWith((_) => playback.stream),
          platformAccountProvider.overrideWithBuild((_, _) => null),
          musicRhythmSamplerProvider.overrideWithValue(meter),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(child: PlatformQualityButton(badge: true)),
          ),
        ),
      ),
    );
    final glyph = find.byKey(const ValueKey('player-quality-waveform'));
    final paint = find.descendant(
      of: glyph,
      matching: find.byType(CustomPaint),
    );
    await tester.pumpAndSettle();
    final rest = tester.widget<CustomPaint>(paint).painter!;
    playback.add(
      PlaybackState(playing: true, processingState: AudioProcessingState.ready),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();
    expect(tester.widget<CustomPaint>(paint).painter, isNot(same(rest)));
    expect(tester.binding.hasScheduledFrame, isTrue);
    expect(pcmCalls, 0);
    playback.add(
      PlaybackState(
        playing: false,
        processingState: AudioProcessingState.ready,
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.getSize(glyph), const Size.square(14));
    expect(
      tester.widget<CustomPaint>(paint).painter!.shouldRepaint(rest),
      isFalse,
    );
    expect(pcmCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    unawaited(playback.close());
    meter.dispose();
  });

  testWidgets(
    'Beta landscape prioritizes large artwork and lyrics, with controls on demand',
    (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _pumpLyricsPlayer(
        tester,
        musicThemePresetById('classic-dark'),
        showLyricsInitially: false,
        useBetaPlayer: true,
        leftSafeInset: 46,
        rightSafeInset: 10,
      );
      final cover = find.byKey(const ValueKey('landscape-player-artwork'));
      final lyrics = find.byType(ImmersiveLyrics);
      final queue = find.byKey(const ValueKey('player-queue-panel'));
      expect(cover, findsOneWidget);
      expect(lyrics, findsOneWidget);
      expect(tester.getCenter(cover).dx, lessThan(tester.getCenter(lyrics).dx));
      final seek = find.byKey(const ValueKey('playback-seek-slider'));
      expect(tester.getSize(cover).width, greaterThan(290));
      expect(seek, findsNothing);
      final handle = find.byKey(const ValueKey('landscape-player-handle'));
      expect(tester.getCenter(handle).dx, closeTo(422, .01));
      final title = find.text(_track.title);
      final artist = find.text(_track.artist);
      expect(tester.getTopLeft(title).dx, tester.getTopLeft(artist).dx);
      expect(tester.widget<Text>(artist).style?.color?.a, closeTo(.68, .01));
      final full = find.byTooltip('全屏歌词');
      final favorite = find.byTooltip('收藏歌曲');
      final more = find.byTooltip('更多操作');
      expect(tester.getRect(favorite).left - tester.getRect(full).right, 8);
      expect(tester.getRect(more).left - tester.getRect(favorite).right, 8);
      expect(find.byIcon(CupertinoIcons.heart), findsOneWidget);
      final glass = tester.widgetList<PlayerGlassButton>(
        find.byType(PlayerGlassButton),
      );
      expect(glass.length, 3);
      expect(
        glass.every(
          (button) =>
              button.menuMaterial &&
              button.glassTint == PlayerGlassButton.landscapeGlassTint,
        ),
        isTrue,
      );
      await captureUiFix(tester, 'landscape-lyrics-default');
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      final menuScroll = find
          .descendant(
            of: find.byType(CompactPlayerMenuContent),
            matching: find.byType(Scrollable),
          )
          .first;
      final appearance = find.text('歌词与外观').hitTestable();
      await tester.scrollUntilVisible(appearance, 90, scrollable: menuScroll);
      await tester.tap(appearance);
      await tester.pumpAndSettle();
      await tester.tap(find.text('播放控制').hitTestable());
      await tester.pumpAndSettle();
      expect(seek.hitTestable(), findsOneWidget);
      expect(cover, findsOneWidget);
      await captureUiFix(tester, 'landscape-playback-controls');
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('待播').hitTestable());
      await tester.pumpAndSettle();
      expect(queue, findsOneWidget);
      expect(seek, findsOneWidget);
      expect(cover, findsNothing);
      await tester.tap(find.byTooltip('全屏歌词'));
      await tester.pumpAndSettle();
      expect(cover, findsNothing);
      await tester.tap(find.byTooltip('退出全屏歌词'));
      await tester.pumpAndSettle();
      expect(queue, findsOneWidget);
      await tester.tap(find.byTooltip('更多操作').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('歌词').hitTestable());
      await tester.pumpAndSettle();
      expect(queue, findsNothing);
      expect(lyrics, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('full-screen cover and landscape comments are opt-in views', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final orientations = <List<Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientations.add(List<Object?>.of(call.arguments as List));
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    var track = _track;
    await _pumpLyricsPlayer(
      tester,
      musicThemePresetById('classic-dark'),
      showLyricsInitially: false,
      useBetaPlayer: true,
      platformFeatures: true,
      trackOverride: () => track,
      pendingTracks: [
        for (var index = 1; index <= 6; index++)
          Track(
            id: 'pending-track-$index',
            title: '待播样本 $index',
            artist: _track.artist,
            album: _track.album,
            duration: _track.duration,
            audioAsset: _track.audioAsset,
            coverAsset: _track.coverAsset,
            lyricsAsset: '',
          ),
      ],
    );

    final grip = find.byKey(const ValueKey('landscape-player-handle'));
    final anchorScrim = find.byKey(const ValueKey('beta-popover-scrim'));
    final cover = find.byKey(const ValueKey('landscape-player-artwork'));
    final backdrop = find.byType(PlayerFullscreenBackdrop);
    final comments = find.byKey(const ValueKey('landscape-player-comments'));
    final seek = find.byKey(const ValueKey('playback-seek-slider'));

    Future<void> choose(String label, {bool appearance = false}) async {
      final trigger = find.byTooltip('更多操作').hitTestable();
      expect(trigger, findsOneWidget);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      if (tester.view.physicalSize.width > tester.view.physicalSize.height) {
        expect(anchorScrim, findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
        final grid = find.byKey(const ValueKey('compact-player-menu-grid'));
        expect(grid, findsOneWidget);
        final rows = tester.widget<Column>(grid).children.cast<Row>();
        expect(rows, hasLength(3));
        for (final row in rows) {
          expect(row.children, hasLength(3));
          expect(
            row.children.cast<Expanded>().map((slot) => slot.child),
            everyElement(isNot(isA<SizedBox>())),
          );
        }
      }
      if (label == '待播' &&
          find
              .byKey(const ValueKey('player-inline-queue'))
              .evaluate()
              .isEmpty) {
        final ninth = find.byKey(
          const ValueKey('player-menu-shortcut-lyric-timing'),
        );
        expect(ninth.hitTestable(), findsOneWidget);
        await captureUiFix(tester, 'landscape-player-menu-3x3');
      }
      if (appearance) {
        await tester.scrollUntilVisible(
          find.text('歌词与外观').hitTestable(),
          90,
          scrollable: find
              .descendant(
                of: find.byType(CompactPlayerMenuContent),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.tap(find.text('歌词与外观').hitTestable());
        await tester.pumpAndSettle();
      }
      final item = find.text(label).hitTestable();
      expect(item, findsOneWidget);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    expect(cover, findsOneWidget);
    expect(backdrop, findsNothing);
    await choose('待播');
    final list = find.byKey(const ValueKey('player-inline-queue'));
    expect(list, findsOneWidget);
    final toolbar = find.byKey(const ValueKey('landscape-list-toolbar'));
    final transport = find.byKey(const ValueKey('landscape-comment-transport'));
    expect(
      tester
          .widgetList<PlayerGlassButton>(
            find.descendant(
              of: toolbar,
              matching: find.byType(PlayerGlassButton),
            ),
          )
          .where((button) => button.compactDisc),
      hasLength(2),
    );
    expect(cover, findsNothing);
    expect(grip, findsNothing);
    expect(tester.getSize(seek).width, greaterThan(140));
    expect(
      tester.getBottomLeft(seek).dy,
      lessThanOrEqualTo(tester.getTopLeft(transport).dy),
    );
    await captureUiFix(tester, 'landscape-wide-queue');

    expect(
      tester.getCenter(find.text('编辑')).dx,
      lessThan(tester.getTopLeft(list).dx),
    );
    for (var index = 1; index <= 4; index++) {
      expect(find.text('待播样本 $index').hitTestable(), findsOneWidget);
    }
    expect(
      find.byKey(const ValueKey('queue-drag-pending-track-1')).hitTestable(),
      findsOneWidget,
    );
    await choose('全屏封面', appearance: true);
    await choose('评论');
    expect(comments, findsOneWidget);
    expect(find.text('当前音源未提供可核对的评论区'), findsOneWidget);
    expect(tester.getCenter(cover).dx, lessThan(tester.getCenter(comments).dx));
    expect(tester.getSize(cover).width, greaterThan(200));
    expect(grip, findsNothing);
    expect(seek, findsNothing);
    expect(transport, findsNothing);
    final commentsMenu = find.byTooltip('更多操作').hitTestable();
    expect(commentsMenu, findsOneWidget);
    expect(
      tester.getCenter(commentsMenu).dx,
      greaterThan(tester.getCenter(comments).dx),
    );
    expect(find.byType(PlayerAlbumBackdrop), findsOneWidget);
    expect(find.byTooltip('显示评论'), findsNothing);
    expect(find.byTooltip('全屏歌词'), findsNothing);
    expect(find.byTooltip('收藏歌曲'), findsNothing);
    expect(backdrop, findsNothing);
    expect(cover, findsOneWidget);
    expect(comments, findsOneWidget);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool(PlayerFullscreenCover.preferenceKey), isTrue);
    await captureUiFix(tester, 'landscape-theme-comments');

    await choose('歌词');
    expect(comments, findsNothing);
    expect(backdrop, findsOneWidget);
    for (
      var attempt = 0;
      attempt < 60 && cover.evaluate().isNotEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(cover, findsNothing);
    expect(grip, findsNothing);
    final landscapeArtwork = find.byKey(const ValueKey('fullscreen-artwork'));
    final landscapeWash = find.descendant(
      of: backdrop,
      matching: find.byType(PlayerArtworkWash),
    );
    expect(landscapeArtwork, findsOneWidget);
    expect(landscapeWash, findsOneWidget);
    final frame = tester.getRect(backdrop);
    final artworkRect = tester.getRect(landscapeArtwork);
    final bitmap = tester.widget<RawImage>(landscapeArtwork).image!;
    expect(tester.widget<RawImage>(landscapeArtwork).fit, BoxFit.contain);
    expect(
      artworkRect.size.aspectRatio,
      closeTo(bitmap.width / bitmap.height, .01),
    );
    expect(artworkRect.center, frame.center);
    expect(artworkRect.width, lessThan(frame.width));
    expect(artworkRect.height, closeTo(frame.height, 1));
    await captureUiFix(tester, 'landscape-full-artwork');
    await choose('待播');
    expect(cover, findsNothing);
    expect(grip, findsNothing);
    expect(backdrop, findsOneWidget);
    expect(landscapeArtwork, findsOneWidget);
    await choose('评论');
    expect(cover, findsOneWidget);
    expect(backdrop, findsNothing);

    final scope = ProviderScope.containerOf(
      tester.element(find.byType(BetaNowPlayingPage)),
      listen: false,
    );
    track = const Track(
      id: 'coverless-track',
      title: '无封面歌曲',
      artist: '',
      album: '',
      duration: Duration.zero,
      audioAsset: '',
      coverAsset: '',
      lyricsAsset: '',
    );
    scope.invalidate(currentTrackProvider);
    await tester.pumpAndSettle();
    expect(cover, findsOneWidget);
    expect(comments, findsOneWidget);
    track = _track;
    scope.invalidate(currentTrackProvider);
    await tester.pump();

    await choose('歌词');
    await choose('全屏封面', appearance: true);
    expect(preferences.getBool(PlayerFullscreenCover.preferenceKey), isFalse);
    expect(backdrop, findsNothing);
    expect(cover, findsOneWidget);
    await choose('歌词');
    expect(comments, findsNothing);
    expect(find.byType(ImmersiveLyrics), findsOneWidget);
    await tester.dragFrom(const Offset(4, 195), const Offset(186, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(orientations.last, ['DeviceOrientation.portraitUp']);
    expect(find.byType(BetaNowPlayingPage), findsOneWidget);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(cover, findsNothing);
    expect(backdrop, findsNothing);
    await choose('全屏封面', appearance: true);
    expect(backdrop, findsOneWidget);
    final backdropElement = tester.element(backdrop);
    final artwork = find.byKey(const ValueKey('fullscreen-artwork'));
    final wash = find.descendant(
      of: backdrop,
      matching: find.byType(PlayerArtworkWash),
    );
    for (
      var attempt = 0;
      attempt < 60 && artwork.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    final image = tester.widget<RawImage>(artwork).image!;
    final rect = tester.getRect(artwork);
    expect(rect.width, 390);
    expect(rect.height, closeTo(390 * image.height / image.width, .1));
    expect(rect.center, const Offset(195, 422));
    expect(tester.widget<RawImage>(artwork).fit, BoxFit.contain);
    expect(tester.widget<PlayerArtworkWash>(wash).source, same(image));
    for (var turn = 0; turn < 3; turn++) {
      await tester.tap(find.byTooltip('显示或隐藏歌词'));
      await tester.pump();
      expect(tester.element(backdrop), same(backdropElement));
      expect(tester.getRect(artwork), rect);
      await tester.pumpAndSettle();
      expect(tester.element(backdrop), same(backdropElement));
      expect(tester.getRect(artwork), rect);
    }
    expect(find.byType(ImmersiveLyrics), findsOneWidget);
    await captureUiFix(tester, 'portrait-fullscreen-cover');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'player menu starts both orientation transitions before display resize',
    (tester) async {
      final orientations = <List<Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            orientations.add(List<Object?>.of(call.arguments as List));
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _pumpLyricsPlayer(
        tester,
        musicThemePresetById('classic-dark'),
        showLyricsInitially: false,
        useBetaPlayer: true,
      );
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('歌词特效'), findsOneWidget);
      expect(find.text('本地均衡器'), findsNothing);
      expect(find.text('均衡器'), findsNothing);
      final canvas = find.byKey(const ValueKey('player-orientation-content'));
      final flight = find.byKey(const ValueKey('player-orientation-artwork'));
      final landscape = find.byKey(const ValueKey('landscape-player-split'));
      await tester.tap(find.text('横屏播放器'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(orientations.single, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      expect(flight, findsOneWidget);
      expect(landscape, findsNothing);
      expect(tester.widget(canvas), isA<KeyedSubtree>());
      expect(
        tester
            .widget<Opacity>(
              find.descendant(of: flight, matching: find.byType(Opacity)).first,
            )
            .opacity,
        lessThan(1),
      );
      tester.view.physicalSize = const Size(844, 390);
      await tester.pump();
      expect(landscape, findsOneWidget);
      expect(flight, findsOneWidget);
      await tester.pumpAndSettle();
      expect(flight, findsNothing);
      expect(tester.widget(canvas), isA<KeyedSubtree>());

      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('歌词特效'), findsOneWidget);
      expect(find.text('本地均衡器'), findsNothing);
      await tester.tap(find.text('歌词特效'));
      await tester.pumpAndSettle();
      expect(find.text('字体'), findsOneWidget);
      expect(find.text('场景'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('返回竖屏'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(orientations.last, ['DeviceOrientation.portraitUp']);
      expect(flight, findsOneWidget);
      expect(landscape, findsOneWidget);
      expect(tester.widget(canvas), isA<KeyedSubtree>());
      expect(
        tester
            .widget<Opacity>(
              find.descendant(of: flight, matching: find.byType(Opacity)).first,
            )
            .opacity,
        lessThan(1),
      );
      tester.view.physicalSize = const Size(390, 844);
      await tester.pump();
      expect(landscape, findsNothing);
      expect(flight, findsOneWidget);
      await tester.pumpAndSettle();
      expect(flight, findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      final beforeFullscreen = orientations.length;
      await tester.tap(find.text('全屏歌词'));
      await tester.pump();
      final stage = find.byType(FullscreenLyricsStage);
      expect(stage, findsOneWidget);
      final stageMotion = find
          .ancestor(of: stage, matching: find.byType(SlideTransition))
          .first;
      double stageOffset() =>
          tester.widget<SlideTransition>(stageMotion).position.value.dy;
      expect(stageOffset(), 0);
      expect(
        tester.getRect(find.byKey(const ValueKey('fullscreen-lyric-stage'))),
        const Rect.fromLTWH(0, 0, 390, 844),
      );
      expect(canvas, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(orientations, hasLength(beforeFullscreen + 1));
      expect(orientations.last, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      expect(stageOffset(), 0);
      expect(find.byType(LyricStageBackdrop), findsNothing);
      expect(find.byKey(const ValueKey('apple-player-controls')), findsWidgets);
      expect(find.byType(LyricStageContent), findsNothing);
      await tester.pump(const Duration(milliseconds: 360));
      expect(stageOffset(), 0);
      expect(canvas, findsOneWidget);
      expect(find.byType(LyricStageContent), findsNothing);

      tester.view.physicalSize = const Size(844, 390);
      await tester.pump();
      expect(find.byType(LyricStageContent), findsOneWidget);
      expect(find.byType(LyricVisualLayer), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byType(LyricVisualLayer), findsOneWidget);
      final beforeFullscreenExit = orientations.length;
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(stageOffset(), 0);
      expect(find.byType(LyricStageBackdrop), findsOneWidget);
      expect(find.byType(LyricStageContent), findsNothing);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(orientations, hasLength(beforeFullscreenExit + 1));
      expect(orientations.last, ['DeviceOrientation.portraitUp']);
      expect(stage, findsOneWidget);
      expect(landscape, findsNothing);

      tester.view.physicalSize = const Size(390, 844);
      await tester.pump();
      expect(stage, findsOneWidget);
      await tester.pumpAndSettle();
      expect(stage, findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(orientations.last, isEmpty);
    },
  );

  testWidgets('fullscreen menu returns to the selected player direction', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _pumpLyricsPlayer(
      tester,
      musicThemePresetById('classic-dark'),
      showLyricsInitially: false,
      useBetaPlayer: true,
    );
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全屏歌词'));
    await tester.pumpAndSettle();
    expect(find.byType(LyricStageContent), findsNothing);
    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();

    final fullscreen = find.byType(FullscreenLyricsStage);
    final landscape = find.byKey(const ValueKey('landscape-player-split'));
    Future<void> choose(String label) async {
      await tester.tap(
        find.descendant(of: fullscreen, matching: find.byTooltip('更多操作')),
      );
      await tester.pumpAndSettle();
      expect(find.text('返回竖屏播放器'), findsOneWidget);
      expect(find.text('返回横屏播放器'), findsOneWidget);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await choose('返回横屏播放器');
    expect(fullscreen, findsNothing);
    expect(landscape, findsOneWidget);

    await tester.tap(find.byTooltip('全屏歌词'));
    await tester.pumpAndSettle();
    await choose('返回竖屏播放器');
    expect(fullscreen, findsOneWidget);
    expect(find.byType(LyricStageContent), findsNothing);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(fullscreen, findsNothing);
    expect(landscape, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('经典浅色和深色歌词页共享封面模糊背景与顶部信息', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final lightPalette = await _pumpLyricsPlayer(
      tester,
      musicThemePresetById('classic'),
    );
    expect(find.byKey(const ValueKey('lyrics-artwork-blur')), findsOneWidget);
    expect(find.byKey(const ValueKey('lyrics-track-heading')), findsOneWidget);
    expect(find.byKey(const ValueKey('lyrics-top-safe-clip')), findsOneWidget);
    final lyricMask = tester.widget<ShaderMask>(
      find.byKey(const ValueKey('lyrics-top-fade-mask')),
    );
    expect(lyricMask.blendMode, BlendMode.dstIn);
    expect(nowPlayingLyricsViewportTop(0), 78);
    expect(nowPlayingLyricsViewportTop(44), 92);
    expect(find.text(_track.title), findsOneWidget);
    expect(find.text(_track.artist), findsOneWidget);
    expect(find.text('0:54'), findsOneWidget);

    final darkPalette = await _pumpLyricsPlayer(
      tester,
      musicThemePresetById('classic-dark'),
    );
    expect(darkPalette, lightPalette);
    expect(find.byKey(const ValueKey('lyrics-artwork-blur')), findsOneWidget);
    expect(find.text('0:54'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('唱片页只保留舞台曲目信息，进入歌词后保留顶部信息', (tester) async {
    tester.view.physicalSize = const Size(390, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpLyricsPlayer(
      tester,
      musicThemePresetById('classic-dark'),
      showLyricsInitially: false,
      playerVisualStyle: 'aurora',
    );

    expect(find.byKey(const ValueKey('player-track-heading')), findsNothing);
    expect(find.byKey(const ValueKey('lyrics-track-heading')), findsNothing);
    expect(
      find.byKey(const ValueKey('alternative-player-favorite-aurora')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('playback-elapsed-time')), findsOneWidget);
    expect(find.text('0:54'), findsOneWidget);
    expect(find.text(_track.title), findsOneWidget);
    expect(find.text(_track.artist), findsOneWidget);
    expect(
      find.byKey(const ValueKey('playback-controls-dock')),
      findsOneWidget,
    );
    final backButton = find.byKey(const ValueKey('now-playing-back-button'));
    expect(backButton, findsOneWidget);
    expect(
      find.descendant(
        of: backButton,
        matching: find.byIcon(Icons.arrow_back_ios_new_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: backButton, matching: find.byType(BackdropFilter)),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('aurora-player-disc')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('lyrics-track-heading')), findsOneWidget);
    expect(find.text(_track.title), findsOneWidget);
    expect(find.text(_track.artist), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('经典唱片收藏按钮使用心动红圆形表面与图标', (tester) async {
    tester.view.physicalSize = const Size(390, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpLyricsPlayer(
      tester,
      musicThemePresetById('classic-dark'),
      showLyricsInitially: false,
    );

    final favoriteButton = find.byKey(
      const ValueKey('classic-player-favorite'),
    );
    expect(favoriteButton, findsOneWidget);
    final icon = tester.widget<Icon>(
      find.descendant(
        of: favoriteButton,
        matching: find.byIcon(Icons.favorite_border_rounded),
      ),
    );
    expect(icon.color, MestingPalette.favorite);

    final material = tester.widget<Material>(
      find.descendant(of: favoriteButton, matching: find.byType(Material)),
    );
    expect(material.color, MestingPalette.favorite.withValues(alpha: .10));
    final shape = material.shape! as CircleBorder;
    expect(shape.side.color, MestingPalette.favorite.withValues(alpha: .34));
    expect(tester.takeException(), isNull);
  });

  testWidgets('唱片页和歌词页控制区均整体上移并保留歌词底部空间', (tester) async {
    tester.view.physicalSize = const Size(390, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpLyricsPlayer(
      tester,
      musicThemePresetById('classic-dark'),
      showLyricsInitially: false,
    );

    final recordDock = tester.getSize(
      find.byKey(const ValueKey('playback-controls-dock')),
    );
    expect(recordDock.height, 150 + nowPlayingRecordControlsLift);
    expect(find.byKey(const ValueKey('playback-elapsed-time')), findsOneWidget);
    expect(find.text('0:54'), findsOneWidget);
    expect(find.text('点击唱片查看歌词'), findsNothing);

    await _pumpLyricsPlayer(
      tester,
      musicThemePresetById('classic-dark'),
      showLyricsInitially: true,
    );

    final lyricsDock = tester.getSize(
      find.byKey(const ValueKey('playback-controls-dock')),
    );
    expect(lyricsDock.height, 150 + nowPlayingLyricsControlsLift);
    expect(recordDock.height, lyricsDock.height);
    final lyricsPadding = tester.widget<Padding>(
      find.byKey(const ValueKey('lyrics')),
    );
    expect(
      (lyricsPadding.padding as EdgeInsets).bottom,
      150 + nowPlayingLyricsControlsLift,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('三套非经典播放器连同氛围层共享经典歌词切换过渡', (tester) async {
    tester.view.physicalSize = const Size(390, 873);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const styles =
        <
          ({
            String preference,
            String stageKey,
            String tapTargetKey,
            String eyebrow,
          })
        >[
          (
            preference: 'aurora',
            stageKey: 'player-stage-aurora',
            tapTargetKey: 'aurora-player-disc',
            eyebrow: 'AURORA ORBIT',
          ),
          (
            preference: 'cassette',
            stageKey: 'player-stage-cassette',
            tapTargetKey: 'cosmic-pulse-stage',
            eyebrow: 'COSMIC PULSE',
          ),
          (
            preference: 'lyricStage',
            stageKey: 'player-stage-lyricStage',
            tapTargetKey: 'liquid-spectrum-stage',
            eyebrow: 'LIQUID SPECTRUM',
          ),
        ];

    for (final style in styles) {
      await _pumpLyricsPlayer(
        tester,
        musicThemePresetById('classic-dark'),
        showLyricsInitially: false,
        playerVisualStyle: style.preference,
        topSafeInset: 44,
      );

      final stage = find.byKey(ValueKey(style.stageKey));
      expect(stage, findsOneWidget);
      expect(find.byType(PlayerStyleAtmosphere), findsOneWidget);
      final backButton = tester.getRect(
        find.byKey(const ValueKey('now-playing-back-button')),
      );
      final eyebrow = tester.getRect(find.text(style.eyebrow));
      expect(
        eyebrow.top,
        greaterThanOrEqualTo(backButton.bottom + 12),
        reason: '${style.preference} 的舞台标题必须避开顶部返回按钮',
      );
      final switcher = tester.widget<AnimatedSwitcher>(
        find.byKey(const ValueKey('now-playing-content-switcher')),
      );
      expect(switcher.duration, const Duration(milliseconds: 520));

      await tester.tap(find.byKey(ValueKey(style.tapTargetKey)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));

      expect(stage, findsOneWidget);
      expect(find.byKey(const ValueKey('lyrics')), findsOneWidget);
      expect(
        find.byType(PlayerStyleAtmosphere),
        findsOneWidget,
        reason: '${style.preference} 的氛围层必须随舞台一起退场',
      );

      await tester.pumpAndSettle();
      expect(stage, findsNothing);
      expect(find.byType(PlayerStyleAtmosphere), findsNothing);
      expect(find.byKey(const ValueKey('lyrics')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('lyrics-track-heading')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));

      expect(stage, findsOneWidget);
      expect(find.byKey(const ValueKey('lyrics')), findsOneWidget);
      expect(find.byType(PlayerStyleAtmosphere), findsOneWidget);

      await tester.pumpAndSettle();
      expect(stage, findsOneWidget);
      expect(find.byKey(const ValueKey('lyrics')), findsNothing);
      expect(find.byType(PlayerStyleAtmosphere), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('平板横屏播放器同时展示视觉舞台与同步歌词', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpLyricsPlayer(
      tester,
      musicThemePresetById('classic-dark'),
      showLyricsInitially: false,
      playerVisualStyle: 'aurora',
    );

    expect(
      find.byKey(const ValueKey('now-playing-wide-visual-pane')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('now-playing-tablet-lyrics-pane')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('player-stage-aurora')), findsOneWidget);
    expect(find.byKey(const ValueKey('lyrics-top-safe-clip')), findsOneWidget);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('now-playing-wide-visual-pane')))
          .width,
      closeTo(1280 * .54, .1),
    );
    expect(tester.takeException(), isNull);
  });
}

Future<List<Color>> _pumpLyricsPlayer(
  WidgetTester tester,
  MusicThemePreset preset, {
  bool showLyricsInitially = true,
  String playerVisualStyle = 'classic',
  double topSafeInset = 0,
  double leftSafeInset = 0,
  double rightSafeInset = 0,
  bool useBetaPlayer = false,
  bool platformFeatures = false,
  Track Function()? trackOverride,
  List<Track> pendingTracks = const [],
}) async {
  SharedPreferences.setMockInitialValues({
    'player_visual_style': playerVisualStyle,
  });
  final preferences = await SharedPreferences.getInstance();
  final handler = _TestAudioHandler(
    deterministic: useBetaPlayer,
    pendingTracks: pendingTracks,
  );
  final safeInsets = EdgeInsets.only(
    top: topSafeInset,
    left: leftSafeInset,
    right: rightSafeInset,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        audioHandlerProvider.overrideWithValue(handler),
        if (useBetaPlayer)
          platformAccountProvider.overrideWithBuild((_, _) => null),
        currentTrackProvider.overrideWith(
          (_) => trackOverride?.call() ?? _track,
        ),
        if (pendingTracks.isNotEmpty)
          upcomingQueueProvider.overrideWith(
            (_) => Stream.value([
              for (final track in pendingTracks)
                MediaItem(
                  id: track.id,
                  title: track.title,
                  artist: track.artist,
                  duration: track.duration,
                ),
            ]),
          ),
        showPlatformFeaturesProvider.overrideWithValue(platformFeatures),
        if (platformFeatures)
          linkedMusicRecordingsProvider.overrideWith(
            (_, _) async => const LinkedMusicRecordings([]),
          ),
        favoriteTrackIdsProvider.overrideWithValue(const <String>{}),
        effectiveMusicThemeProvider.overrideWithValue(preset),
        playbackStateProvider.overrideWith(
          (_) => Stream.value(
            PlaybackState(processingState: AudioProcessingState.ready),
          ),
        ),
        positionProvider.overrideWith(
          (_) => Stream.value(const Duration(seconds: 54)),
        ),
        durationProvider.overrideWith(
          (_) => Stream<Duration?>.value(_track.duration),
        ),
        playbackModeProvider.overrideWith(
          (_) => Stream.value(PlaybackMode.list),
        ),
        lyricsOverlayProvider.overrideWith(_HiddenLyricsOverlayController.new),
        lyricsProvider.overrideWith((ref, path) async => _lyrics),
      ],
      child: MaterialApp(
        theme: buildMestingTheme(preset),
        builder: (_, child) =>
            RepaintBoundary(key: uiFixCaptureKey, child: child!),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(padding: safeInsets, viewPadding: safeInsets),
            child: useBetaPlayer
                ? const BetaNowPlayingPage()
                : NowPlayingPage(
                    key: ValueKey(
                      'now-playing-$playerVisualStyle-$showLyricsInitially',
                    ),
                    showLyricsInitially: showLyricsInitially,
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  if (!showLyricsInitially) return const [];

  final base = tester.widget<ColoredBox>(
    find.byKey(const ValueKey('lyrics-backdrop-base')),
  );
  final veil = tester.widget<DecoratedBox>(
    find.byKey(const ValueKey('lyrics-backdrop-neutral-veil')),
  );
  final gradient =
      (veil.decoration as BoxDecoration).gradient! as LinearGradient;
  return [base.color, ...gradient.colors];
}

const _track = Track(
  id: 'lyrics-player-visual',
  title: '终生老友',
  artist: '张诗莉 / 朱彦安',
  album: '',
  duration: Duration(minutes: 3, seconds: 54),
  audioAsset: 'assets/audio/test.mp3',
  coverAsset: 'assets/images/theme_gallery/shinchan-avatar-v2.webp',
  lyricsAsset: 'lyrics-player-visual.lrc',
);

const _lyrics = LyricsDocument(
  isSynced: true,
  lines: [
    LyricsLine(time: Duration.zero, text: '还因她不忍'),
    LyricsLine(time: Duration(seconds: 54), text: '两句赞美也很吸引'),
    LyricsLine(time: Duration(minutes: 1), text: '傻得很似我'),
  ],
);
