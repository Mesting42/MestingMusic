import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:flutter/cupertino.dart';
import 'package:mesting_music/core/platform/distribution_channel.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/features/queue/presentation/playback_mode_button.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_control_scope.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';

const capture = bool.fromEnvironment('CAPTURE_QUEUE_MODE');
const output = String.fromEnvironment('QUEUE_MODE_CAPTURE_PATH');

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize();
    if (!capture) return;
    await (FontLoader('Roboto')..addFont(
          File(
            'C:/Windows/Fonts/msyh.ttc',
          ).readAsBytes().then(ByteData.sublistView),
        ))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    await (FontLoader('packages/cupertino_icons/CupertinoIcons')..addFont(
          rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
        ))
        .load();
  });
  for (final glass in [
    GlassRenderingMode.fullGlass,
    GlassRenderingMode.performance,
  ]) {
    testWidgets(
      'immersive queue morph returns to the painted pill in ${glass.id}',
      (tester) async {
        PlaybackMode? selection;
        await tester.pumpWidget(
          GlassRenderingModeScope(
            mode: glass,
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                body: Center(
                  child: BetaControlScope(
                    apple: true,
                    child: PlaybackModeButton(
                      mode: PlaybackMode.sequential,
                      onSelected: (value) => selection = value,
                      compact: true,
                      immersive: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final pill = find.byKey(const ValueKey('queue-player-mode-pill'));
        final button = tester.getRect(
          find.byKey(const ValueKey('queue-playback-mode')),
        );
        final surface = tester.getRect(pill);
        final decoration = tester.widget<Container>(pill).decoration;
        final extendedTapPoint = Offset(button.center.dx, button.top + 1);
        expect(button.height, greaterThanOrEqualTo(48));
        expect(surface.contains(extendedTapPoint), isFalse);

        final morph = find.byType(easy.LiquidGlassMorph);
        final lens = find.descendant(
          of: morph,
          matching: find.byType(easy.LiquidGlassLens),
        );
        final dismissPoint = const Offset(30, 30);
        await tester.tapAt(extendedTapPoint);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<BetaLiquidMenu>(find.byType(BetaLiquidMenu))
              .layout
              .anchor,
          surface,
        );
        expect(
          tester.widget<easy.LiquidGlassMorph>(morph).collapsedDecoration,
          decoration,
        );
        expect(tester.widget<easy.LiquidGlassLens>(lens).opacity, 1);

        await tester.tapAt(dismissPoint);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        final closingOpacity = tester
            .widget<easy.LiquidGlassLens>(lens)
            .opacity;
        expect(closingOpacity, inExclusiveRange(0, 1));
        await tester.tapAt(extendedTapPoint);
        await tester.pumpAndSettle();
        expect(tester.widget<easy.LiquidGlassLens>(lens).opacity, 1);

        await tester.tap(find.byKey(const ValueKey('queue-mode-random')));
        await tester.pumpAndSettle();
        expect(selection, PlaybackMode.random);
        expect(morph, findsNothing);
        expect(tester.getRect(pill), surface);
        expect(tester.widget<Container>(pill).decoration, decoration);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final dark in [false, true]) {
    testWidgets(
      'single four-mode menu fits narrow large-text queue dark=$dark',
      (tester) async {
        final originalShadows = debugDisableShadows;
        if (capture) debugDisableShadows = false;
        addTearDown(() => debugDisableShadows = originalShadows);
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var mode = PlaybackMode.sequential;
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('queue-mode-proof'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: dark ? ThemeData.dark() : ThemeData.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(1.8)),
                child: child!,
              ),
              home: Scaffold(
                body: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: StatefulBuilder(
                      builder: (context, update) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            '待播列表',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  '12 首待播放',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                              PlaybackModeButton(
                                mode: mode,
                                immersive: dark,
                                onSelected: (value) =>
                                    update(() => mode = value),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('queue-playback-mode')));
        await tester.pumpAndSettle();
        for (final choice in PlaybackMode.values) {
          expect(
            find.byKey(ValueKey('queue-mode-${choice.name}')),
            findsOneWidget,
          );
        }
        expect(
          find.byIcon(
            DistributionChannel.isBeta
                ? CupertinoIcons.check_mark
                : Icons.check_rounded,
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        if (capture && dark && output.isNotEmpty) {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('queue-mode-proof')),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            try {
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(output).writeAsBytes(bytes!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
        await tester.tap(find.byKey(const ValueKey('queue-mode-random')));
        await tester.pumpAndSettle();
        expect(mode, PlaybackMode.random);
        expect(find.text('随机播放'), findsOneWidget);
        expect(find.byType(PopupMenuItem<PlaybackMode>), findsNothing);
        debugDisableShadows = originalShadows;
        expect(tester.takeException(), isNull);
      },
    );
  }
}
