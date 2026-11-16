import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/audio/music_rhythm.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/haptics/app_haptics.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/experience/presentation/beta_bottom_bar.dart';
import 'package:mesting_music/features/player/presentation/vinyl_disc.dart';
import 'package:mesting_music/features/player/presentation/music_rhythm_artwork.dart';
import 'package:mesting_music/features/profile/presentation/vip_profile_effects.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'support/test_tracks.dart';

void main() {
  setUpAll(
    () => LiquidGlassWidgets.initialize(enablePerformanceMonitor: false),
  );
  for (final mode in GlassRenderingMode.values) {
    testWidgets(
      '${mode.name} vinyl rotates, pauses in place and respects reduce motion',
      (tester) async {
        Widget host(bool playing, {bool reduced = false}) =>
            GlassRenderingModeScope(
              mode: mode,
              child: MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(disableAnimations: reduced),
                  child: SizedBox.square(
                    dimension: 240,
                    child: VinylDisc(
                      coverAsset: testTracks.first.coverAsset,
                      playing: playing,
                    ),
                  ),
                ),
              ),
            );
        double angle() => tester
            .widget<VinylDiscSurface>(find.byType(VinylDiscSurface))
            .turns
            .value;
        await tester.pumpWidget(host(true));
        await tester.pump(const Duration(milliseconds: 800));
        final moving = angle();
        expect(moving, greaterThan(0));
        await tester.pumpWidget(host(false));
        await tester.pump(const Duration(milliseconds: 800));
        expect(angle(), moving);
        await tester.pumpWidget(host(true, reduced: true));
        await tester.pump(const Duration(milliseconds: 800));
        expect(angle(), moving);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
    testWidgets(
      '${mode.name} real rhythm feeds both player and profile and detaches when hidden',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'profile_effect_193': 'rhythm',
        });
        var serial = 0;
        final reads = <bool>[];
        final sampler = MusicRhythmSampler((enabled) async {
          reads.add(enabled);
          return {
            'available': enabled,
            'rms': .2,
            'peak': .4,
            'bands': List.filled(12, .15),
            'frameId': ++serial,
          };
        });
        final owner = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(
              await SharedPreferences.getInstance(),
            ),
            musicRhythmSamplerProvider.overrideWithValue(sampler),
            playbackStateProvider.overrideWith(
              (_) => Stream.value(
                PlaybackState(
                  playing: true,
                  processingState: AudioProcessingState.ready,
                ),
              ),
            ),
          ],
        );
        final avatar = VipEffectAnchorHandle();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: owner,
            child: GlassRenderingModeScope(
              mode: mode,
              child: MaterialApp(
                home: Scaffold(
                  body: Column(
                    children: [
                      SizedBox.square(
                        dimension: 200,
                        child: MusicRhythmArtwork(track: testTracks.first),
                      ),
                      Expanded(
                        child: VipProfileEffects(
                          enabled: true,
                          inGallery: true,
                          avatarKey: avatar,
                          child: Center(
                            child: VipEffectAnchor(
                              handle: avatar,
                              child: const SizedBox.square(dimension: 100),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(reads, contains(true));
        expect(sampler.value.level, greaterThan(0));
        final notes = find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'ProfileRhythmNotes',
        );
        expect(
          notes,
          findsOneWidget,
          reason: 'The selected profile effect is not staticized by glass mode',
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(reads.last, false);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        owner.dispose();
        sampler.dispose();
      },
    );
  }
  testWidgets(
    'real Tab feedback obeys disabled preference and coalesces host/component taps',
    (tester) async {
      SharedPreferences.setMockInitialValues({'app_haptics_enabled_v1': false});
      final owner = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            await SharedPreferences.getInstance(),
          ),
        ],
      );
      owner.read(glassHapticsBindingProvider);
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        owner.dispose();
      });
      final text = TextEditingController();
      addTearDown(text.dispose);
      var changes = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: owner,
          child: LiquidGlassWidgets.wrap(
            adaptiveQuality: false,
            child: MaterialApp(
              home: Scaffold(
                body: BetaMusicBottomBar(
                  selectedIndex: 0,
                  searchConfig: GlassSearchBarConfig(
                    controller: text,
                    onSearchToggle: (_) {},
                  ),
                  onTabSelected: (_) {
                    changes++;
                    owner
                        .read(appHapticsProvider)
                        .feedback(AppHapticEvent.selection);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tapAt(tester.getCenter(find.text('功能').last));
      await tester.pump(const Duration(milliseconds: 100));
      expect(changes, 1);
      expect(
        calls.where((call) => call.method == 'HapticFeedback.vibrate'),
        isEmpty,
      );
      await owner.read(hapticPreferencesProvider.notifier).setEnabled(true);
      await tester.tapAt(tester.getCenter(find.text('音乐库').last));
      await tester.pump();
      expect(changes, 2);
      final haptics = calls
          .where((call) => call.method == 'HapticFeedback.vibrate')
          .toList();
      expect(haptics, hasLength(1));
      expect(haptics.single.arguments, 'HapticFeedbackType.lightImpact');
      await owner.read(hapticPreferencesProvider.notifier).setEnabled(false);
      await easy.LiquidGlassHaptics.mediumImpact();
      expect(
        calls.where((call) => call.method == 'HapticFeedback.vibrate'),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
