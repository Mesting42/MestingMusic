import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_visual_preferences.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_whale_stage.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_phoenix_stage.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_fx_settings.dart';
import 'package:mesting_music/features/lyrics/visuals/lyric_stage_camera.dart';
import 'package:mesting_music/core/audio/music_rhythm.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bright columns above the terrain retain the subject silhouette at full yaw.
int _subjectWidth(Uint8List pixels, int width, int height) {
  var left = width;
  var right = 0;
  for (var y = (height * .08).round(); y < height * .46; y++) {
    for (var x = 0; x < width; x++) {
      final i = (y * width + x) * 4;
      if (pixels[i + 1] < 72 || pixels[i + 2] < 74) continue;
      if (x < left) left = x;
      if (x > right) right = x;
    }
  }
  return right - left;
}

/// Count terrain points bright enough to distinguish them from the backdrop.
int _terrainCorner(
  Uint8List pixels,
  int width,
  int height, {
  required bool right,
}) {
  final span = (width * .19).round();
  final start = right ? width - span : 0;
  var total = 0;
  for (var y = (height * .75).round(); y < height - 2; y++) {
    for (var x = start; x < start + span; x++) {
      final i = (y * width + x) * 4;
      if (pixels[i + 1] > 53 && pixels[i + 2] > 58) total++;
    }
  }
  return total;
}

Future<void> _saveReview(ui.Image image, String name) async {
  final directory = Platform.environment['MESTING_PARTICLE_REVIEW_DIR'];
  if (directory == null) return;
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  if (bytes != null) {
    await File('$directory/$name.png').writeAsBytes(bytes.buffer.asUint8List());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the whale scene is stored under a stable id and restored', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ProviderContainer open() => ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    final first = open();
    await first
        .read(lyricVisualProvider.notifier)
        .select(LyricVisual.blueWhale);
    expect(prefs.getString('lyric_visual_fullscreen'), 'blue-whale');
    first.dispose();
    final reopened = open();
    addTearDown(reopened.dispose);
    expect(reopened.read(lyricVisualProvider), LyricVisual.blueWhale);
    expect(LyricVisual.values, contains(LyricVisual.blueWhale));
    expect(LyricVisual.iridescentPhoenix.id, 'iridescent-phoenix');
    expect(
      (await rootBundle.load(lyricWhaleThumbnail)).lengthInBytes,
      greaterThan(0),
    );
  });

  test(
    'particle camera remains responsive and keeps the terrain nearly still',
    () {
      expect(lyricParticleOrbit(Offset.zero), Offset.zero);
      expect(lyricParticleOrbit(const Offset(.18, .12)).dx, greaterThan(.12));
      final maximum = lyricParticleOrbit(const Offset(3.3, .86));
      expect(maximum.dx, 3.3);
      expect(maximum.dy, closeTo(.44, .001));
      expect(lyricParticleOrbit(const Offset(-3.3, -.86)), -maximum);
      expect(lyricTerrainParallax(maximum).distance, lessThan(.16));
    },
  );

  testWidgets(
    'phoenix turns edge-on while its basin still covers both corners',
    (tester) async {
      const key = ValueKey('phoenix-test-surface');
      final orbit = ValueNotifier(Offset.zero);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 640,
                  height: 360,
                  child: LyricPhoenixStage(
                    animate: false,
                    economical: false,
                    fx: const LyricFxValues(),
                    orbit: orbit,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
      // Decode the model in a real asynchronous zone before recording a frame.
      await tester.runAsync(
        () => rootBundle.load('assets/lyric_stage/iridescent-phoenix.bin'),
      );
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      Future<Uint8List> pixels([String? frame]) async {
        final image = await layer.toImage();
        try {
          if (frame != null) await _saveReview(image, frame);
          return (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      }

      final first = (await tester.runAsync(() => pixels('phoenix-front')))!;
      var highlights = 0;
      for (var y = 28; y < 233; y++) {
        for (var x = 67; x < 573; x++) {
          final i = (y * 640 + x) * 4;
          if (first[i] >= 90 && first[i + 1] >= 75 && first[i + 2] >= 60) {
            highlights++;
          }
        }
      }
      // The sparse ambient particles alone cannot satisfy this pixel count.
      expect(highlights, greaterThan(900));
      final frontWidth = _subjectWidth(first, 640, 360);
      for (final (name, angle) in [
        ('phoenix-right', const Offset(1.5, -.86)),
        ('phoenix-left', const Offset(-1.5, .86)),
      ]) {
        orbit.value = angle;
        await tester.pump();
        final turned = (await tester.runAsync(() => pixels(name)))!;
        expect(listEquals(first, turned), isFalse);
        final sideWidth = _subjectWidth(turned, 640, 360);
        expect(sideWidth, greaterThan(20));
        expect(sideWidth, lessThan(frontWidth * .65));
        expect(
          _terrainCorner(turned, 640, 360, right: false),
          greaterThan(155),
        );
        expect(_terrainCorner(turned, 640, 360, right: true), greaterThan(155));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      orbit.dispose();
    },
  );

  test('the whale framing preserves aspect ratio across landscape sizes', () {
    for (final size in [
      const Size(1376, 768),
      const Size(820, 360),
      const Size(990, 730),
    ]) {
      final frame = lyricWhaleFrame(size);
      expect(frame.right, lessThanOrEqualTo(size.width));
      expect(frame.bottom, lessThanOrEqualTo(size.height));
      expect(frame.width / frame.height, closeTo(1376 / 768, .0001));
      expect(frame.center.dx, closeTo(size.width / 2, .001));
    }
  });

  test(
    'native frames contain the blue whale, spray and moving wake, then repeat',
    () async {
      final assets = await LyricWhaleAssets.load(rootBundle);
      addTearDown(assets.dispose);
      final clock = ValueNotifier<double>(0);
      addTearDown(clock.dispose);
      final orbit = ValueNotifier<Offset>(Offset.zero);
      addTearDown(orbit.dispose);
      final painter = LyricWhalePainter(
        assets,
        clock: clock,
        orbit: orbit,
        economical: false,
      );

      Future<Uint8List> render(
        double time, [
        LyricWhalePainter? variant,
        String? frame,
      ]) async {
        clock.value = time;
        final recording = ui.PictureRecorder();
        (variant ?? painter).paint(Canvas(recording), const Size(1376, 768));
        final picture = recording.endRecording();
        final image = await picture.toImage(1376, 768);
        try {
          if (frame != null) await _saveReview(image, frame);
          return Uint8List.sublistView((await image.toByteData())!);
        } finally {
          image.dispose();
          picture.dispose();
        }
      }

      // Count light in the reference's head, plume, and wake regions.
      int light(Uint8List pixels, Rect region, {int minimum = 80}) {
        var count = 0;
        for (var y = region.top.toInt(); y < region.bottom; y++) {
          for (var x = region.left.toInt(); x < region.right; x++) {
            final pixel = (y * 1376 + x) * 4;
            if (pixels[pixel + 2] > minimum) count++;
          }
        }
        return count;
      }

      final first = await render(0, null, 'whale-front');
      final stroke = await render(1.5);
      final spray = await render(3.2);
      final next = await render(8);
      const head = Rect.fromLTRB(206, 330, 412, 450);
      const plume = Rect.fromLTRB(363, 68, 493, 235);
      const wake = Rect.fromLTRB(1210, 186, 1370, 433);
      expect(light(first, head), greaterThan(600));
      // Check both places where the old fin masks cut into the body skin.
      const shoulder = Rect.fromLTRB(625, 382, 697, 403);
      expect(light(first, shoulder), greaterThan(1300));
      for (var x = 478; x <= 538; x += 12) {
        final belly = Rect.fromLTWH(x.toDouble(), 484, 12, 6);
        expect(light(first, belly, minimum: 52), greaterThan(29));
      }
      // Preserve the silhouette and luminous tips from the source view.
      const restFarFin = Rect.fromLTRB(524, 565, 555, 596);
      const restNearFin = Rect.fromLTRB(821, 532, 888, 580);
      expect(light(first, restFarFin, minimum: 125), greaterThan(450));
      expect(light(first, restNearFin, minimum: 175), greaterThan(1600));
      expect(light(spray, plume), greaterThan(light(first, plume) + 110));
      expect(light(spray, wake, minimum: 40), greaterThan(25));
      expect(
        light(stroke, wake, minimum: 40),
        isNot(light(spray, wake, minimum: 40)),
      );
      expect(listEquals(first, stroke), isFalse);
      expect(listEquals(first, next), isTrue);

      // Hold the whale at the same pose and change only the audio sample.
      // Low-frequency input must move the floor and a measured beat lights it.
      const loud = MusicRhythmFrame(available: true, bands: [.94, .7, .4]);
      final bassOnly = await render(
        3.2,
        LyricWhalePainter(
          assets,
          clock: clock,
          economical: false,
          rhythm: loud,
        ),
      );
      final withBeat = await render(
        3.2,
        LyricWhalePainter(
          assets,
          clock: clock,
          economical: false,
          rhythm: loud,
          beatAt: 2.87,
          beatStrength: .88,
        ),
      );
      const ridge = Rect.fromLTRB(102, 496, 600, 768);
      const protectedWhale = Rect.fromLTRB(345, 319, 650, 413);
      int changes(Uint8List a, Uint8List b, Rect region) {
        var count = 0;
        for (var y = region.top.toInt(); y < region.bottom; y++) {
          for (var x = region.left.toInt(); x < region.right; x++) {
            final pixel = (y * 1376 + x) * 4;
            if ((a[pixel + 2] - b[pixel + 2]).abs() > 4) count++;
          }
        }
        return count;
      }

      expect(changes(spray, bassOnly, ridge), greaterThan(500));
      expect(changes(bassOnly, withBeat, ridge), greaterThan(100));
      expect(changes(spray, withBeat, protectedWhale), 0);

      // Drag while the swim clock stays at the same position. Both the body
      // and the authored terrain must move and restore the same rest frame.
      orbit.value = const Offset(.57, -.20);
      final rotated = await render(3.2, null, 'whale-swim');
      expect(changes(spray, rotated, head), greaterThan(500));
      expect(changes(spray, rotated, ridge), greaterThan(500));
      for (final (name, angle) in [
        ('whale-right', const Offset(1.5, -.57)),
        ('whale-left', const Offset(-1.5, .57)),
      ]) {
        orbit.value = angle;
        final maximum = await render(1.5, null, name);
        expect(_subjectWidth(maximum, 1376, 768), greaterThan(535));
        // At either end-on orbit, both fins should extend past the chest
        // silhouette. The original asymmetric root left one of these fields dark.
        const leftFin = Rect.fromLTRB(508, 445, 548, 505);
        const rightFin = Rect.fromLTRB(797, 430, 870, 510);
        expect(light(maximum, leftFin, minimum: 75), greaterThan(250));
        expect(light(maximum, rightFin, minimum: 75), greaterThan(250));
        expect(
          _terrainCorner(maximum, 1376, 768, right: false),
          greaterThan(130),
        );
        expect(
          _terrainCorner(maximum, 1376, 768, right: true),
          greaterThan(130),
        );
      }
      if (Platform.environment['MESTING_PARTICLE_REVIEW_DIR'] != null) {
        for (final yaw in [.25, .40, .55, .70, .85, 1.0, 1.2]) {
          for (final direction in [-1, 1]) {
            orbit.value = Offset(direction * yaw, -.25);
            await render(
              0,
              null,
              'whale-orbit-${direction < 0 ? 'l' : 'r'}-$yaw',
            );
          }
        }
      }
      orbit.value = Offset.zero;
      expect(listEquals(await render(3.2), spray), isTrue);
    },
  );
}
