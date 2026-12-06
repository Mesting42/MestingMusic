import 'package:mesting_music/features/auth/presentation/entry_glass.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/app/windows/desktop_search_field.dart';
import 'package:mesting_music/app/windows/desktop_window_chrome.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/presentation/desktop_platform_switch.dart';
import 'package:mesting_music/shared/widgets/music_activity_indicator.dart';

import 'support/release_151_qa.dart';

const _windows = TargetPlatformVariant({TargetPlatform.windows});

void main() {
  setUpAll(initialize151QA);
  for (final (size, scale, dark) in [
    (const Size(1266, 713), 1.0, false),
    (const Size(560, 650), 1.25, true),
  ]) {
    testWidgets(
      'Windows platform selection and background at ${size.width}',
      (tester) async {
        tester.view.devicePixelRatio = scale;
        tester.view.physicalSize = size * scale;
        addTearDown(tester.view.reset);

        MusicPlatform? selected;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme151(dark),
            home: capture151Builder(
              DesktopWindowChrome(
                style: DesktopCaptionStyle.windows,
                integrated: true,
                child: DesktopPlatformSwitch(
                  active: MusicPlatform.netease,
                  target: null,
                  busy: false,
                  feedback: const [],
                  onSelect: (platform) => selected = platform,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final current = find.byKey(const ValueKey('platform-switch-current'));
        final kugou = find.byKey(const ValueKey('platform-switch-kugou'));
        final qishui = find.byKey(const ValueKey('platform-switch-qishui'));
        expect(find.text('当前平台'), findsOneWidget);
        expect(tester.getTopLeft(find.byType(EntryGlassBackdrop)).dy, 0);
        expect(
          tester.getRect(current).bottom,
          lessThan(tester.getRect(kugou).top),
        );
        if (dark) {
          expect(
            tester.getRect(kugou).bottom,
            lessThan(tester.getRect(qishui).top),
          );
        } else {
          expect(tester.getRect(kugou).top, tester.getRect(qishui).top);
          expect(
            tester.getRect(kugou).right,
            lessThan(tester.getRect(qishui).left),
          );
        }
        if (capture151) {
          final context = tester.element(find.byType(DesktopPlatformSwitch));
          await tester.runAsync(() async {
            for (final platform in MusicPlatform.values) {
              await precacheImage(
                AssetImage('assets/images/platform-${platform.name}.jpg'),
                context,
              );
            }
          });
          await tester.pump();
        }
        await shot151(
          tester,
          dark ? 'platform-switch-narrow-dark' : 'platform-switch-light',
        );
        await tester.tap(qishui);
        await tester.pump();
        expect(selected, MusicPlatform.qishui);
        expect(tester.takeException(), isNull);
      },
      variant: _windows,
    );
  }

  testWidgets('Windows search uses the same submit colors in both themes', (
    tester,
  ) async {
    final input = TextEditingController(text: '音乐');
    final focus = FocusNode();
    addTearDown(input.dispose);
    addTearDown(focus.dispose);
    String? submitted;
    for (final dark in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme151(dark),
          home: Scaffold(
            body: DesktopSearchField(
              controller: input,
              focus: focus,
              hint: '搜索歌曲',
              capsule: true,
              onSubmitted: (query) => submitted = query,
            ),
          ),
        ),
      );
      final submit = find.widgetWithText(IconButton, '搜索');
      final iconButton = tester.widget<IconButton>(
        submit.evaluate().isEmpty
            ? find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == '搜索',
              )
            : submit,
      );
      expect(
        iconButton.style?.backgroundColor?.resolve({}),
        const Color(0xff005aca),
      );
      expect(iconButton.style?.foregroundColor?.resolve({}), Colors.white);
    }
    await tester.tap(find.byTooltip('搜索'));
    expect(submitted, '音乐');
    await tester.pumpWidget(const SizedBox());
  }, variant: _windows);

  testWidgets('Windows waiting animation is the Cupertino tick spinner', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MusicActivityIndicator.windows(label: '正在生成登录二维码'),
        ),
      ),
    );
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  }, variant: _windows);
}
