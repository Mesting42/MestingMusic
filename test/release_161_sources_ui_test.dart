import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/downloads/audio_downloads.dart';
import 'package:mesting_music/features/downloads/netease_download_resolver.dart';
import 'package:mesting_music/features/downloads/netease_download_source_picker.dart';
import 'package:mesting_music/features/downloads/download_source_coordinator.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_source_settings_panel.dart';
import 'package:mesting_music/features/music_platform/netease/netease_track_sources.dart';
import 'package:mesting_music/features/music_platform/netease/fallback/netease_source_picker.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/together/netease_together_controller.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/retained_kugou_scope.dart';
import 'package:mesting_music/shared/widgets/liquid_glass_sheet.dart';
import 'netease_v112_fallback_download_test.dart' show recording;
import 'netease_v115_sources_test.dart' show TestAccount;
import 'support/release_152_qa.dart';

void main() {
  setUpAll(initialize151QA);
  final task = AudioDownloadTask(
    id: 'test161',
    owner: 'netease:7',
    track: recording(),
    phase: AudioDownloadPhase.awaitingSource,
    requestedQuality: PlatformAudioQuality.high,
  );
  Future<ProviderContainer> mount(
    WidgetTester tester,
    Widget page, {
    bool dark = false,
    bool large = false,
    bool coordinator = false,
    bool emptyHistory = false,
    Completer<bool>? detect,
    ValueChanged<NeteaseTrackSource>? onPlaybackProbe,
    Future<void>? playbackProbeGate,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final manager = AudioDownloadManager(
      client: MockClient((_) async => http.Response('', 500)),
      currentOwner: () => task.owner,
      directory: () async => Directory.systemTemp,
      persist: (_) async {},
      publish: (f, t, e, m) async => 'file:///not-used',
      resolveTaskMedia: (t, abort) async =>
          throw const DownloadSourceSelectionRequired(),
      restored: emptyHistory ? [] : [task],
    );
    final c = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        platformAccountProvider.overrideWith(TestAccount.new),
        if (playbackProbeGate != null)
          neteaseTogetherControllerProvider.overrideWith((_) => null),
        audioDownloadManagerProvider.overrideWithValue(manager),
        retainedKugouScopeProvider.overrideWith((ref) => null),
        savedKugouSessionProvider.overrideWith((ref) async => null),
        neteaseMusicRepositoryProvider.overrideWithValue(
          NeteaseMusicRepository(
            NeteaseApi(MockClient((_) async => http.Response('', 500))),
          ),
        ),
        downloadSourceAvailabilityProvider.overrideWithValue(
          (t, s, current, abort) async => detect != null
              ? await Future.any([detect.future, abort.then((_) => false)])
              : s == NeteaseTrackSource.lxFish ||
                    s == NeteaseTrackSource.lxHuibq,
        ),
        neteaseSourceAvailabilityProvider.overrideWithValue((
          t,
          s,
          current,
          abort,
        ) async {
          onPlaybackProbe?.call(s);
          await playbackProbeGate;
          return s == NeteaseTrackSource.lxFish;
        }),
      ],
    );
    await c.read(platformAccountProvider.future);
    tester.view.physicalSize = large
        ? const Size(320, 650)
        : const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          navigatorKey: key,
          theme: theme152(dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
            child: capture151Builder(
              coordinator
                  ? DownloadSourceCoordinator(navigatorKey: key, child: child!)
                  : child!,
            ),
          ),
          home: Scaffold(body: Center(child: page)),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
      manager.dispose();
    });
    expect(tester.takeException(), isNull);
    return c;
  }

  testWidgets('reopening an identical source picker reuses completed probes', (
    tester,
  ) async {
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    final probes = <NeteaseTrackSource>[];
    final container = await mount(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: show,
        builder: (context, visible, _) => visible
            ? NeteaseSourcePicker(recording())
            : const SizedBox.shrink(),
      ),
      onPlaybackProbe: probes.add,
    );
    final expected = NeteaseTrackSource.values.length - 1;
    expect(probes, hasLength(expected));
    show.value = false;
    await tester.pump();
    show.value = true;
    await tester.pump();
    expect(probes, hasLength(expected));

    show.value = false;
    await tester.pump();
    (container.read(platformAccountProvider.notifier) as TestAccount).replace(
      '8',
    );
    await tester.pump();
    show.value = true;
    await tester.pump();
    await tester.pump();
    expect(probes, hasLength(expected * 2));
  });

  for (final dark in [false, true]) {
    testWidgets('source sheet text stays readable with dark=$dark', (
      tester,
    ) async {
      final probes = Completer<void>();
      await mount(
        tester,
        Theme(
          // Match the player route, whose theme is captured over the app root.
          data: theme152(dark),
          child: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () =>
                  showNeteaseTrackSources(context, ref, recording()),
              child: const Text('打开音源'),
            ),
          ),
        ),
        playbackProbeGate: probes.future,
      );
      await tester.tap(find.text('打开音源'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      final body = tester.widget<DecoratedBox>(
        find.byKey(liquidGlassSurfaceBodyKey),
      );
      final gradient =
          (body.decoration as BoxDecoration).gradient as LinearGradient;
      final backgrounds = [
        for (final color in gradient.colors)
          Color.alphaBlend(color, dark ? Colors.black : Colors.white),
      ];
      Color ink(Text text) => text.style!.color!;
      void expectReadable(Text text) {
        for (final background in backgrounds) {
          final foreground = Color.alphaBlend(ink(text), background);
          final ratio = dark
              ? (foreground.computeLuminance() + .05) /
                    (background.computeLuminance() + .05)
              : (background.computeLuminance() + .05) /
                    (foreground.computeLuminance() + .05);
          expect(ratio, greaterThanOrEqualTo(4.5), reason: text.data);
        }
      }

      final fish = find.byKey(const ValueKey('song-source-lxFish'));
      final changqing = find.byKey(const ValueKey('song-source-lxChangqing'));
      ListTile row(Finder finder) => tester.widget<ListTile>(finder);
      expectReadable(tester.widget<Text>(find.text('选择音乐来源')));
      expect(row(fish).enabled, isFalse);
      final loading = row(fish).subtitle! as Text;
      expect(loading.data, '正在检测完整音频…');
      expectReadable(loading);
      expectReadable(row(fish).title! as Text);

      probes.complete();
      await tester.pump();
      await tester.pump();
      expect(row(fish).enabled, isTrue);
      expect(row(changqing).enabled, isFalse);
      final success = row(fish).subtitle! as Text;
      final unavailable = row(changqing).subtitle! as Text;
      expect(success.data, '可用 · 同一录音完整音频');
      expect(unavailable.data, contains('暂不可用'));
      expectReadable(success);
      expectReadable(unavailable);
      expectReadable(row(changqing).title! as Text);
      expect(
        ink(row(fish).title! as Text),
        isNot(ink(row(changqing).title! as Text)),
      );
    });
    for (final large in [false, true]) {
      testWidgets(
        'download choices preserve cancel and validated states dark=$dark large=$large',
        (tester) async {
          await mount(
            tester,
            NeteaseDownloadSourcePicker(task: task),
            dark: dark,
            large: large,
          );
          expect(find.text('选择下载音源'), findsOneWidget);
          expect(find.text('稍后选择').hitTestable(), findsOneWidget);
          expect(
            tester
                .widget<ListTile>(
                  find.byKey(const ValueKey('download-source-lxFish')),
                )
                .enabled,
            isTrue,
          );
          expect(
            tester
                .widget<ListTile>(
                  find.byKey(const ValueKey('download-source-lxChangqing')),
                )
                .enabled,
            isFalse,
          );
          await shot151(tester, '161-download-top-$dark-$large');
          await tester.ensureVisible(
            find.byKey(const ValueKey('download-source-lxFish')),
          );
          await tester.pump(const Duration(milliseconds: 300));
          await shot151(tester, '161-download-lx-$dark-$large');
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets(
    'restored source choices stay in download management after restart',
    (tester) async {
      final c = await mount(tester, const Text('下载页面'), coordinator: true);
      expect(find.text('选择下载音源'), findsNothing);
      final manager = c.read(audioDownloadManagerProvider);
      expect(manager.tasks.single.phase, AudioDownloadPhase.awaitingSource);
      expect(manager.canPromptForSource(task.id), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('选择下载音源'), findsNothing);
    },
  );
  testWidgets(
    'asynchronous history hydration cannot open an old source choice',
    (tester) async {
      final c = await mount(
        tester,
        const Text('下载页面'),
        coordinator: true,
        emptyHistory: true,
      );
      final manager = c.read(audioDownloadManagerProvider);
      await manager.restoreSnapshot(Future.value([task]));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(manager.tasks.single.phase, AudioDownloadPhase.awaitingSource);
      expect(find.text('选择下载音源'), findsNothing);
    },
  );
  testWidgets(
    'a new explicit download still opens one source choice and respects later',
    (tester) async {
      final c = await mount(
        tester,
        const Text('下载页面'),
        coordinator: true,
        emptyHistory: true,
      );
      final manager = c.read(audioDownloadManagerProvider);
      manager.enqueue(recording());
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('选择下载音源'), findsOneWidget);
      expect(manager.canPromptForSource(manager.tasks.single.id), isTrue);
      await tester.tap(find.text('稍后选择'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(manager.tasks.single.phase, AudioDownloadPhase.awaitingSource);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('选择下载音源'), findsNothing);
    },
  );
  testWidgets(
    'account change disables late availability and prevents selecting a stale download',
    (tester) async {
      final gate = Completer<bool>();
      final c = await mount(
        tester,
        NeteaseDownloadSourcePicker(task: task),
        detect: gate,
      );
      (c.read(platformAccountProvider.notifier) as TestAccount).replace(
        'other',
      );
      gate.complete(true);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('账号或下载任务已变化，请关闭后重新操作。'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('download-source-lxFish')),
        findsNothing,
      );
    },
  );
  testWidgets(
    'playback menu lists all eleven LX identities without using download state',
    (tester) async {
      await mount(tester, NeteaseSourcePicker(recording()));
      expect(
        find.byKey(const ValueKey('song-source-lxYuningxi')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('song-source-lxFish')),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await shot151(tester, '161-playback-sources');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'source settings explain official-first manual download selection',
    (tester) async {
      await mount(
        tester,
        const SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: NeteaseSourceSettingsPanel(),
          ),
        ),
      );
      expect(find.textContaining('下载独立于播放选源'), findsOneWidget);
      await tester.ensureVisible(find.text('长青 · changqing'));
      await tester.pump(const Duration(milliseconds: 300));
      await shot151(tester, '161-source-settings');
      expect(tester.takeException(), isNull);
    },
  );
}
