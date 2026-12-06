import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/discovery_startup_cache.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_home_visit.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_pages.dart';
import 'package:mesting_music/features/auth/beta_account_choice.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/shared/widgets/beta_entrance_readiness.dart';
import 'package:mesting_music/shared/widgets/beta_page_motion.dart';
import 'package:mesting_music/shared/widgets/beta_root_tab_viewport.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Accounts extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => const PlatformSession(
    userId: 'synthetic',
    token: 'synthetic',
    platform: MusicPlatform.netease,
  );
  void selectForTest() => state = const AsyncData(
    PlatformSession(
      userId: 'other-synthetic',
      token: 'synthetic',
      platform: MusicPlatform.kugou,
    ),
  );
}

class _Mount extends StatefulWidget {
  const _Mount(this.onMount);
  final VoidCallback onMount;
  @override
  State<_Mount> createState() => _MountState();
}

class _MountState extends State<_Mount> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => const Text('prepared catalog');
}

void main() {
  testWidgets(
    'shared route exit completes the home visit without a second slide',
    (tester) async {
      final container = ProviderContainer();
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(navigatorKey: navigator, home: const SizedBox()),
        ),
      );
      final root = betaContentRoute<void>(
        Consumer(
          builder: (context, ref, _) {
            final visit = ref.watch(platformHomeVisitProvider);
            return PlatformRootSurface(
              key: ValueKey(visit),
              home: true,
              child: Builder(
                builder: (context) => Center(
                  child: Text(
                    BetaEntranceReadiness.of(context) ? 'ready' : 'waiting',
                  ),
                ),
              ),
            );
          },
        ),
      );
      unawaited(navigator.currentState!.push(root));
      await tester.pumpAndSettle();
      final selector = betaContentRoute<void>(
        const Center(child: Text('selector')),
      );
      unawaited(navigator.currentState!.push(selector));
      await tester.pumpAndSettle();
      expect(selector.hasSharedParentMotion, isTrue);
      final visits = container.read(platformHomeVisitProvider.notifier);
      visits.begin(DiscoveryStartupCache(), handoff: selector.animation);
      await tester.pump();
      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(visits.pending, isTrue);
      final during = tester.getCenter(find.text('waiting'));
      expect(during.dx, lessThan(400));
      await tester.pump(const Duration(milliseconds: 161));
      await tester.pump();
      expect(visits.pending, isFalse);
      expect(tester.getCenter(find.text('ready')).dx, closeTo(400, 1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );

  testWidgets(
    'a platform change prepares the selected root and defers retained roots',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        BetaAccountChoiceController.preferenceKey: 'netease',
      });
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          platformAccountProvider.overrideWith(_Accounts.new),
        ],
      );
      final selectedTab = ValueNotifier(0);
      addTearDown(selectedTab.dispose);
      final mounts = [0, 0];
      final roots = [
        QishuiRootSwitch(
          root: QishuiRoot.discover,
          child: _Mount(() => mounts[0]++),
        ),
        QishuiRootSwitch(
          root: QishuiRoot.mine,
          child: _Mount(() => mounts[1]++),
        ),
      ];
      await container.read(platformAccountProvider.future);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ValueListenableBuilder<int>(
              valueListenable: selectedTab,
              builder: (context, selected, child) => Stack(
                fit: StackFit.expand,
                children: [
                  for (var index = 0; index < roots.length; index++)
                    Offstage(
                      offstage: selected != index,
                      child: BetaTabVisibility(
                        visible: false,
                        selected: selected == index,
                        child: roots[index],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(mounts, [1, 0]);
      selectedTab.value = 1;
      await tester.pumpAndSettle();
      selectedTab.value = 0;
      await tester.pumpAndSettle();
      expect(mounts, [1, 1]);
      final gate = container.read(platformPresentationSwitchProvider.notifier);
      gate.hold();
      await tester.pump();
      (container.read(platformAccountProvider.notifier) as _Accounts)
          .selectForTest();
      await tester.pump();
      container
          .read(platformHomeVisitProvider.notifier)
          .begin(DiscoveryStartupCache());
      await tester.pump();
      expect(
        mounts,
        [1, 1],
        reason: 'Neither publication nor visit may build a hidden new catalog',
      );
      gate.release();
      await tester.pumpAndSettle();
      expect(mounts, [2, 1]);
      expect(find.text('prepared catalog'), findsOneWidget);
      selectedTab.value = 1;
      await tester.pumpAndSettle();
      expect(mounts, [2, 2]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    },
  );
}
