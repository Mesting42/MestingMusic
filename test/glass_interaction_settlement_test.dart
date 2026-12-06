import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/themes/glass_interaction.dart';

void main() {
  testWidgets('confirmed endpoint restores without another quiet timer', (
    tester,
  ) async {
    final activity = GlassInteraction();
    addTearDown(activity.dispose);
    final menu = Object();
    activity.setMoving(menu, true);
    expect(activity.value, isTrue);
    activity.finishPresentation(menu);
    expect(activity.value, isFalse);
    await tester.pump(GlassInteraction.quietPeriod);
    expect(activity.value, isFalse);
  });

  testWidgets('another moving owner prevents premature glass restoration', (
    tester,
  ) async {
    final activity = GlassInteraction();
    addTearDown(activity.dispose);
    final menu = Object(), page = Object();
    activity.setMoving(menu, true);
    activity.setMoving(page, true);
    activity.finishPresentation(menu);
    expect(activity.value, isTrue);
    activity.setMoving(page, false);
    await tester.pump(const Duration(milliseconds: 95));
    expect(activity.value, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    expect(activity.value, isFalse);
  });

  testWidgets('late or duplicate completion cannot cancel a quiet lease', (
    tester,
  ) async {
    final activity = GlassInteraction();
    addTearDown(activity.dispose);
    final menu = Object();
    activity.setMoving(menu, true);
    activity.setMoving(menu, false);
    activity.finishPresentation(menu);
    activity.finishPresentation(Object());
    expect(activity.value, isTrue);
    await tester.pump(GlassInteraction.quietPeriod);
    expect(activity.value, isFalse);
  });

  testWidgets('reopening immediately reacquires the same presentation', (
    tester,
  ) async {
    final activity = GlassInteraction();
    addTearDown(activity.dispose);
    final menu = Object();
    activity.setMoving(menu, true);
    activity.finishPresentation(menu);
    activity.setMoving(menu, true);
    await tester.pump(const Duration(milliseconds: 150));
    expect(activity.value, isTrue);
    activity.finishPresentation(menu);
    expect(activity.value, isFalse);
  });

  testWidgets('scroll expiration still owns both quiet stages', (tester) async {
    final activity = GlassInteraction();
    addTearDown(activity.dispose);
    final menu = Object();
    late BuildContext scrollContext;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          scrollContext = context;
          return const SizedBox.shrink();
        },
      ),
    );
    final metrics = FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 1000,
      pixels: 100,
      viewportDimension: 400,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1,
    );
    activity.observeScroll(
      ScrollUpdateNotification(
        metrics: metrics,
        context: scrollContext,
        scrollDelta: 10,
      ),
    );
    activity.setMoving(menu, true);
    activity.finishPresentation(menu);
    await tester.pump(const Duration(milliseconds: 145));
    expect(activity.value, isTrue);
    await tester.pump(const Duration(milliseconds: 47));
    expect(activity.value, isFalse);
  });

  testWidgets('build-phase completion publishes only the final ownership', (
    tester,
  ) async {
    final activity = GlassInteraction();
    addTearDown(activity.dispose);
    final menu = Object();
    activity.setMoving(menu, true);
    final changes = <bool>[];
    activity.addListener(() => changes.add(activity.value));
    await tester.pumpWidget(
      Builder(
        builder: (_) {
          activity.finishPresentation(menu);
          activity.setMoving(menu, true);
          return const SizedBox.shrink();
        },
      ),
    );
    expect(activity.value, isTrue);
    expect(changes, isEmpty);
    expect(tester.takeException(), isNull);
    activity.finishPresentation(menu);
    expect(changes, [false]);
  });

  testWidgets('queued completion remains safe after disposal', (tester) async {
    final activity = GlassInteraction();
    final menu = Object();
    activity.setMoving(menu, true);
    await tester.pumpWidget(
      Builder(
        builder: (_) {
          activity.finishPresentation(menu);
          activity.dispose();
          return const SizedBox.shrink();
        },
      ),
    );
    activity.finishPresentation(menu);
    await tester.pump(GlassInteraction.quietPeriod);
    expect(tester.takeException(), isNull);
  });
}
