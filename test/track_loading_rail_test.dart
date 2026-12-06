import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/shared/widgets/track_loading_rail.dart';

void main() {
  testWidgets(
    'loading sheen skips fast switches and clears on ready or error',
    (tester) async {
      final playback = StreamController<PlaybackState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackStateProvider.overrideWith((_) => playback.stream),
          ],
          child: const MaterialApp(
            home: Center(
              child: SizedBox(
                width: 245,
                child: TrackLoadingRail(color: Colors.white),
              ),
            ),
          ),
        ),
      );
      final loading = find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == '歌曲加载中',
      );
      Future<void> send(AudioProcessingState state) async {
        playback.add(PlaybackState(processingState: state));
        await tester.pump();
      }

      await send(AudioProcessingState.loading);
      await tester.pump(const Duration(milliseconds: 100));
      expect(loading, findsNothing);
      await send(AudioProcessingState.ready);
      await tester.pump(const Duration(milliseconds: 200));
      expect(loading, findsNothing);

      await send(AudioProcessingState.loading);
      await tester.pump(const Duration(milliseconds: 180));
      expect(loading, findsOneWidget);
      await send(AudioProcessingState.buffering);
      expect(loading, findsOneWidget);
      await send(AudioProcessingState.error);
      expect(loading, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      unawaited(playback.close());
    },
  );
}
