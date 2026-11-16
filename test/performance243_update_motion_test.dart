import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/app_update/presentation/centered_update_dialog.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';

void main() {
  setUpAll(LiquidGlassWidgets.initialize);
  testWidgets(
    'update motion keeps live glass outside opacity and holds the lease through reverse',
    (tester) async {
      late BuildContext entry;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                entry = context;
                return const Center(child: Text('动态背景内容'));
              },
            ),
          ),
        ),
      );
      for (var attempt = 0; attempt < 4; attempt++) {
        var completed = false;
        final future = showCenteredUpdateDialog(
          entry,
          builder: (context) => const SizedBox(
            width: 300,
            height: 360,
            child: Center(child: Text('新版本说明')),
          ),
        ).then((_) => completed = true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final glass = find.byType(BetaGlassMenuSurface);
        expect(glass, findsOneWidget);
        expect(
          find.ancestor(of: glass, matching: find.byType(FadeTransition)),
          findsNothing,
        );
        expect(
          find.ancestor(of: glass, matching: find.byType(ScaleTransition)),
          findsNothing,
        );
        expect(
          find.descendant(of: glass, matching: find.byType(FadeTransition)),
          findsOneWidget,
        );
        // Reverse before opening finishes, then start another route only after
        // its completion future reports that the previous lens is gone.
        Navigator.of(tester.element(glass)).pop();
        await tester.pump();
        expect(completed, false);
        await tester.pumpAndSettle();
        await future;
        expect(glass, findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
