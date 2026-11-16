import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/themes/app_theme.dart';
import 'package:mesting_music/features/themes/music_theme_preset.dart';
import 'package:mesting_music/features/themes/theme_pack/bikini_scene.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack_host.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack_picker.dart';

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize();
    // Optional local screenshot output does not make CI depend on host fonts.
    const font = String.fromEnvironment('MESTING_THEME_FONT');
    if (font.isNotEmpty) {
      for (final family in [
        'Roboto',
        'sans-serif',
        'Noto Sans SC',
        'Microsoft YaHei',
      ]) {
        await (FontLoader(
          family,
        )..addFont(File(font).readAsBytes().then(ByteData.sublistView))).load();
      }
      await (FontLoader('packages/cupertino_icons/CupertinoIcons')..addFont(
            rootBundle.load(
              'packages/cupertino_icons/assets/CupertinoIcons.ttf',
            ),
          ))
          .load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    }
  });

  testWidgets(
    'six atlas scenes fit short windows and large text in both appearances',
    (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final dark in [false, true]) {
        for (final size in [const Size(390, 844), const Size(640, 320)]) {
          await tester.binding.setSurfaceSize(size);
          final theme = applyAppThemePack(
            buildMestingTheme(
              musicThemePresetById(dark ? 'classic-dark' : 'classic'),
            ),
            AppThemePack.bikiniBottom,
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(1.8),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: ListView(
                    children: [
                      for (final scene in BikiniScene.values) ...[
                        BikiniSceneHeader(scene: scene),
                        Text('音乐内容 ${scene.name}'),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.runAsync(() async {
            final context = tester.element(find.byType(Scaffold));
            for (final asset in [bikiniCharactersAsset, bikiniScenesAsset, bikiniShorePosesAsset]) {
              await precacheImage(AssetImage(asset), context);
            }
          });
          await tester.pump();
          await tester.drag(find.byType(ListView), const Offset(0, -2000));
          await tester.pump();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
  );

  testWidgets(
    'production theme page switches through its buttons and can return to default',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: Consumer(
            builder: (_, ref, _) => MaterialApp(
              theme: applyAppThemePack(
                buildMestingTheme(musicThemePresetById('classic')),
                ref.watch(appThemePackProvider),
              ),
              builder: (_, child) => ThemePackHost(
                child: RepaintBoundary(key: boundary, child: child),
              ),
              home: const ThemePackPage(),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        final context = tester.element(find.byType(Scaffold));
        for (final asset in [bikiniCharactersAsset, bikiniScenesAsset, bikiniShorePosesAsset]) {
          await precacheImage(AssetImage(asset), context);
        }
      });
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('theme-pack-bikiniBottom')));
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(prefs.getString(themePackPreferenceKey), 'bikiniBottom');
      expect(find.text('✓ 比奇堡奇遇'), findsOneWidget);
      expect(tester.takeException(), isNull);

      const output = String.fromEnvironment('MESTING_THEME_SCREENSHOTS');
      if (output.isNotEmpty) {
        await tester.pump();
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final folder = Directory(output);
          await folder.create(recursive: true);
          await File(
            '$output/theme-picker-implemented.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.tap(find.byKey(const ValueKey('theme-pack-original')));
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(prefs.getString(themePackPreferenceKey), 'original');
      expect(find.text('✓ 默认'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
