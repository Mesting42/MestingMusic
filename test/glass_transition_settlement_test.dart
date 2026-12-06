import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/themes/glass_interaction.dart';
import 'package:mesting_music/shared/widgets/beta_root_tab_viewport.dart';

void main() {
  testWidgets('retargeted Tabs retain their ordinary quiet policy', (
    tester,
  ) async {
    final activity = GlassInteraction();
    final selection = ValueNotifier(0);
    addTearDown(activity.dispose);
    addTearDown(selection.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GlassInteractionScope(
          controller: activity,
          child: ValueListenableBuilder<int>(
            valueListenable: selection,
            builder: (_, index, _) => BetaRootTabViewport(
              index: index,
              children: const [
                SizedBox.expand(),
                SizedBox.expand(),
                SizedBox.expand(),
              ],
            ),
          ),
        ),
      ),
    );
    selection.value = 1;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(activity.value, isTrue);
    selection.value = 2;
    await tester.pump();
    expect(activity.value, isTrue);
    await tester.pumpAndSettle(const Duration(milliseconds: 8));
    expect(activity.value, isTrue);
    await tester.pump(GlassInteraction.quietPeriod);
    expect(activity.value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'route endpoints restore through forward and reverse controllers',
    (tester) async {
      final activity = GlassInteraction();
      final motion = AnimationController(
        vsync: tester,
        duration: const Duration(milliseconds: 200),
      );
      addTearDown(activity.dispose);
      addTearDown(motion.dispose);
      await tester.pumpWidget(
        GlassInteractionScope(
          controller: activity,
          child: GlassTransitionActivity(
            animation: motion,
            finishAtEndpoint: true,
            child: const SizedBox.shrink(),
          ),
        ),
      );
      motion.forward();
      expect(activity.value, isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 201));
      expect(motion.status, AnimationStatus.completed);
      expect(activity.value, isFalse);
      motion.reverse();
      expect(activity.value, isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 201));
      expect(motion.status, AnimationStatus.dismissed);
      expect(activity.value, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a reversed route does not clear another owner', (tester) async {
    final activity = GlassInteraction();
    final motion = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 200),
    );
    addTearDown(activity.dispose);
    addTearDown(motion.dispose);
    final scroll = Object();
    await tester.pumpWidget(
      GlassInteractionScope(
        controller: activity,
        child: GlassTransitionActivity(
          animation: motion,
          finishAtEndpoint: true,
          child: const SizedBox.shrink(),
        ),
      ),
    );
    motion.forward();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    motion.reverse();
    activity.setMoving(scroll, true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(motion.isDismissed, isTrue);
    expect(activity.value, isTrue);
    activity.setMoving(scroll, false);
    await tester.pump(const Duration(milliseconds: 95));
    expect(activity.value, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    expect(activity.value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an interrupted unmounted route retains ordinary quiet cleanup', (
    tester,
  ) async {
    final activity = GlassInteraction();
    final motion = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 200),
    );
    addTearDown(activity.dispose);
    addTearDown(motion.dispose);
    await tester.pumpWidget(
      GlassInteractionScope(
        controller: activity,
        child: GlassTransitionActivity(
          animation: motion,
          finishAtEndpoint: true,
          child: const SizedBox.shrink(),
        ),
      ),
    );
    motion.forward();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    motion.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(activity.value, isTrue);
    await tester.pump(GlassInteraction.quietPeriod);
    expect(activity.value, isFalse);
  });
}
