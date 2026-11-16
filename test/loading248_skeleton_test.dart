import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/shared/widgets/artwork_loading_motion.dart';
import 'package:mesting_music/shared/widgets/beta_entrance_readiness.dart';
import 'package:mesting_music/shared/widgets/music_skeleton.dart';

void main() {
  testWidgets('skeletons share one clock and pause when hidden or scrolling', (
    tester,
  ) async {
    final ready = ValueNotifier(true);
    addTearDown(ready.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: ready,
          builder: (_, value, child) =>
              BetaEntranceReadiness(ready: value, child: child!),
          child: const Scaffold(
            body: ArtworkLoadingScope(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    MusicSkeletonRows(count: 12),
                    MusicSkeletonCovers(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 281));
    expect(tester.hasRunningAnimations, isTrue);
    expect(tester.binding.transientCallbackCount, 1);
    await tester.pump(const Duration(milliseconds: 1601));
    await tester.pump(const Duration(milliseconds: 281));
    expect(tester.hasRunningAnimations, isTrue);
    expect(tester.binding.transientCallbackCount, 1);
    ready.value = false;
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.binding.hasScheduledFrame, isFalse);
    ready.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 281));
    expect(tester.hasRunningAnimations, isTrue);
    final gesture = await tester.startGesture(const Offset(100, 400));
    await gesture.moveBy(const Offset(0, -100));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.hasRunningAnimations, isFalse);
    await gesture.up();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'eight-second timeout retries and returns to static placeholders',
    (tester) async {
      var retries = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MusicSkeletonLoading(
              label: '推荐歌单',
              onRetry: () => retries++,
              child: const MusicSkeletonRows(count: 3, animated: false),
            ),
          ),
        ),
      );
      expect(find.byType(MusicSkeletonRows), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('推荐歌单加载超时，点击重试'), findsOneWidget);
      await tester.tap(find.byType(TextButton));
      await tester.pump();
      expect(retries, 1);
      expect(find.byType(MusicSkeletonRows), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
