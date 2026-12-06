import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/core/platform/distribution_channel.dart';
import 'package:mesting_music/features/experience/presentation/player_dismiss_motion.dart';
import 'package:mesting_music/features/player/presentation/now_playing_route.dart';
import 'package:mesting_music/features/player/presentation/now_playing_transition.dart';
import 'package:mesting_music/shared/widgets/beta_page_motion.dart';

void main() {
  test('return transition restores the page while the vinyl is shrinking', () {
    expect(nowPlayingUnderlayOpacity(1), 0);
    expect(nowPlayingUnderlayOpacity(0), 1);
    expect(
      nowPlayingUnderlayOpacity(.4),
      greaterThan(nowPlayingUnderlayOpacity(.7)),
    );
    expect(
      nowPlayingUnderlayOpacity(.2),
      greaterThan(nowPlayingUnderlayOpacity(.4)),
    );
  });

  test('player foreground and destination page never overlap', () {
    expect(nowPlayingForegroundOpacity(nowPlayingContentHandoffProgress), 0);
    expect(nowPlayingUnderlayOpacity(nowPlayingContentHandoffProgress), 0);

    for (var step = 0; step <= 100; step += 1) {
      final progress = step / 100;
      final foreground = nowPlayingForegroundOpacity(progress);
      final underlay = nowPlayingUnderlayOpacity(progress);
      expect(
        foreground > 0 && underlay > 0,
        isFalse,
        reason: 'route progress $progress paints both page contents',
      );
    }
  });

  test('return transition settles transform and blur without overshoot', () {
    expect(nowPlayingUnderlayScale(1), closeTo(.985, .0001));
    expect(nowPlayingUnderlayScale(0), 1);
    expect(nowPlayingUnderlayOffset(1), closeTo(8, .0001));
    expect(nowPlayingUnderlayOffset(0), 0);
    expect(nowPlayingUnderlayBlurSigma(1), closeTo(2.4, .0001));
    expect(nowPlayingUnderlayBlurSigma(0), 0);
  });

  test('route and vinyl use one coordinated timeline', () {
    expect(nowPlayingTransitionDuration, const Duration(milliseconds: 480));
    expect(nowPlayingReverseTransitionDuration, nowPlayingTransitionDuration);
  });

  testWidgets(
    'Windows room artwork moves from mini to full and back without a duplicate',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      const coverKey = ValueKey('test-room-artwork');
      Widget cover(double side) => DesktopTogetherCover(
        trackId: 'shared-track',
        child: SizedBox.square(
          key: coverKey,
          dimension: side,
          child: const ColoredBox(color: Colors.deepPurple),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const ColoredBox(color: Colors.black),
        ),
      );
      final nav = navigator.currentState!;
      const miniRect = Rect.fromLTWH(180, 150, 440, 280);
      unawaited(
        nav.push(
          PageRouteBuilder<void>(
            opaque: false,
            transitionDuration: Duration.zero,
            pageBuilder: (_, _, _) => Center(
              child: SizedBox(
                width: miniRect.width,
                height: miniRect.height,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(26),
                    child: cover(120),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final art = find.byKey(coverKey);
      final mini = tester.getRect(art);
      unawaited(
        nav.push(
          NowPlayingTransitionPage(
            desktopExpansionFrom: miniRect,
            child: Align(alignment: Alignment.centerLeft, child: cover(250)),
          ).createRoute(navigator.currentContext!),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 145));
      expect(art, findsOneWidget);
      final opening = tester.getRect(art);
      expect(opening.width, inExclusiveRange(120, 250));
      expect(opening.left, inExclusiveRange(0, mini.left));
      await tester.pumpAndSettle();
      expect(tester.getRect(art).width, 250);
      nav.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 115));
      expect(art, findsOneWidget);
      expect(tester.getRect(art).width, inExclusiveRange(120, 250));
      await tester.pumpAndSettle();
      expect(tester.getRect(art), mini);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  if (DistributionChannel.isBeta) {
    testWidgets('player reveals only the exposed strip of the retained page', (
      tester,
    ) async {
      final navigation = GlobalKey<NavigatorState>();
      const underlay = ValueKey('player-underlay-probe');
      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            key: navigation,
            pages: const [
              BetaRootTransitionPage<void>(
                child: RepaintBoundary(
                  key: underlay,
                  child: ColoredBox(color: Colors.blue),
                ),
              ),
            ],
            onDidRemovePage: (_) {},
          ),
        ),
      );
      final retained = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(underlay),
      );
      expect(retained.debugLayer?.attached, isTrue);

      final clipFinder = find.byKey(
        const ValueKey('beta-player-underlay-clip'),
      );
      Rect visibleStrip() {
        final region = tester.renderObject<RenderClipRect>(clipFinder);
        return region.clipper!.getClip(region.size);
      }

      final route = const NowPlayingTransitionPage(
        child: ColoredBox(color: Colors.red),
      ).createRoute(navigation.currentContext!);
      unawaited(navigation.currentState!.push(route));
      await tester.pumpAndSettle();
      expect(retained.debugLayer?.attached, isTrue);
      expect(visibleStrip(), Rect.zero);

      final motion = (route as PlayerDismissRoute).playerDismissMotion;
      motion.update(80, 600);
      await tester.pump();
      final underlayHeight = tester.getSize(clipFinder).height;
      expect(
        visibleStrip().height,
        closeTo(
          motion.progress * underlayHeight + 1 / tester.view.devicePixelRatio,
          .001,
        ),
      );
      expect(retained.debugLayer?.attached, isTrue);

      unawaited(
        motion.finish(
          speed: 0,
          height: 600,
          cancelled: true,
          onDismiss: () => fail('Cancelling cannot pop the player'),
        ),
      );
      await tester.pumpAndSettle();
      expect(visibleStrip(), Rect.zero);

      navigation.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(visibleStrip().height, greaterThan(0));
      expect(visibleStrip().height, lessThan(underlayHeight));
      await tester.pumpAndSettle();
      expect(clipFinder, findsNothing);
      expect(tester.renderObject(find.byKey(underlay)), same(retained));
    });
  }
}
