import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_profile_background.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_profile_masthead.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_composer.dart';

import 'support/release_152_qa.dart';
import 'support/ui_fix_capture.dart';

void main() {
  setUpAll(initialize151QA);
  setUpAll(initializeUiFixCapture);
  for (final height in [700.0, 914.0]) {
    for (final dark in [false, true]) {
      testWidgets('profile and expression panel fit $height dark=$dark', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(390, height);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const user = KugouContact(id: '50001', name: '合成听友');
        await tester.pumpWidget(
          MaterialApp(
            theme: theme152(dark),
            builder: (_, child) =>
                RepaintBoundary(key: uiFixCaptureKey, child: child!),
            home: Scaffold(
              body: ListView(
                padding: EdgeInsets.zero,
                children: [
                  KugouProfileMasthead(
                    user: user,
                    profile: const KugouSocialProfile(user, {
                      'fans': 22,
                      'follows': 786,
                      'hvisitors': 616,
                      'follow_visible': 0,
                    }),
                    // The host fixture supplies local artwork so pixel QA is
                    // independent of a remote user's CDN or account permissions.
                    background: const KugouProfileBackground(
                      image: 'assets/images/playlists/explore-24.jpg',
                    ),
                    actions: [
                      TextButton(onPressed: () {}, child: const Text('聊天')),
                      TextButton(onPressed: () {}, child: const Text('关注')),
                    ],
                  ),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Padding(padding: EdgeInsets.all(14), child: Text('主页')),
                      Padding(padding: EdgeInsets.all(14), child: Text('动态')),
                    ],
                  ),
                  const KugouProfileEmpty(),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('22 粉丝'), findsOneWidget);
        expect(find.text('786 关注'), findsOneWidget);
        expect(find.text('616 访客'), findsOneWidget);
        expect(find.text('暂无数据'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await captureUiFix(tester, '142-profile-$height-$dark');
        final input = TextEditingController();
        await tester.pumpWidget(
          MaterialApp(
            theme: theme152(dark),
            builder: (_, child) =>
                RepaintBoundary(key: uiFixCaptureKey, child: child!),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: KugouChatComposer(
                  controller: input,
                  sending: false,
                  onSend: () {},
                  hintText: '发私信',
                  keyboardVisible: false,
                  onImage: () {},
                  onSong: () {},
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byTooltip('表情'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await captureUiFix(tester, '142-emoji-$height-$dark');
        await tester.pumpWidget(const SizedBox.shrink());
        input.dispose();
      });
    }
  }
}
