import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/app/windows/desktop_window_chrome.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/audio/media_volume_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_page.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'support/release_152_qa.dart';

const owner = PlatformSession(userId: '12345', token: 'fixture');

void main() {
  setUpAll(initialize151QA);
  for (final width in [700.0, 1268.0]) {
    testWidgets(
      'recovering room back clears macOS controls at width $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 714);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(preferences),
        mediaVolumeProvider.overrideWithBuild((_, _) => const MediaVolumeState()),
              platformAccountProvider.overrideWithBuild((_, _) => owner),
              kugouFriendListenControllerProvider.overrideWithValue(null),
            ],
            child: MaterialApp(
              theme: theme152(true),
              home: DesktopWindowChrome(
                integrated: false,
                style: DesktopCaptionStyle.macOS,
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const KugouFriendListenPage(owner),
                          ),
                        ),
                        child: const Text('打开测试房间'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开测试房间'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 200));
        final caption = tester.getRect(
          find.byKey(const ValueKey('desktop-window-controls')),
        );
        final back = tester.getRect(find.byTooltip('返回房间上一页'));
        expect(back.overlaps(caption), isFalse);
        expect(back.left, greaterThan(caption.right + 8));
        await tester.tap(find.byTooltip('返回房间上一页'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('打开测试房间'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
