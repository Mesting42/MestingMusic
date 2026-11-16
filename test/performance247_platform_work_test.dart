import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/retained_platform_snapshot.dart';
import 'package:mesting_music/shared/widgets/browse_presentation_activity.dart';

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async =>
      const PlatformSession(userId: 'fixture', token: 'fixture');
}

void main() {
  testWidgets('optional home refreshes yield frames and stop during a drag', (
    tester,
  ) async {
    final activity = BrowsePresentationActivity()..setVisible(false);
    addTearDown(activity.dispose);
    final calls = <int>[];
    activity.enqueue(() => calls.add(1));
    activity.enqueue(() => calls.add(2));
    await tester.pump();
    expect(calls, isEmpty);
    activity.scrolling(true);
    activity.setVisible(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, isEmpty);
    activity.scrolling(false);
    await tester.pump(const Duration(milliseconds: 95));
    expect(calls, isEmpty);
    await tester.pump(const Duration(milliseconds: 2));
    await tester.pump();
    expect(calls, contains(1));
    await tester.pumpAndSettle();
    expect(calls, [1, 2]);
  });

  testWidgets('new feed data stays retained until scroll settles', (
    tester,
  ) async {
    final activity = BrowsePresentationActivity();
    final incoming = ValueNotifier<AsyncValue<String>>(
      const AsyncData('cached'),
    );
    final container = ProviderContainer(
      overrides: [platformAccountProvider.overrideWith(_Account.new)],
    );
    await container.read(platformAccountProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: BrowsePresentationBoundary(
            activity: activity,
            child: ValueListenableBuilder<AsyncValue<String>>(
              valueListenable: incoming,
              builder: (_, value, _) => RetainedPlatformSnapshot<String>(
                value: value,
                loading: () => const Text('loading'),
                error: (_, _) => const Text('error'),
                artwork: (_) => const [],
                data: Text.new,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('cached'), findsOneWidget);
    activity.scrolling(true);
    incoming.value = const AsyncData('fresh');
    await tester.pump();
    expect(find.text('cached'), findsOneWidget);
    expect(find.text('fresh'), findsNothing);
    activity.scrolling(false);
    await tester.pump(const Duration(milliseconds: 110));
    await tester.pump();
    expect(find.text('fresh'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    activity.dispose();
    incoming.dispose();
    container.dispose();
    expect(tester.takeException(), isNull);
  });
}
