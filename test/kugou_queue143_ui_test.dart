import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_effect_catalog.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_official_effect_catalog_page.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/queue/kugou_queue_history.dart';
import 'package:mesting_music/features/queue/presentation/beta_playback_queue.dart';
import 'package:mesting_music/features/queue/presentation/kugou_queue_history_view.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'support/deterministic_audio_player.dart';
import 'support/pump_artwork_ready.dart';
import 'support/release_143_qa.dart' show initialize143QA, theme143, capture143;

const _captureKey = ValueKey('queue143-render');
const _output = String.fromEnvironment('QUEUE143_UI_OUTPUT');

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async =>
      const PlatformSession(userId: '12345', token: 'fixture-only');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initialize143QA);

  for (final dark in [false, true]) {
    testWidgets('queue recent list fits narrow large-text dark=$dark', (
      tester,
    ) async {
      final fixture = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final directory = await Directory.systemTemp.createTemp(
          'mesting143queue',
        );
        const channel = MethodChannel('plugins.flutter.io/path_provider');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => directory.path);
        final player = DeterministicAudioPlayer();
        final handler = MestingAudioHandler(
          tracks: [],
          player: player,
          prefixWarmer: (_) async {},
        );
        handler.configureTrackPlaybackResolver(
          (track) async => track.copyWith(
            audioAsset: 'file:///synthetic-room-recording.m4a',
          ),
        );
        final container = ProviderContainer(
          overrides: [
            audioHandlerProvider.overrideWithValue(handler),
            sharedPreferencesProvider.overrideWithValue(preferences),
            platformAccountProvider.overrideWith(_Account.new),
            kugouQueueSongHistoryProvider.overrideWith((_) async => []),
          ],
        );
        await container.read(platformAccountProvider.future);
        final tracks = [
          for (var id = 1; id <= 3; id++)
            Track(
              id: 'kugou_${id.toRadixString(16).padLeft(32, '0')}',
              title: '队列验收歌曲 $id',
              artist: '合成歌手',
              album: '',
              duration: const Duration(minutes: 3),
              audioAsset: 'https://fixture.invalid/audio.mp3',
              coverAsset: '',
              lyricsAsset: '',
              source: TrackSource.kugou,
              platformSongId: '$id',
            ),
        ];
        await handler.replaceQueue(tracks, autoplay: false);
        container
            .read(kugouQueueHistoryProvider.notifier)
            .save(
              tracks,
              tracks.first.id,
              collection: (id: 'fixture-list', title: '验收歌单', cover: ''),
            );
        return (container: container, handler: handler, directory: directory);
      }))!;
      final container = fixture.container;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          container.dispose();
          await fixture.handler.debugDispose();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
                const MethodChannel('plugins.flutter.io/path_provider'),
                null,
              );
          await fixture.directory.delete(recursive: true);
        });
      });
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Widget scene(Widget body) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme143(dark).copyWith(
            cupertinoOverrideTheme: const CupertinoThemeData(
              textTheme: CupertinoTextThemeData(
                textStyle: TextStyle(fontFamily: 'MestingQA', fontSize: 17),
                actionTextStyle: TextStyle(
                  fontFamily: 'MestingQA',
                  fontSize: 17,
                ),
              ),
            ),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.5)),
            child: RepaintBoundary(key: _captureKey, child: child!),
          ),
          home: Scaffold(body: SafeArea(child: body)),
        ),
      );
      await tester.pumpWidget(scene(const BetaPlaybackQueue()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.text('队列验收歌曲 1'), findsOneWidget);
      expect(find.text('编辑'), findsOneWidget);
      expect(find.byKey(const ValueKey('queue-playback-mode')), findsOneWidget);
      expect(
        DefaultTextStyle.of(tester.element(find.text('正在播放'))).style.color,
        const Color(0xFF1C1C1E),
      );
      Future<void> capture(String name) async {
        if (!capture143 || _output.isEmpty) return;
        final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(_captureKey),
        );
        final imageFuture = render.toImage();
        await tester.runAsync(() async {
          final image = await imageFuture;
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(_output).create(recursive: true);
          await File(
            '$_output/$name.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await capture('queue-${dark ? 'dark' : 'light'}');
      await tester.ensureVisible(find.text('单曲足迹'));
      await tester.tap(find.text('单曲足迹'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('queue-playback-mode')), findsNothing);
      await tester.ensureVisible(find.text('歌单足迹'));
      await tester.tap(find.text('歌单足迹'));
      await tester.pumpAndSettle();
      expect(find.text('验收歌单'), findsOneWidget);
      expect(find.byKey(const ValueKey('queue-playback-mode')), findsNothing);
      await tester.ensureVisible(find.text('正在播放'));
      await tester.tap(find.text('正在播放'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('queue-playback-mode')), findsOneWidget);
      await tester.tap(find.text('最近'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('验收歌单'), findsOneWidget);
      expect(find.textContaining('播放到'), findsOneWidget);
      expect(find.text('返回待播'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('移除本机记录'));
      await tester.pump();
      expect(find.text('暂无最近播放队列'), findsOneWidget);
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpWidget(
        scene(
          BetaPlaybackQueue(
            immersive: true,
            landscapeLayout: (management, recordings) => Row(
              children: [
                SizedBox(width: 270, child: management),
                Expanded(child: recordings),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('返回待播'));
      await tester.pumpAndSettle();
      final history = find.byKey(const ValueKey('kugou-queue-history-tabs'));
      final queue = find.byKey(const ValueKey('player-inline-queue'));
      expect(
        tester.getCenter(history).dx,
        closeTo(tester.getCenter(queue).dx, 1),
      );
      expect(
        tester.getBottomLeft(history).dy,
        lessThan(tester.getTopLeft(queue).dy),
      );
      for (final text in ['正在播放', '单曲足迹', '歌单足迹']) {
        expect(find.text(text).hitTestable(), findsOneWidget);
      }
      await tester.tap(find.text('单曲足迹').hitTestable());
      await tester.pumpAndSettle();
      expect(queue, findsNothing);
      expect(history, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.runAsync(
        () => container.read(kugouOfficialEffectCatalogProvider.future),
      );
      await tester.pumpWidget(scene(const KugouOfficialEffectCatalogPage()));
      await pumpArtworkReady(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('official-effect-A1')), findsOneWidget);
      await capture('official-effects-${dark ? 'dark' : 'light'}');
      await tester.enterText(find.byType(CupertinoSearchTextField), '超重低音');
      await tester.pump();
      expect(find.byKey(const ValueKey('official-effect-A2')), findsOneWidget);
      expect(find.byKey(const ValueKey('official-effect-A1')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test(
    'official catalog contains the nine device-verified entries and original icons',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final effects = await container.read(
        kugouOfficialEffectCatalogProvider.future,
      );
      expect(effects.map((effect) => effect.id), [
        'A1',
        'A2',
        'A12',
        'A11',
        'A9',
        'A3',
        'A6',
        'A4',
        'A7',
      ]);
      for (final effect in effects) {
        final data = await rootBundle.load(effect.icon);
        expect(data.lengthInBytes, greaterThan(100));
        expect(effect.description, isNotEmpty);
      }
    },
  );
}
