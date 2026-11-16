import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/artwork_viewport_work.dart';

void main() {
  for (final mode in GlassRenderingMode.values) {
    testWidgets('visible cold work budget and completion in ${mode.name}', (
      tester,
    ) async {
      late BuildContext rowContext;
      await tester.pumpWidget(
        MaterialApp(
          home: GlassRenderingModeScope(
            mode: mode,
            child: ListView(
              children: [
                Builder(
                  builder: (context) {
                    rowContext = context;
                    return const SizedBox(height: 80);
                  },
                ),
              ],
            ),
          ),
        ),
      );
      final viewport = ArtworkViewportWork.maybeOf(
        rowContext,
        () => rowContext,
      )!;
      final queue = ArtworkWorkQueue();
      final work = [
        ArtworkWorkPhase.file,
        ArtworkWorkPhase.decode,
        ArtworkWorkPhase.publish,
      ];
      final started = <ArtworkWorkPhase>[];
      for (final phase in work) {
        queue.schedule(phase, viewport, () => started.add(phase));
      }
      await tester.pump();
      debugPrint('COLD_WORK_FIRST_FRAME ${mode.name} ${started.length}');
      expect(started.length, mode == GlassRenderingMode.fullGlass ? 1 : 3);
      await tester.pumpAndSettle();
      expect(started, work);
      expect(tester.takeException(), isNull);
    });
  }
}
