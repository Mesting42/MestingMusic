import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:mesting_music/app/windows/desktop_glass.dart';
import 'package:mesting_music/app/windows/windows_android_playback_dock.dart';
import 'package:mesting_music/app/windows/windows_playback_dock_material.dart';
import 'package:mesting_music/shared/widgets/music_glass_inputs.dart';

void main() {
  for (final (brightness, sampleBackdrop) in [
    (Brightness.dark, true),
    (Brightness.light, true),
    (Brightness.dark, false),
    (Brightness.light, false),
  ]) {
    final placement = sampleBackdrop ? 'floating' : 'fixed';
    testWidgets(
      'Windows ${brightness.name} $placement dock follows its backdrop with sharp controls',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(900, 400);
        addTearDown(tester.view.reset);
        const scene = ValueKey('dock-scene');
        const path = String.fromEnvironment('WINDOWS_DOCK_CAPTURE');
        final dark = brightness == Brightness.dark;
        final ink = dark ? Colors.white : Colors.black;
        final wasLite = LiquidGlassEngine.liteGlassOnSkia;
        // Match the app-wide default. Only the playback dock should opt in.
        LiquidGlassEngine.liteGlassOnSkia = true;
        addTearDown(() => LiquidGlassEngine.liteGlassOnSkia = wasLite);
        final offset = ValueNotifier<double>(0);
        addTearDown(offset.dispose);
        const paths = [
          'assets/images/theme_playlists/shinchan/cover-01.jpg',
          'assets/images/theme_playlists/shinchan/cover-02.jpg',
          'assets/images/theme_playlists/shinchan/cover-03.jpg',
          'assets/images/theme_playlists/shinchan/cover-04.jpg',
        ];
        // Decode on the real test clock before mounting, so the same image
        // pixels participate in both captures of the changing backdrop.
        final covers = (await tester.runAsync(() async {
          if (sampleBackdrop) {
            await ui.FragmentProgram.fromAsset(
              'shaders/windows_android_playback_dock.frag',
            );
          }
          final images = <ui.Image>[];
          for (final path in paths) {
            final codec = await ui.instantiateImageCodec(
              File(path).readAsBytesSync(),
            );
            try {
              images.add((await codec.getNextFrame()).image);
            } finally {
              codec.dispose();
            }
          }
          return images;
        }))!;
        addTearDown(() {
          for (final image in covers) {
            image.dispose();
          }
        });
        final background = ColoredBox(
          color: dark ? const Color(0xff1e1e1e) : const Color(0xfffbfbfd),
          child: LayoutBuilder(
            builder: (context, bounds) => ValueListenableBuilder<double>(
              valueListenable: offset,
              builder: (context, position, _) => Stack(
                children: [
                  Positioned(
                    left: 38,
                    right: 38,
                    top: 109 + position,
                    height: 280,
                    child: Row(
                      spacing: 9,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final cover in covers)
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: RawImage(image: cover, fit: BoxFit.cover),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (sampleBackdrop) ...[
                    // Use identical backdrop pixels at the edge while rotating
                    // a color block deeper in the scene into a new hue.
                    Positioned(
                      left: 185,
                      top: 294,
                      width: 230,
                      height: 106,
                      child: ColoredBox(
                        color: dark
                            ? const Color(0xff1e1e1e)
                            : const Color(0xfffbfbfd),
                      ),
                    ),
                    Positioned(
                      left: 196,
                      top: 338,
                      width: 206,
                      height: 62,
                      child: ColoredBox(
                        color: position == 0
                            ? const Color(0xff0878c4)
                            : const Color(0xffca1a40),
                      ),
                    ),
                  ],
                  const Positioned(
                    right: 68,
                    top: 292,
                    width: 72,
                    height: 92,
                    child: ColoredBox(color: Colors.white),
                  ),
                  const Positioned(
                    right: 146,
                    top: 292,
                    width: 72,
                    height: 92,
                    child: ColoredBox(color: Colors.black),
                  ),
                ],
              ),
            ),
          ),
        );
        final dock = Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 0, 26, 20),
            child: DesktopGlass.playbackDock(
              radius: 34,
              sampleBackdrop: sampleBackdrop,
              child: SizedBox(
                height: 68,
                child: Row(
                  children: [
                    const SizedBox(width: 27),
                    Icon(Icons.skip_previous_rounded, color: ink),
                    const SizedBox(width: 8),
                    Icon(Icons.play_arrow_rounded, color: ink),
                    const SizedBox(width: 8),
                    Icon(Icons.skip_next_rounded, color: ink),
                    const Spacer(),
                    Icon(Icons.queue_music_rounded, color: ink),
                    const SizedBox(width: 24),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: RepaintBoundary(
              key: scene,
              child: Scaffold(
                body: sampleBackdrop
                    ? WindowsPlaybackDockScene(
                        background: background,
                        dock: dock,
                        dockClearance: 88,
                      )
                    : Stack(fit: StackFit.expand, children: [background, dock]),
              ),
            ),
          ),
        );
        if (sampleBackdrop) {
          // Let the engine load the shader outside the widget test's fake clock.
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
        }
        await tester.pumpAndSettle();
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(find.byType(WindowsPlaybackDockMaterial), findsOneWidget);
        expect(find.byType(WindowsAndroidPlaybackDock), findsOneWidget);
        expect(find.byType(LiquidGlassLens), findsNothing);
        expect(find.byType(LiquidGlassLite), findsNothing);
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(scene),
        );
        Future<
          ({
            int ink,
            int artwork,
            int neutralTone,
            int whiteTone,
            int blackTone,
            int neutralEdgeTone,
            int neutralOutsideTone,
            int whiteEdgeTone,
            int blackEdgeTone,
            int edgeBlueMinusRed,
            int bodyBlueMinusRed,
          })?
        >
        frame(String name) => tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            if (path.isNotEmpty) {
              final png = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              await File(
                '$path-${brightness.name}-$placement-$name.png',
              ).writeAsBytes(png.buffer.asUint8List());
            }
            int at(int x, int y) => bytes.getUint32((y * image.width + x) * 4);
            int redAt(int x, int y) => (at(x, y) >> 24) & 0xff;
            int blueMinusRed(int pixel) =>
                ((pixel >> 8) & 0xff) - ((pixel >> 24) & 0xff);
            return (
              ink: at(58, 342),
              artwork: at(520, 355),
              neutralTone: redAt(449, 365),
              whiteTone: redAt(795, 347),
              blackTone: redAt(713, 347),
              neutralEdgeTone: redAt(449, 312),
              neutralOutsideTone: redAt(449, 311),
              whiteEdgeTone: redAt(795, 312),
              blackEdgeTone: redAt(713, 312),
              edgeBlueMinusRed: blueMinusRed(at(265, 312)),
              bodyBlueMinusRed: blueMinusRed(at(265, 355)),
            );
          } finally {
            image.dispose();
          }
        });
        final first = (await frame('rest'))!;
        offset.value = -42;
        await tester.pump();
        final scrolled = (await frame('scrolled'))!;
        expect(first.artwork, isNot(scrolled.artwork));
        expect(first.ink, scrolled.ink);
        expect(first.ink, dark ? 0xffffffff : 0x000000ff);
        // Empty space uses the same finish in both layouts.
        expect(
          scrolled.neutralTone,
          dark ? inInclusiveRange(26, 34) : inInclusiveRange(242, 251),
        );
        // The transparent body adapts where the foreground needs contrast.
        // Pure white is held below the white controls in dark mode, while
        // pure black is lifted enough to show the dark controls in light mode.
        expect(
          scrolled.whiteTone,
          dark ? inInclusiveRange(67, 95) : inInclusiveRange(244, 253),
        );
        expect(
          scrolled.blackTone,
          dark ? lessThan(28) : inInclusiveRange(98, 133),
        );
        // The outside of the capsule keeps the backdrop tone. The optical
        // highlight can brighten the edge inside the capsule.
        expect(scrolled.neutralOutsideTone, closeTo(dark ? 30 : 251, 7));
        expect(scrolled.neutralEdgeTone, greaterThan(scrolled.neutralTone - 7));
        expect(scrolled.whiteEdgeTone, lessThan(scrolled.whiteTone + 43));
        expect(scrolled.blackEdgeTone, greaterThan(scrolled.blackTone - 7));
        if (sampleBackdrop) {
          // The colored block is separated from the outline by neutral
          // pixels. Only the refracting shader pulls its hue up to the edge.
          expect(first.edgeBlueMinusRed, greaterThan(25));
          expect(scrolled.edgeBlueMinusRed, lessThan(-18));
          expect(first.bodyBlueMinusRed, greaterThan(30));
          expect(scrolled.bodyBlueMinusRed, lessThan(-20));
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );
  }

  testWidgets(
    'Windows switches refract while pressed and commit on release',
    (tester) async {
      final state = ValueNotifier((value: false, enabled: true));
      final changes = <bool>[];
      addTearDown(state.dispose);
      final wasLite = LiquidGlassEngine.liteGlassOnSkia;
      LiquidGlassEngine.liteGlassOnSkia = true;
      addTearDown(() => LiquidGlassEngine.liteGlassOnSkia = wasLite);
      await tester.runAsync(LiquidGlassShaders.ensureLoaded);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ValueListenableBuilder(
                valueListenable: state,
                builder: (context, current, _) => MusicSwitch.adaptive(
                  value: current.value,
                  onChanged: current.enabled
                      ? (value) {
                          changes.add(value);
                          state.value = (value: value, enabled: true);
                        }
                      : null,
                ),
              ),
            ),
          ),
        ),
      );

      final control = find.byType(LiquidGlassSwitch);
      final lens = find.byType(LiquidGlassLens);
      final switchSemantics = find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.toggled != null,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<LiquidGlassLens>(lens).visibility, isFalse);
      expect(
        tester.getSemantics(switchSemantics).flagsCollection.isToggled,
        ui.Tristate.isFalse,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(changes, [true]);
      expect(
        tester.getSemantics(switchSemantics).flagsCollection.isToggled,
        ui.Tristate.isTrue,
      );

      final drag = await tester.startGesture(
        tester.getCenter(control) + const Offset(10, 0),
        kind: ui.PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<LiquidGlassLens>(lens).visibility, isTrue);
      expect(tester.getSize(lens).height, greaterThan(28));
      expect(find.byType(LiquidGlassLite), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await drag.moveBy(const Offset(-24, 0));
      await tester.pump();
      expect(changes, [true]);
      await drag.up();
      await tester.pumpAndSettle();
      expect(changes, [true, false]);
      expect(tester.widget<LiquidGlassLens>(lens).visibility, isFalse);

      final cancelled = await tester.startGesture(tester.getCenter(control));
      await cancelled.moveBy(const Offset(24, 0));
      await tester.pump();
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(changes, [true, false]);
      expect(tester.widget<LiquidGlassLens>(lens).visibility, isFalse);

      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(changes, [true, false, true]);

      state.value = (value: false, enabled: false);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(switchSemantics).flagsCollection.isEnabled,
        ui.Tristate.isFalse,
      );
      await tester.tapAt(tester.getCenter(control));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(changes, [true, false, true]);

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Center(
            child: MusicSwitch(value: false, onChanged: changes.add),
          ),
        ),
      );
      expect(control, findsNothing);
      final nativeSwitch = find.byType(CupertinoSwitch);
      await tester.tap(nativeSwitch);
      await tester.pumpAndSettle();
      expect(changes, [true, false, true, true]);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}
