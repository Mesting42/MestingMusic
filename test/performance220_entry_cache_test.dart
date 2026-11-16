import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/shared/widgets/beta_control_material.dart';
import 'package:mesting_music/shared/widgets/beta_entry_transition_cache.dart';
import 'package:mesting_music/shared/widgets/beta_page_motion.dart';

void main() {
  testWidgets(
    'entry cache releases for keyboard changes and interrupted return',
    (tester) async {
      final keyboard = ValueNotifier<double>(0);
      final navigator = GlobalKey<NavigatorState>();
      final text = TextEditingController(text: '尚未提交');
      text.selection = const TextSelection.collapsed(offset: 2);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (context, child) => ValueListenableBuilder<double>(
            valueListenable: keyboard,
            builder: (context, value, _) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(viewInsets: EdgeInsets.only(bottom: value)),
              child: child!,
            ),
          ),
          home: const BetaControlMaterial.uniform(
            child: BetaEntryTransitionCache(
              cacheIncoming: false,
              child: Scaffold(body: Text('欢迎')),
            ),
          ),
        ),
      );
      await tester.pump();
      final route = betaContentRoute<void>(
        BetaControlMaterial.uniform(
          child: BetaEntryTransitionCache(
            child: Scaffold(body: TextField(controller: text)),
          ),
        ),
      );
      navigator.currentState!.push(route);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(
        tester
            .widgetList<SnapshotWidget>(find.byType(SnapshotWidget))
            .any((widget) => widget.controller.allowSnapshotting),
        isTrue,
      );
      keyboard.value = 300;
      await tester.pump();
      expect(
        tester
            .widgetList<SnapshotWidget>(find.byType(SnapshotWidget))
            .every((widget) => !widget.controller.allowSnapshotting),
        isTrue,
      );
      expect(text.text, '尚未提交');
      expect(text.selection.baseOffset, 2);
      keyboard.value = 0;
      await tester.pump();
      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('欢迎'), findsOneWidget);
      expect(
        tester
            .widgetList<SnapshotWidget>(find.byType(SnapshotWidget))
            .every((widget) => !widget.controller.allowSnapshotting),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      text.dispose();
      keyboard.dispose();
    },
  );
}
