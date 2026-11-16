import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/app_update/app_update_providers.dart';
import 'package:mesting_music/features/app_update/domain/app_update_models.dart';
import 'package:mesting_music/features/settings/presentation/settings_page.dart';
import 'package:mesting_music/features/themes/app_theme.dart';
import 'package:mesting_music/features/themes/music_theme_preset.dart';

import 'support/personal_profile_fixture.dart';

class _ProgressUpdates extends AppUpdateController {
  @override
  AppUpdateState build() =>
      const AppUpdateState(phase: AppUpdatePhase.downloading, totalBytes: 1000);
  void advance(int bytes) => state = state.copyWith(receivedBytes: bytes);
}

void main() {
  setUpAll(LiquidGlassWidgets.initialize);
  testWidgets(
    'update progress rebuilds its setting row without rebuilding the settings page',
    (tester) async {
      final fixture = (await tester.runAsync(
        () => PersonalProfileFixture.create(
          extraOverrides: [
            appUpdateControllerProvider.overrideWith(_ProgressUpdates.new),
            appVersionProvider.overrideWith(
              (ref) async => const AppVersionInfo(
                packageName: 'com.mesting.music',
                versionName: '1.1.13',
                versionCode: 134,
              ),
            ),
          ],
        ),
      ))!;
      addTearDown(() async {
        debugOnRebuildDirtyWidget = null;
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(fixture.dispose);
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fixture.container,
          child: MaterialApp(
            theme: buildMestingTheme(musicThemePresetById('classic')),
            home: const Scaffold(body: SettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      var pageBuilds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is SettingsPage) pageBuilds++;
      };
      final updater =
          fixture.container.read(appUpdateControllerProvider.notifier)
              as _ProgressUpdates;
      for (var frame = 1; frame <= 60; frame++) {
        updater.advance(frame * 10);
        await tester.pump(const Duration(microseconds: 8333));
      }
      debugOnRebuildDirtyWidget = null;
      debugPrint(
        'PERF243_SETTINGS ${jsonEncode({'updates': 60, 'wholePageBuilds': pageBuilds})}',
      );
      if (const bool.fromEnvironment('PERF243_ASSERT_OPTIMIZED')) {
        expect(pageBuilds, 0);
      }
      // The offscreen row must still display the most recent state when revealed.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings-check-update')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('正在下载新版本 60%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
