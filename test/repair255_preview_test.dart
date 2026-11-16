import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/experience/presentation/floating_playback_pill.dart';
import 'package:mesting_music/features/music_platform/presentation/beta_personal_profile.dart';
import 'package:mesting_music/features/settings/presentation/playback_preferences_page.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'support/deterministic_audio_player.dart';
import 'support/personal_profile_fixture.dart';
import 'support/test_tracks.dart';
import 'support/ui_fix_capture.dart';

Future<void> _frames(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize(enablePerformanceMonitor: false);
    await initializeUiFixCapture();
  });
  for (final mode in GlassRenderingMode.values) {
    testWidgets(
      '${mode.name} production account, capsule and settings menus fit and return their triggers',
      (tester) async {
        final small = mode == GlassRenderingMode.performance;
        tester.view.physicalSize = small
            ? const Size(320, 740)
            : const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        // Construct and initialize in the same real clock. Creating the audio
        // session in fake time then awaiting it in runAsync strands its task.
        final handler = (await tester.runAsync(() async {
          final owner = MestingAudioHandler(
            tracks: [],
            player: DeterministicAudioPlayer(),
          );
          await owner.replaceQueue([
            testTracks.first.copyWith(
              audioAsset: 'file:///fixture/offline.mp3',
            ),
          ]);
          return owner;
        }))!;
        final fixture = (await tester.runAsync(
          () => PersonalProfileFixture.create(audioHandler: handler),
        ))!;
        await fixture.container
            .read(sharedPreferencesProvider)
            .setString('profile_effect_193', 'none');
        await fixture.container
            .read(sharedPreferencesProvider)
            .setBool('app_haptics_enabled_v1', false);
        Widget host(Widget page) => RepaintBoundary(
          key: uiFixCaptureKey,
          child: UncontrolledProviderScope(
            container: fixture.container,
            child: GlassRenderingModeScope(
              mode: mode,
              child: GlassRendererScope(
                performance: small,
                child: MaterialApp(
                  theme: small ? ThemeData.dark() : ThemeData.light(),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(small ? 1.4 : 1)),
                    child: GlassMotionPreferences(child: child!),
                  ),
                  home: page,
                ),
              ),
            ),
          ),
        );
        await tester.pumpWidget(
          host(
            Scaffold(
              body: Stack(
                children: [
                  const BetaPersonalProfile(),
                  const Positioned(
                    left: 20,
                    right: 20,
                    bottom: 28,
                    child: FloatingPlaybackPill(),
                  ),
                ],
              ),
            ),
          ),
        );
        await _frames(tester, 20);
        final profile = tester.state<BetaPersonalProfileState>(
          find.byType(BetaPersonalProfile),
        );
        unawaited(profile.openAccountMenu());
        await _frames(tester, 16);
        expect(
          tester
              .widget<easy.LiquidGlassMorph>(find.byType(easy.LiquidGlassMorph))
              .child!
              .key,
          const ValueKey('menu-open'),
        );
        await captureUiFix(
          tester,
          '122-${mode.name}-profile-opening',
          settleAnimations: false,
        );
        await _frames(tester, 100);
        await captureUiFix(
          tester,
          '122-${mode.name}-profile-open',
          settleAnimations: false,
        );
        await tester.tapAt(const Offset(14, 600));
        await _frames(tester, 110);
        expect(find.byType(BetaLiquidMenu), findsNothing);
        final pill = find.byKey(const ValueKey('beta6-official-play-pill'));
        final pillRect = tester.getRect(pill);
        void expectLivePill() {
          expect(tester.getRect(pill), pillRect);
          final hidden = find.ancestor(
            of: pill,
            matching: find.byWidgetPredicate(
              (widget) => widget is Opacity && widget.opacity == 0,
            ),
          );
          expect(hidden, findsNothing);
          final labels = tester.renderObjectList<RenderParagraph>(
            find.descendant(of: pill, matching: find.byType(RichText)),
          );
          expect(labels, isNotEmpty);
          expect(
            labels.any(
              (label) =>
                  label.text.style?.decoration == TextDecoration.underline,
            ),
            isFalse,
          );
        }

        await tester.longPress(find.byType(FloatingPlaybackPill));
        await _frames(tester, 16);
        final capsule = tester.widget<easy.LiquidGlassMorph>(
          find.byType(easy.LiquidGlassMorph),
        );
        expect(capsule.child!.key, const ValueKey('menu-open'));
        expectLivePill();
        await captureUiFix(
          tester,
          '122-${mode.name}-capsule-opening',
          settleAnimations: false,
        );
        await _frames(tester, 100);
        expectLivePill();
        expect(
          tester
              .getRect(
                find.byWidgetPredicate(
                  (widget) =>
                      widget is SizedBox &&
                      widget.key == const ValueKey('menu-open'),
                ),
              )
              .bottom,
          lessThan(pillRect.top),
        );
        await captureUiFix(
          tester,
          '122-${mode.name}-capsule-open',
          settleAnimations: false,
        );
        await tester.tapAt(const Offset(10, 100));
        await _frames(tester, 7);
        expectLivePill();
        await captureUiFix(
          tester,
          '122-${mode.name}-capsule-closing',
          settleAnimations: false,
        );
        await _frames(tester, 110);
        expect(find.byType(BetaLiquidMenu), findsNothing);
        expectLivePill();
        await tester.pumpWidget(host(const PlaybackPreferencesPage()));
        await _frames(tester, 15);
        final platform = find.byKey(const ValueKey('playback-choice-音乐平台'));
        await tester.ensureVisible(platform);
        await tester.tap(platform);
        await _frames(tester, 110);
        expect(find.byType(BetaLiquidMenu), findsOneWidget);
        await captureUiFix(
          tester,
          '122-${mode.name}-settings-dropdown',
          settleAnimations: false,
        );
        await tester.tapAt(const Offset(10, 600));
        await _frames(tester, 7);
        final returned = find.byWidgetPredicate(
          (widget) =>
              widget is SizedBox && widget.key == const ValueKey('menu-closed'),
        );
        expect(returned, findsOneWidget);
        final returnedLabels = tester.renderObjectList<RenderParagraph>(
          find.descendant(
            of: returned,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is RichText && widget.text.toPlainText() == '网易云',
            ),
          ),
        );
        expect(returnedLabels, isNotEmpty);
        for (final label in returnedLabels) {
          expect(label.text.style?.decoration, TextDecoration.none);
        }
        await captureUiFix(
          tester,
          '123-${mode.name}-settings-return',
          settleAnimations: false,
        );
        await _frames(tester, 110);
        expect(find.byType(BetaLiquidMenu), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await fixture.dispose();
          await handler.debugDispose();
        });
      },
    );
  }
}
