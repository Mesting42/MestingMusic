import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/app/windows/desktop_window_chrome.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/experience/presentation/desktop_fullscreen_cover.dart';
import 'package:mesting_music/features/experience/presentation/desktop_player_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'comments preserve the artwork and scroll without a scrollbar',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1260, 710);
      addTearDown(tester.view.reset);
      const artwork = ValueKey('album');
      const transport = ValueKey('transport');
      final position = ScrollController();
      addTearDown(position.dispose);

      Widget player({bool comments = false}) => MaterialApp(
        home: Scaffold(
          body: DesktopPlayerLayout(
            toolbar: const Text('播放器'),
            artwork: const ColoredBox(key: artwork, color: Colors.indigo),
            metadata: const Text('歌曲'),
            seekBar: const SizedBox(height: 28),
            transport: const SizedBox(key: transport, height: 40),
            detail: comments
                ? ListView.builder(
                    controller: position,
                    itemCount: 25,
                    itemBuilder: (_, index) =>
                        SizedBox(height: 72, child: Text('评论 $index')),
                  )
                : const Text('歌词'),
            detailSwitch: const Text('切换'),
            showCompactDetail: comments,
            commentsSelected: comments,
          ),
        ),
      );

      await tester.pumpWidget(player());
      final albumBounds = tester.getRect(find.byKey(artwork));
      final transportBounds = tester.getRect(find.byKey(transport));
      await tester.pumpWidget(player(comments: true));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(artwork)), albumBounds);
      expect(tester.getRect(find.byKey(transport)), transportBounds);
      expect(find.text('歌词'), findsNothing);
      expect(find.text('评论 0'), findsOneWidget);
      expect(find.byType(RawScrollbar), findsNothing);
      final list = find.byType(ListView);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: tester.getCenter(list),
          scrollDelta: const Offset(0, 180),
        ),
      );
      await tester.pumpAndSettle();
      expect(position.offset, greaterThan(0));
      await tester.pumpWidget(player());
      await tester.pumpAndSettle();
      expect(find.text('歌词'), findsOneWidget);
      expect(tester.getRect(find.byKey(artwork)), albumBounds);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('exit only remembers an accepted choice', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final navigator = GlobalKey<NavigatorState>();
    const channel = MethodChannel('com.mesting.music/window_chrome');
    final commands = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      commands.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const skip = 'desktop.window.skipExitPrompt';
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => DesktopWindowChrome(
          navigatorKey: navigator,
          preferences: prefs,
          integrated: true,
          child: child!,
        ),
        home: const Scaffold(body: Text('Player')),
      ),
    );
    final close = find.bySemanticsLabel('关闭窗口');
    await tester.tap(close);
    await tester.pumpAndSettle();
    final exit = find.widgetWithText(FilledButton, '退出');
    final color = tester.widget<FilledButton>(exit).style?.backgroundColor;
    expect(color?.resolve({}), const Color(0xFFFF453A));
    await tester.tap(find.text('不再提示'));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(prefs.getBool(skip), isNull);
    expect(commands, isNot(contains('close')));

    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      false,
    );
    await tester.tap(find.text('不再提示'));
    await tester.tap(exit);
    await tester.pumpAndSettle();
    expect(prefs.getBool(skip), true);
    expect(commands.where((name) => name == 'close'), hasLength(1));

    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(exit, findsNothing);
    expect(commands.where((name) => name == 'close'), hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'fullscreen cover starts disabled and persists the selected value',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer makeContainer() => ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      final first = makeContainer();
      expect(first.read(desktopFullscreenCoverProvider), false);
      await first.read(desktopFullscreenCoverProvider.notifier).toggle();
      first.dispose();
      final second = makeContainer();
      addTearDown(second.dispose);
      expect(second.read(desktopFullscreenCoverProvider), true);
    },
  );
}
