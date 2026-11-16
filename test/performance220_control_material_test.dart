import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/auth/beta_entry_flow.dart';
import 'package:mesting_music/features/auth/presentation/beta_entry_coordinator.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_control_material.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';

class _EmptyAccount extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => null;
}

class _PaintCounter extends CustomPainter {
  int paints = 0;
  @override
  void paint(Canvas canvas, Size size) {
    paints++;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.orange);
  }

  @override
  bool shouldRepaint(_PaintCounter oldDelegate) => true;
}

void main() {
  setUpAll(LiquidGlassWidgets.initialize);

  for (final mode in GlassRenderingMode.values) {
    testWidgets(
      'opaque entry suspends underlay painting and retains its element in $mode',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'mesting_user_agreement_accepted_v1': true,
          'mesting_privacy_policy_accepted_v1': true,
        });
        final preferences = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            platformAccountProvider.overrideWith(_EmptyAccount.new),
          ],
        );
        final counter = _PaintCounter();
        const key = ValueKey('retained-underlay');
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: GlassRenderingModeScope(
                mode: mode,
                child: BetaEntryCoordinator(
                  child: SizedBox.expand(
                    key: key,
                    child: CustomPaint(painter: counter),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        final retained = tester.element(find.byKey(key, skipOffstage: false));
        expect(counter.paints, 0);
        await container.read(betaEntryFlowProvider.notifier).finish();
        await tester.pump();
        expect(counter.paints, greaterThan(0));
        expect(tester.element(find.byKey(key)), same(retained));
        final previousPaints = counter.paints;
        await container.read(betaEntryFlowProvider.notifier).welcome();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(counter.paints, previousPaints);
        expect(
          tester.element(find.byKey(key, skipOffstage: false)),
          same(retained),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      },
    );
  }

  testWidgets(
    'uniform controls need no backdrop filter and keep tap semantics',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BetaControlMaterial.uniform(
              child: Column(
                children: [
                  BetaGlassButton(
                    label: '继续登录',
                    blue: true,
                    onPressed: () => taps++,
                    child: const Text('继续登录'),
                  ),
                  const BetaGlassField(child: TextField()),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      await tester.tap(find.text('继续登录'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changing material and theme preserves field text and selection',
    (tester) async {
      final controller = TextEditingController(text: '保留输入');
      controller.selection = const TextSelection(
        baseOffset: 1,
        extentOffset: 3,
      );
      Widget app(bool live, Brightness brightness) {
        final field = BetaGlassField(child: TextField(controller: controller));
        return MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: live
                ? BetaControlMaterial.live(child: field)
                : BetaControlMaterial.uniform(child: field),
          ),
        );
      }

      await tester.pumpWidget(app(false, Brightness.light));
      await tester.pumpWidget(app(true, Brightness.dark));
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.text, '保留输入');
      expect(
        controller.selection,
        const TextSelection(baseOffset: 1, extentOffset: 3),
      );
      await tester.pumpWidget(app(false, Brightness.dark));
      expect(find.byType(BackdropFilter), findsNothing);
      expect(controller.text, '保留输入');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );
}
