import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_signer_settings.dart';
import 'package:mesting_music/features/app_update/domain/app_update_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/app_update/app_update_providers.dart';
import 'package:mesting_music/features/app_update/presentation/release_history_page.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_signer_settings_page.dart';
import 'package:mesting_music/features/settings/presentation/haptic_settings_page.dart';
import 'package:mesting_music/features/settings/presentation/playback_preferences_page.dart';
import 'package:mesting_music/features/settings/presentation/settings_page.dart';
import 'package:mesting_music/features/themes/app_theme.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/features/themes/music_theme_preset.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack.dart';
import 'package:mesting_music/shared/widgets/apple_settings.dart';

import 'support/personal_profile_fixture.dart';
import 'support/ui_fix_capture.dart';

class _PreviewSignerStore implements QishuiSignerSettingsStore {
  @override
  Future<QishuiSignerConfig?> read() async => null;
  @override
  Future<void> write(QishuiSignerConfig config) async {}
}

/// These settings do not play audio. Fail on unexpected audio operations while
/// supplying the playback-order snapshot that the preferences page displays.
class _PreviewAudio implements MestingAudioHandler {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _IdleUpdate extends AppUpdateController {
  @override
  AppUpdateState build() => const AppUpdateState();
}

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize();
    await initializeUiFixCapture();
  });
  for (final spec in [
    (width: 390.0, scale: 1.0, dark: false, pack: AppThemePack.original),
    (width: 390.0, scale: 1.0, dark: true, pack: AppThemePack.original),
    (width: 320.0, scale: 1.6, dark: false, pack: AppThemePack.original),
    (width: 390.0, scale: 1.0, dark: true, pack: AppThemePack.bikiniBottom),
  ]) {
    testWidgets(
      'settings hierarchy keeps its Apple navigation and readable controls $spec',
      (tester) async {
        tester.view.physicalSize = Size(spec.width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final handler = _PreviewAudio();
        final fixture = (await tester.runAsync(
          () => PersonalProfileFixture.create(
            audioHandler: handler,
            extraOverrides: [
              currentMediaItemProvider.overrideWith(
                (ref) => Stream.value(null),
              ),
              currentTrackProvider.overrideWithValue(
                const Track(
                  id: 'preview',
                  title: '本地界面样本',
                  artist: '',
                  album: '',
                  duration: Duration.zero,
                  audioAsset: '',
                  coverAsset: '',
                  lyricsAsset: '',
                ),
              ),
              playbackOrderProvider.overrideWith(
                (ref) => Stream.value(const PlaybackOrder()),
              ),
              qishuiSignerSettingsStoreProvider.overrideWithValue(
                _PreviewSignerStore(),
              ),
              appVersionProvider.overrideWith(
                (ref) async => const AppVersionInfo(
                  packageName: "com.mesting.music",
                  versionName: "1.1.14",
                  versionCode: 135,
                ),
              ),
              appUpdateControllerProvider.overrideWith(_IdleUpdate.new),
            ],
          ),
        ))!;
        await fixture.container
            .read(sharedPreferencesProvider)
            .setString(
              glassRenderingModePreferenceKey,
              GlassRenderingMode.fullGlass.id,
            );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          await tester.runAsync(() async {
            await fixture.dispose();
          });
        });
        final theme = applyAppThemePack(
          buildMestingTheme(
            musicThemePresetById(spec.dark ? 'classic-dark' : 'classic'),
          ),
          spec.pack,
        );
        final previewFont = uiFixCaptureDirectory.isEmpty ? null : 'UiFixCJK';
        final cupertino = theme.cupertinoOverrideTheme;
        final cupertinoText = cupertino?.textTheme;
        final previewTheme = previewFont == null
            ? theme
            : theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: previewFont),
                listTileTheme: theme.listTileTheme.copyWith(
                  titleTextStyle: theme.listTileTheme.titleTextStyle?.copyWith(
                    fontFamily: previewFont,
                  ),
                  subtitleTextStyle: theme.listTileTheme.subtitleTextStyle
                      ?.copyWith(fontFamily: previewFont),
                ),
                cupertinoOverrideTheme: cupertino?.copyWith(
                  textTheme: cupertinoText?.copyWith(
                    actionTextStyle: cupertinoText.actionTextStyle.copyWith(
                      fontFamily: previewFont,
                    ),
                    textStyle: cupertinoText.textStyle.copyWith(
                      fontFamily: previewFont,
                    ),
                  ),
                ),
              );
        for (final page in <String, Widget>{
          'main': const Scaffold(body: SettingsPage()),
          'haptics': const HapticSettingsPage(),
          'playback': const PlaybackPreferencesPage(),
          'signer': const QishuiSignerSettingsPage(),
          'history': const MusicReleaseHistoryPage(),
        }.entries) {
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: fixture.container,
              child: MaterialApp(
                theme: previewTheme,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    disableAnimations: true,
                    textScaler: TextScaler.linear(spec.scale),
                  ),
                  child: GlassRenderingModeScope(
                    mode: GlassRenderingMode.fullGlass,
                    child: RepaintBoundary(key: uiFixCaptureKey, child: child),
                  ),
                ),
                home: page.value,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(AppleSettingsScope), findsWidgets);
          if (page.key != 'main') {
            expect(find.byType(AppleSettingsNavigation), findsOneWidget);
          }
          await captureUiFix(
            tester,
            '243-${page.key}-${spec.width}-${spec.scale}-${spec.dark}-${spec.pack.name}',
          );
          expect(tester.takeException(), isNull, reason: '${page.key} $spec');
        }
      },
    );
  }
}
