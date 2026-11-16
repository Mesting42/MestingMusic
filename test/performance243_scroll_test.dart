import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/shared/widgets/automatic_song_paging.dart';

/// Observe scheduling by the real widget in both frozen sources. This binding
/// instrumentation lives only in the fixture and does not time an Android GPU.
class _PagingBinding extends AutomatedTestWidgetsFlutterBinding {
  int pagingCallbacks = 0;
  @override
  void addPostFrameCallback(
    FrameCallback callback, {
    String debugLabel = 'callback',
  }) {
    if (StackTrace.current.toString().contains('automatic_song_paging.dart')) {
      pagingCallbacks++;
    }
    super.addPostFrameCallback(callback, debugLabel: debugLabel);
  }
}

void main() {
  final binding = _PagingBinding();
  setUpAll(LiquidGlassWidgets.initialize);
  for (final step in [8.0, 180.0]) {
    testWidgets('ordinary/fast scroll schedules only near pagination step=$step', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      var loads = 0;
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          adaptiveQuality: false,
          child: MaterialApp(
            home: Scaffold(
              body: AutomaticSongPaging(
                enabled: true,
                onLoadMore: () async => loads++,
                child: ListView.builder(
                  controller: controller,
                  itemExtent: 72,
                  itemCount: 10000,
                  itemBuilder: (_, i) => Text('歌曲 $i'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      binding.pagingCallbacks = 0;
      for (var frame = 1; frame <= 60; frame++) {
        controller.jumpTo(frame * step);
        await tester.pump(const Duration(microseconds: 8333));
      }
      final farCallbacks = binding.pagingCallbacks;
      expect(loads, 0);
      debugPrint(
        'PERF243_PAGING ${jsonEncode({'step': step, 'frames': 60, 'farCallbacks': farCallbacks})}',
      );
      if (const bool.fromEnvironment('PERF243_ASSERT_OPTIMIZED')) {
        expect(farCallbacks, 0);
      }
      // The early rejection must not remove actual pagination at the boundary.
      controller.jumpTo(controller.position.maxScrollExtent - 40);
      await tester.pump();
      expect(loads, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
