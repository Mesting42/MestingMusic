import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/experience/presentation/beta_bottom_bar.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_page.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_session.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_collection_play.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_ranking_header.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/features/themes/theme_pack/bikini_chat.dart';
import 'package:mesting_music/features/themes/theme_pack/bikini_scene.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack.dart';
import 'package:mesting_music/shared/widgets/collection_play_all_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/release_145_qa.dart';

const _capturePath = String.fromEnvironment('MESTING_BIKINI_QA');
const _coverButton = ValueKey('readability-cover-button');
const _captureKey = ValueKey('bikini-readability-capture');
const _cover = 'assets/images/theme_playlists/shinchan/cover-01.jpg';

void main() {
  setUpAll(initialize145QA);

  testWidgets('Bikini performance tab keeps one visible selection at rest', (
    tester,
  ) async {
    final selected = ValueNotifier(0);
    addTearDown(selected.dispose);
    final theme = applyAppThemePack(theme145(false), AppThemePack.bikiniBottom);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: GlassRenderingModeScope(
          mode: GlassRenderingMode.performance,
          child: GlassRendererScope(
            performance: true,
            child: Scaffold(
              bottomNavigationBar: ValueListenableBuilder<int>(
                valueListenable: selected,
                builder: (_, index, _) => BetaMusicBottomBar(
                  selectedIndex: index,
                  onTabSelected: (next) => selected.value = next,
                  searchConfig: GlassSearchBarConfig(onSearchToggle: (_) {}),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final backdrop = find.byKey(const ValueKey('glass-tab-resting-indicator'));
    final expected = Color.alphaBlend(
      theme.colorScheme.primaryContainer.withValues(alpha: .66),
      theme.colorScheme.surfaceContainerLow,
    );
    expect(backdrop, findsOneWidget);
    expect(
      (tester.widget<DecoratedBox>(backdrop).decoration as BoxDecoration).color,
      expected,
    );
    for (final (index, title) in [(2, '音乐库'), (3, '我的'), (0, '发现')]) {
      final label = find.text(title).hitTestable();
      expect(label, findsOneWidget);
      await tester.tap(label);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(selected.value, index);
      expect(backdrop, findsOneWidget);
      expect(
        tester.getRect(backdrop).contains(tester.getCenter(label)),
        isTrue,
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final scene in [BikiniScene.discover, BikiniScene.profile]) {
    testWidgets(
      'heading keeps both palms at the ridge in every ${scene.name} frame',
      (tester) async {
        tester.view.physicalSize = const Size(390, 460);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: applyAppThemePack(
              theme145(false),
              AppThemePack.bikiniBottom,
            ),
            home: const SizedBox.shrink(),
          ),
        );
        await tester.runAsync(() async {
          final context = tester.element(find.byType(MaterialApp));
          for (final asset in [bikiniScenesAsset, bikiniCharactersAsset]) {
            await precacheImage(AssetImage(asset), context);
          }
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: applyAppThemePack(
              theme145(false),
              AppThemePack.bikiniBottom,
            ),
            home: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 390,
                height: 220,
                child: RepaintBoundary(
                  key: _captureKey,
                  child: BikiniSceneView(
                    scene: scene,
                    layout: BikiniSceneLayout.heading,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        final firstBlink = scene == BikiniScene.profile ? 4050 : 3750;
        for (final (frame, delay) in [0, firstBlink, 100, 100].indexed) {
          if (delay != 0) await tester.pump(Duration(milliseconds: delay));
          final (left, right, waist, head) =
              await tester.runAsync(() async {
                final boundary = tester.renderObject<RenderRepaintBoundary>(
                  find.byKey(_captureKey),
                );
                final image = await boundary.toImage();
                try {
                  final bytes = (await image.toByteData())!;
                  Color pixel(int x, int y) {
                    final i = (y * image.width + x) * 4;
                    return Color.fromARGB(
                      bytes.getUint8(i + 3),
                      bytes.getUint8(i),
                      bytes.getUint8(i + 1),
                      bytes.getUint8(i + 2),
                    );
                  }

                  return (
                    pixel(275, 203),
                    pixel(355, 203),
                    pixel(315, 203),
                    pixel(314, 97),
                  );
                } finally {
                  image.dispose();
                }
              }) ??
              (Colors.black, Colors.black, Colors.black, Colors.black);
          expect(waist.r, greaterThan(.91), reason: 'the waist stays covered');
          expect(waist.g, greaterThan(.80));
          if (scene == BikiniScene.profile) {
            expect(
              head.r - head.b,
              greaterThan(.04),
              reason: 'the crown stays intact',
            );
          }
          for (final palm in [left, right]) {
            if (scene == BikiniScene.profile) {
              expect(palm.r - palm.g, greaterThan(.18));
            } else {
              expect(palm.g - palm.b, greaterThan(.16));
            }
          }
          await _capture(tester, 'grip-${scene.name}-$frame');
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final mode in GlassRenderingMode.values) {
    for (final dark in [false, true]) {
      testWidgets('cover and masthead ink ${mode.name} dark=$dark', (
        tester,
      ) async {
        final theme = applyAppThemePack(
          theme145(dark),
          AppThemePack.bikiniBottom,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: GlassRenderingModeScope(
              mode: mode,
              child: Scaffold(
                body: RepaintBoundary(
                  key: _captureKey,
                  child: Column(
                    children: [
                      PlatformCollectionMasthead(
                        title: '发现好音乐',
                        platform: MusicPlatform.netease,
                        cover: _cover,
                        period: '',
                        actions: const [],
                        onSearch: () {},
                        coverAction: PlatformCoverPlayControl(
                          key: _coverButton,
                          label: '播放全部',
                          onPressed: () {},
                        ),
                      ),
                      CollectionPlayAllButton(onPressed: () {}),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 240));

        final play = find.descendant(
          of: find.byKey(_coverButton),
          matching: find.byIcon(Icons.play_arrow_rounded),
        );
        final icon = tester.widget<Icon>(play);
        final foreground =
            icon.color ?? IconTheme.of(tester.element(play)).color!;
        expect(foreground, theme.colorScheme.onSurface);

        final lens = find.descendant(
          of: find.byKey(_coverButton),
          matching: find.byType(GlassButton),
        );
        final fill = tester.widget<GlassButton>(lens).settings!.glassColor;
        expect(fill.withAlpha(255), theme.colorScheme.surfaceContainerLow);
        // Check the extremes of cover artwork underneath the translucent disc.
        for (final cover in [Colors.white, Colors.black]) {
          expect(
            _contrast(foreground, Color.alphaBlend(fill, cover)),
            greaterThan(3),
          );
        }

        for (final symbol in [
          CupertinoIcons.chevron_back,
          Icons.search_rounded,
        ]) {
          final control = find.byIcon(symbol);
          final icon = tester.widget<Icon>(control);
          expect(
            icon.color ?? IconTheme.of(tester.element(control)).color,
            foreground,
          );
        }
        final disc = find.byType(CollectionPlayGlyph);
        final paintedDisc = tester.widget<Container>(
          find.descendant(of: disc, matching: find.byType(Container)),
        );
        expect(
          _contrast(
            Colors.white,
            (paintedDisc.decoration! as BoxDecoration).color!,
          ),
          greaterThan(3),
        );
        expect(tester.takeException(), isNull);
        if (mode == GlassRenderingMode.performance) {
          await _capture(tester, 'collection-${dark ? 'dark' : 'light'}');
        }
      });
    }
  }

  for (final pack in AppThemePack.values) {
    for (final dark in [false, true]) {
      testWidgets('real friend chat uses ${pack.name} dark=$dark', (
        tester,
      ) async {
        const ownText = '今晚听点轻松的歌吧';
        const friendText = '好呀！这条长消息要能换行，也要能选中文字。';
        final requests = <String>[];
        final client = MockClient((request) async {
          requests.add(request.url.path);
          return http.Response(
            jsonEncode({
              'code': 200,
              'msgs': [
                for (final (id, sender, text, image) in [
                  (3, 7, ownText, ''),
                  (2, 8, friendText, ''),
                  (1, 8, '', _cover),
                ])
                  {
                    'id': id,
                    'time': 1793433000000 + id * 60000,
                    'fromUser': {'userId': sender, 'nickname': '测试账号'},
                    'toUser': {'userId': sender == 7 ? 8 : 7},
                    'msg': jsonEncode(
                      image.isEmpty
                          ? {'type': 1, 'msg': text}
                          : {
                              'type': 2,
                              'picInfo': {'picUrl': image},
                            },
                    ),
                  },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        addTearDown(client.close);
        final api = NeteaseApi(client)
          ..configure(
            const NeteaseSession(
              userId: '7',
              cookies: {'MUSIC_U': 'fixture-only'},
              deviceId: 'fixture-only',
            ),
          );
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        tester.view.physicalSize = dark
            ? const Size(320, 680)
            : const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(preferences),
              // Current-avatar lookups must use the same fixture account as
              // the chat history, without touching the host credential vault.
              platformAccountProvider.overrideWithBuild(
                (_, _) => const PlatformSession(
                  userId: '7',
                  token: 'fixture-only',
                  platform: MusicPlatform.netease,
                ),
              ),
              usesNeteaseProvider.overrideWithValue(true),
              neteaseMusicRepositoryProvider.overrideWithValue(
                NeteaseMusicRepository(api),
              ),
            ],
            child: MaterialApp(
              theme: applyAppThemePack(theme145(dark), pack),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(dark ? 1.5 : 1)),
                child: RepaintBoundary(key: _captureKey, child: child!),
              ),
              home: const NeteaseChatPage(peer: NeteasePerson('8', '音乐朋友')),
            ),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 80));
        }
        expect(requests, contains('/eapi/msg/private/history'));
        expect(find.text(ownText), findsOneWidget);
        expect(find.text(friendText), findsOneWidget);
        final bubbles = find.byType(BikiniChatBubble);
        if (pack == AppThemePack.bikiniBottom) {
          expect(find.byType(BikiniChatBackdrop), findsOneWidget);
          expect(
            tester
                .widget<BikiniChatBubble>(
                  find.ancestor(of: find.text(ownText), matching: bubbles),
                )
                .mine,
            isTrue,
          );
          expect(
            tester
                .widget<BikiniChatBubble>(
                  find.ancestor(of: find.text(friendText), matching: bubbles),
                )
                .mine,
            isFalse,
          );
          if (!dark) {
            await tester.runAsync(() async {
              await precacheImage(
                AssetImage(_cover),
                tester.element(find.byType(NeteaseChatPage)),
              );
            });
            await tester.pump(const Duration(milliseconds: 250));
          }
          await _capture(tester, 'chat-${dark ? 'dark' : 'light'}');
          final composer = find.byType(TextField);
          final colors = Theme.of(tester.element(composer));
          expect(
            _contrast(
              colors.inputDecorationTheme.hintStyle!.color!,
              colors.colorScheme.surfaceContainerLow,
            ),
            greaterThan(4.5),
          );
        } else {
          expect(bubbles, findsNothing);
        }
        final input = find.byType(TextField);
        await tester.enterText(input, '保留草稿');
        expect(tester.widget<TextField>(input).controller!.text, '保留草稿');
        if (pack == AppThemePack.bikiniBottom) {
          final list = find.byType(ListView);
          final backdrop = find.byType(BikiniChatBackdrop);
          final previousBottom = tester.getRect(input).bottom;
          expect(tester.getRect(backdrop).bottom, greaterThan(previousBottom));
          expect(
            tester.getRect(list).bottom,
            lessThan(tester.getRect(input).top),
          );
          tester.view.viewInsets = const FakeViewPadding(bottom: 260);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.getRect(input).bottom, lessThan(previousBottom - 200));
          expect(
            tester.getRect(list).bottom,
            lessThan(tester.getRect(input).top),
          );
          expect(
            tester.getRect(find.text(ownText)).bottom,
            lessThan(tester.getRect(list).bottom),
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}

double _contrast(Color a, Color b) {
  final first = a.computeLuminance() + .05;
  final second = b.computeLuminance() + .05;
  return first > second ? first / second : second / first;
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (_capturePath.isEmpty) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_captureKey),
    );
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$_capturePath/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
