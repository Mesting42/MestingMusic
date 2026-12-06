import 'dart:io';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/audio/audio_output_controller.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/features/experience/presentation/beta_bottom_bar.dart';
import 'package:mesting_music/features/experience/presentation/beta_now_playing_page.dart';
import 'package:mesting_music/features/experience/presentation/player_glass_button.dart';
import 'package:mesting_music/features/experience/presentation/player_toolbar_glyphs.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/features/library/data/song_favorite_count.dart';
import 'package:mesting_music/features/music_platform/netease/together/netease_together_controller.dart';
import 'package:mesting_music/features/player/player_visual_style.dart';
import 'package:mesting_music/features/player/presentation/ip_progress_decoration.dart';
import 'package:mesting_music/features/player/presentation/milk_tea_falling_decorations.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/features/themes/music_theme_preset.dart';
import 'package:mesting_music/features/themes/theme_pack/bikini_scene.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';
import 'package:mesting_music/shared/widgets/music_notice.dart';
import 'package:mesting_music/shared/widgets/playback_rhythm_glyph.dart';

import 'support/deterministic_audio_player.dart';
import 'support/personal_profile_fixture.dart';
import 'support/release_145_qa.dart';
import 'support/pump_artwork_ready.dart';

class _Favorites extends Notifier<Set<String>> {
  @override
  Set<String> build() => {};
  void like() => state = {_track.id};
}

class _MilkTeaOutput extends AudioOutputController {
  static const deviceName = 'vivo TWS 5';

  @override
  AudioOutput build() => const AudioOutput(
    id: 'earbuds',
    name: deviceName,
    available: true,
    headphones: true,
    routes: [
      AudioOutputRoute(
        id: 'earbuds',
        name: deviceName,
        headphones: true,
        selected: true,
      ),
    ],
  );

  @override
  Future<void> refresh() async {}

  @override
  Future<void> refreshRoutes() async {}
}

final _favorites = NotifierProvider<_Favorites, Set<String>>(_Favorites.new);
const _output = String.fromEnvironment('CAPTURE249_OUTPUT');
const _track = Track(
  id: 'netease_249',
  title: '玩转奶茶',
  artist: '轻甜乐队',
  album: '装扮预览',
  duration: Duration(minutes: 4),
  coverAsset: profileFixtureCover,
  audioAsset: '',
  lyricsAsset: '',
  playbackQuality: '128',
  source: TrackSource.netease,
);

void main() {
  setUpAll(initialize145QA);

  testWidgets(
    'milk tea uses the production player, compact thumb and matching lenses',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 34, bottom: 22);
      tester.view.viewPadding = const FakeViewPadding(top: 34, bottom: 22);
      addTearDown(tester.view.reset);
      final resources = (await tester.runAsync(() async {
        final handler = MestingAudioHandler(
          tracks: [],
          player: DeterministicAudioPlayer(),
        );
        final fixture = await PersonalProfileFixture.create(
          audioHandler: handler,
          extraOverrides: [
            currentTrackProvider.overrideWithValue(_track),
            audioOutputProvider.overrideWith(_MilkTeaOutput.new),
            neteaseTogetherControllerProvider.overrideWith((ref) => null),
            favoriteTrackIdsProvider.overrideWith(
              (ref) => ref.watch(_favorites),
            ),
            songFavoriteCountProvider.overrideWith((ref, _) async => 3423000),
            playbackStateProvider.overrideWith(
              (ref) => Stream.value(
                PlaybackState(processingState: AudioProcessingState.ready),
              ),
            ),
            positionProvider.overrideWith(
              (ref) => Stream.value(const Duration(seconds: 84)),
            ),
            durationProvider.overrideWith(
              (ref) => Stream.value(_track.duration),
            ),
          ],
        );
        await fixture.container
            .read(playerVisualStyleProvider.notifier)
            .select(PlayerVisualStyle.milkTea);
        return (handler, fixture);
      }))!;
      final (handler, fixture) = resources;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await fixture.dispose();
          await handler.debugDispose();
        });
      });
      final capture = GlobalKey();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fixture.container,
          child: GlassRenderingModeScope(
            mode: GlassRenderingMode.fullGlass,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: applyAppThemePack(
                theme145(true),
                AppThemePack.bikiniBottom,
              ),
              builder: (context, child) =>
                  RepaintBoundary(key: capture, child: child!),
              home: const BetaNowPlayingPage(),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await pumpArtworkReady(tester);
      await tester.runAsync(() async {
        final context = tester.element(find.byType(MaterialApp));
        await Future.wait([
          for (final image in tester.widgetList<Image>(find.byType(Image)))
            precacheImage(image.image, context),
        ]);
      });
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.byKey(const ValueKey('milk-tea-album-frame')),
        findsOneWidget,
      );
      expect(find.byType(BikiniSceneView), findsNothing);
      final lenses = tester
          .widgetList<PlayerGlassButton>(find.byType(PlayerGlassButton))
          .toList();
      expect(lenses.length, 2);
      expect(lenses.first.glassTint, lenses.last.glassTint);
      expect(
        progressCompanionSize(MusicThemeIp.milkTea),
        progressCompanionSize(MusicThemeIp.helloKitty),
      );
      final cup = find.byKey(const ValueKey('milk-tea-progress-character'));
      expect(tester.getSize(cup), const Size.square(24));
      final favorite = find.byKey(
        const ValueKey('favorite-button-netease_249'),
      );
      expect(tester.getSize(favorite), const Size(72, 48));
      // Ambient particles must already be mounted while playback is paused
      // and the synthetic account has not performed any favorite operation.
      expect(fixture.container.read(_favorites), isEmpty);
      expect(find.byType(MilkTeaFallingDecorations), findsOneWidget);
      final badge = find.byKey(const ValueKey('player-actual-quality-badge'));
      expect(tester.widget<BetaGlassButton>(badge).overArtwork, isFalse);
      final qualityInk = tester
          .widget<Text>(find.descendant(of: badge, matching: find.text('标准')))
          .style!
          .color;
      expect(qualityInk, const Color(0xFF172F4D));
      expect(
        tester
            .widget<PlaybackRhythmGlyph>(
              find.byKey(const ValueKey('player-quality-waveform')),
            )
            .color,
        qualityInk,
      );
      final lyrics = find.byWidgetPredicate(
        (widget) =>
            widget is PlayerToolbarGlyph &&
            widget.tool == PlayerToolbarTool.lyrics,
      );
      final coverLyrics = tester.widget<PlayerToolbarGlyph>(lyrics);
      expect(coverLyrics.foreground, qualityInk);
      expect(coverLyrics.glyphCutout, const Color(0xFFCAF8F5));
      expect(coverLyrics.active, isFalse);
      final output = find.byKey(const ValueKey('player-output-glyph'));
      expect(tester.widget<PlayerToolbarGlyph>(output).headphones, isTrue);
      expect(find.text(_MilkTeaOutput.deviceName), findsNothing);
      expect(find.byTooltip('音频输出'), findsOneWidget);
      await _capture(tester, capture, 'milk-tea-player');
      if (_output.isNotEmpty) {
        for (var frame = 0; frame < 30; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
          await _capture(
            tester,
            capture,
            'frames/frame-${frame.toString().padLeft(3, '0')}',
          );
        }
      }
      fixture.container.read(_favorites.notifier).like();
      await tester.pump();
      showMusicNotice(
        tester.element(favorite),
        icon: Icons.favorite_rounded,
        title: '已添加到我喜欢',
        message: '',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 190));
      expect(tester.getSize(favorite), const Size(72, 48));
      expect(find.text('已添加到我喜欢'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('apple-status-notice'))).dy,
        closeTo(46, 3),
      );
      await _capture(tester, capture, 'milk-tea-favorite');
      if (_output.isNotEmpty) {
        for (var frame = 30; frame < 40; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
          await _capture(
            tester,
            capture,
            'frames/frame-${frame.toString().padLeft(3, '0')}',
          );
        }
      }
      await tester.tap(output);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byKey(const ValueKey('apple-output-picker')), findsOneWidget);
      expect(find.text(_MilkTeaOutput.deviceName), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('output-close')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text(_MilkTeaOutput.deviceName), findsNothing);

      await tester.tap(badge);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      final qualityPicker = find.byKey(const ValueKey('apple-quality-picker'));
      expect(qualityPicker, findsOneWidget);
      Navigator.of(tester.element(qualityPicker)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      await tester.tap(lyrics);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.widget<PlayerToolbarGlyph>(lyrics).active, isTrue);
      await tester.tap(lyrics);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.widget<PlayerToolbarGlyph>(lyrics).active, isFalse);
      expect(find.text(_MilkTeaOutput.deviceName), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'navigation stays clear during intermediate keyboard return frames',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final focus = FocusNode();
      final text = TextEditingController();
      await tester.pumpWidget(
        MaterialApp(
          home: GlassScaffold(
            resizeToAvoidBottomInset: false,
            edgeFade: false,
            body: const SizedBox.expand(),
            bottomBar: BetaMusicBottomBar(
              selectedIndex: 1,
              onTabSelected: (_) {},
              isSearchActive: true,
              searchConfig: GlassSearchBarConfig(
                controller: text,
                focusNode: focus,
                expandWhenActive: true,
                onSearchToggle: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CupertinoTextField));
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      final navigation = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == 'SearchableTabIndicator',
      );
      for (final inset in [160.0, 60.0, 10.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump(const Duration(milliseconds: 8));
        final field = tester.getRect(find.byType(CupertinoTextField));
        if (tester.getRect(navigation).overlaps(field)) {
          final opacity = tester.widget<Opacity>(
            find.ancestor(of: navigation, matching: find.byType(Opacity)).first,
          );
          expect(
            opacity.opacity,
            0,
            reason: 'inset=$inset must not show the tab over the text field',
          );
        }
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      focus.dispose();
      text.dispose();
    },
  );

  testWidgets(
    'falling decoration repaints without rebuilding content and obeys reduced motion',
    (tester) async {
      final reduced = ValueNotifier(false);
      addTearDown(reduced.dispose);
      var builds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: reduced,
            builder: (context, value, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: value),
              child: child!,
            ),
            child: Stack(
              children: [
                Builder(
                  builder: (_) {
                    builds++;
                    return const SizedBox.expand();
                  },
                ),
                const Positioned.fill(child: MilkTeaFallingDecorations()),
              ],
            ),
          ),
        ),
      );
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(builds, 1);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      reduced.value = true;
      await tester.pump();
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(builds, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  if (_output.isEmpty) return;
  final future = tester
      .renderObject<RenderRepaintBoundary>(find.byKey(key))
      .toImage(pixelRatio: 2);
  await tester.runAsync(() async {
    final image = await future;
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$_output/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
