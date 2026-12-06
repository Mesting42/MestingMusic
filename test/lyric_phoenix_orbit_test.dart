import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/core/audio/music_rhythm.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_fx_settings.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_phoenix_stage.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_stage_camera.dart';

void main() {
  testWidgets('the animal gesture can reach the back and returns smoothly', (
    tester,
  ) async {
    late ValueNotifier<Offset> camera;
    await tester.pumpWidget(
      MaterialApp(
        home: LyricStageOrbit(
          fullHorizontalTurn: true,
          builder: (context, orbit) {
            camera = orbit;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    final drag = await tester.startGesture(const Offset(90, 300));
    await drag.moveBy(const Offset(300, 0));
    await tester.pump();
    expect(lyricParticleOrbit(camera.value).dx, greaterThan(math.pi));
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(camera.value.distance, lessThan(.02));
  });

  testWidgets(
    'the phoenix renders a safe orbit and the basin responds to the beat',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1000, 562);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final orbit = ValueNotifier(Offset.zero);
      addTearDown(orbit.dispose);
      final meter = MusicRhythmSampler((_) async => const {});
      addTearDown(meter.dispose);
      const boundaryKey = ValueKey('phoenix-frame');
      var ready = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            musicRhythmSamplerProvider.overrideWithValue(meter),
            playbackStateProvider.overrideWith(
              (_) => Stream.value(
                PlaybackState(
                  playing: true,
                  processingState: AudioProcessingState.ready,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            home: RepaintBoundary(
              key: boundaryKey,
              child: LyricPhoenixStage(
                animate: true,
                economical: false,
                fx: const LyricFxValues({LyricFx.albumBackground: 0}),
                orbit: orbit,
                onDisplayable: () => ready = true,
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 120 && !ready; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 16)),
        );
        await tester.pump();
      }
      expect(ready, isTrue);

      final frame = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundaryKey),
      );
      final fingerprints = <int>{};
      for (final (label, yaw) in [
        ('front', 0.0),
        ('side', 1.24),
        ('back', math.pi),
      ]) {
        orbit.value = Offset(yaw, -.16);
        await tester.pump();
        final stats = await tester.runAsync(() async {
          final image = await frame.toImage();
          try {
            final bytes = (await image.toByteData())!.buffer.asUint8List();
            var nearWhite = 0;
            var lit = 0;
            for (var i = 0; i < bytes.length; i += 4) {
              final r = bytes[i], g = bytes[i + 1], b = bytes[i + 2];
              if (math.min(r, math.min(g, b)) > 246) nearWhite++;
              if (r + g + b > 235) lit++;
            }
            final path = Platform.environment['MESTING_PHOENIX_PREVIEW'];
            if (path != null) {
              final png = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!.buffer.asUint8List();
              await File('$path/phoenix-$label.png').writeAsBytes(png);
            }
            return (
              hash: Object.hashAll(bytes),
              nearWhite: nearWhite,
              lit: lit,
            );
          } finally {
            image.dispose();
          }
        });
        expect(stats!.lit, greaterThan(1500), reason: label);
        expect(stats.nearWhite, lessThan(700), reason: label);
        expect(fingerprints.add(stats.hash), isTrue, reason: label);
      }
      orbit.value = Offset.zero;
      await tester.pump();
      Future<int?> lowerStageHash() => tester.runAsync(() async {
        final image = await frame.toImage(pixelRatio: .5);
        try {
          final bytes = (await image.toByteData())!.buffer.asUint8List();
          final lowerHalf = (image.height * .65).round() * image.width * 4;
          return Object.hashAll(bytes.skip(lowerHalf));
        } finally {
          image.dispose();
        }
      });
      final restingBasin = await lowerStageHash();
      meter.value = const MusicRhythmFrame(
        available: true,
        onset: 4,
        pulse: .94,
        bands: [.91, .72, .63],
      );
      // Pump at the same clock time so the only input change is the beat.
      await tester.pump();
      expect(await lowerStageHash(), isNot(restingBasin));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
