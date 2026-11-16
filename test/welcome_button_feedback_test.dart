import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/auth/presentation/beta_welcome_page.dart';
import 'package:mesting_music/features/legal/presentation/disclaimer_dialog.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_login_options_page.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';

class Pushes extends NavigatorObserver {
  int count = 0;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) count++;
  }
}

void main() {
  setUpAll(LiquidGlassWidgets.initialize);
  for (final platform in [
    MusicPlatform.netease,
    MusicPlatform.qishui,
    MusicPlatform.kugou,
  ]) {
    testWidgets(
      '$platform navigation locks interaction without recoloring sibling buttons',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          userAgreementAcceptedPreferenceKey: true,
          privacyPolicyAcceptedPreferenceKey: true,
        });
        final prefs = await SharedPreferences.getInstance(),
            observer = Pushes();
        final navigator = GlobalKey<NavigatorState>();
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
            child: MaterialApp(
              navigatorKey: navigator,
              navigatorObservers: [observer],
              home: const BetaWelcomePage(),
            ),
          ),
        );
        await tester.pump();
        final target = find.byKey(ValueKey('welcome-${platform.name}-login'));
        await tester.ensureVisible(target);
        await tester.pump(const Duration(milliseconds: 400));
        final originalBlue = tester.widget<BetaGlassButton>(
          find.byKey(const ValueKey('welcome-kugou-login')),
        );
        expect(originalBlue.blue, isTrue);
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(observer.count, 1);
        expect(
          tester
              .widget<PlatformLoginOptionsPage>(
                find.byType(PlatformLoginOptionsPage),
              )
              .platform,
          platform,
        );
        for (final p in MusicPlatform.values) {
          final button = tester.widget<BetaGlassButton>(
            find.byKey(
              ValueKey('welcome-${p.name}-login'),
              skipOffstage: false,
            ),
          );
          expect(button.onPressed, isNotNull);
          expect(button.interactionEnabled, isFalse);
          expect(button.blue, p == MusicPlatform.kugou);
        }
        // A callback retained before the rebuild must also respect the route lock.
        originalBlue.onPressed!();
        await tester.pump();
        expect(observer.count, 1);
        navigator.currentState!.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final blue = tester.widget<BetaGlassButton>(
          find.byKey(const ValueKey('welcome-kugou-login')),
        );
        expect(blue.blue, isTrue);
        expect(blue.interactionEnabled, isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'missing consent restores the interaction lock without pushing a page',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance(), observer = Pushes();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            navigatorObservers: [observer],
            home: const BetaWelcomePage(),
          ),
        ),
      );
      final target = find.byKey(const ValueKey('welcome-netease-login'));
      await tester.ensureVisible(target);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(observer.count, 0);
      expect(tester.widget<BetaGlassButton>(target).interactionEnabled, isTrue);
      expect(
        tester
            .widget<BetaGlassButton>(
              find.byKey(const ValueKey('welcome-kugou-login')),
            )
            .blue,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    },
  );
}
