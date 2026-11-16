import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/audio/music_equalizer.dart';
import 'package:mesting_music/core/audio/music_equalizer_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/downloads/audio_downloads.dart';
import 'package:mesting_music/features/downloads/audio_downloads_page.dart';
import 'package:mesting_music/features/downloads/audio_download_storage.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/data/platform_effects_repository.dart'
    as data;
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/membership_badge_provider.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/platform_effects_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_playback_options.dart';
import 'package:mesting_music/features/music_platform/presentation/music_effects_page.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/beta_bottom_search.dart';
import 'package:mesting_music/shared/widgets/music_notice.dart';
import 'support/release_144_qa.dart';
import 'release_103_audio_test.dart' show TestEqualizerBridge;

const identity = PlatformSession(
  userId: '7',
  token: 'fixture',
  platform: MusicPlatform.netease,
);

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => identity;
}

class _Server implements MusicServer {
  @override
  Future<Uri> start() async => Uri.parse('http://127.0.0.1:1');
}

class _Catalog extends data.PlatformEffectsRepository {
  _Catalog()
    : super(
        MusicPlatformApi(
          server: _Server(),
          client: MockClient(
            (_) async => throw StateError('No live network in UI fixture'),
          ),
        ),
      );
  @override
  Future<data.MusicEffectsPage> list(
    data.MusicEffectsCatalog catalog, {
    int page = 1,
    String? brandId,
    bool newest = false,
  }) async => data.MusicEffectsPage([
    data.MusicSoundEffect(
      id: catalog.name,
      name: '${catalog.name} 音效',
      preset: '人声',
    ),
  ], false);
  @override
  Future<List<data.MusicEffectBrand>> brands() async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initialize144QA);
  for (final dark in [false, true]) {
    testWidgets('release154 local EQ and full Kugou catalog $dark', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'netease_local_svip': true});
      final prefs = await SharedPreferences.getInstance();
      final bridge = TestEqualizerBridge();
      final equalizer = MusicEqualizerController(
        bridge: bridge,
        preferences: prefs,
        sessions: const Stream.empty(),
        automaticRightsChecks: false,
        authorizeEffect: (id) async =>
            id?.startsWith('netease-official:') != true,
      );
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          platformAccountProvider.overrideWith(_Account.new),
          usesNeteaseProvider.overrideWithValue(true),
          officialMembershipBadgeProvider.overrideWith((_) async => null),
          neteaseLocalSvipProvider.overrideWith((_) => true),
          musicEqualizerProvider.overrideWithValue(equalizer),
          platformEffectsRepositoryProvider.overrideWithValue(_Catalog()),
        ],
      );
      await container.read(platformAccountProvider.future);
      final host = BetaBottomSearchHost(
        location: '/effects',
        openMusicSearch: () {},
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        equalizer.dispose();
        host.dispose();
        container.dispose();
      });
      final methods = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.mesting.music/netease_creator'),
        (call) async {
          methods.add(call.method);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('com.mesting.music/netease_creator'),
          null,
        ),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: theme144(dark),
            builder: (context, child) => RepaintBoundary(
              key: const ValueKey('capture153'),
              child: BetaBottomSearchScope(host: host, child: child!),
            ),
            home: const MusicEffectsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _capture(tester, 'effects-$dark');
      await tester.tap(find.text('ACG'));
      await tester.pumpAndSettle();
      expect(find.text('本地均衡预设'), findsOneWidget);
      expect(find.text('网易云官方均衡预设'), findsNothing);
      expect(equalizer.state.enabled, true);
      expect(equalizer.state.effectId, 'netease-eq:acg');
      expect(methods, isEmpty);
      await tester.tap(find.text('酷狗音效 · 本机副本'));
      await tester.pumpAndSettle();
      for (final pair in [
        ('社区', 'community'),
        ('耳机', 'earphone'),
        ('明星', 'artist'),
      ]) {
        await tester.tap(find.text(pair.$1).hitTestable().last);
        await tester.pumpAndSettle();
        expect(find.text('${pair.$2} 音效').hitTestable(), findsOneWidget);
      }
      await tester.tap(find.byTooltip('应用artist 音效音效'));
      await tester.pumpAndSettle();
      expect(equalizer.state.effectId, 'artist');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'release153 missing download and Apple delete confirmation $dark',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        const track = Track(
          id: 'netease_7',
          title: '已下载的测试歌曲',
          artist: '测试歌手',
          album: '测试专辑',
          duration: Duration(minutes: 3),
          audioAsset: 'netease://7',
          coverAsset: '',
          lyricsAsset: '',
          source: TrackSource.netease,
        );
        final manager = AudioDownloadManager(
          client: http.Client(),
          resolveMedia: (track) async => track,
          publish: (file, track, ext, mime) async => 'content://new',
          currentOwner: () => identity.ownerId,
          directory: () async => Directory.systemTemp,
          persist: (_) async {},
          restored: [
            AudioDownloadTask(
              id: 'pending',
              owner: identity.ownerId,
              track: track,
              phase: AudioDownloadPhase.paused,
            ),
            AudioDownloadTask(
              id: 'missing',
              owner: identity.ownerId,
              track: track,
              phase: AudioDownloadPhase.completed,
              uri: 'content://missing',
              received: 4000000,
            ),
            AudioDownloadTask(
              id: 'good',
              owner: identity.ownerId,
              track: const Track(
                id: 'netease_8',
                title: '完整的下载文件',
                artist: '测试歌手',
                album: '测试专辑',
                duration: Duration(minutes: 3),
                audioAsset: 'netease://8',
                coverAsset: '',
                lyricsAsset: '',
                source: TrackSource.netease,
              ),
              phase: AudioDownloadPhase.completed,
              uri: 'content://good',
              received: 4000000,
            ),
          ],
        );
        final deleted = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          AudioDownloadStorage.channel,
          (call) async {
            if (call.method == 'readable') {
              return (call.arguments as Map)['uri'] != 'content://missing';
            }
            if (call.method == 'delete') {
              deleted.add((call.arguments as Map)['uri'] as String);
              return null;
            }
            return 'content://folder';
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            AudioDownloadStorage.channel,
            null,
          ),
        );
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(_Account.new),
            audioDownloadManagerProvider.overrideWithValue(manager),
          ],
        );
        await container.read(platformAccountProvider.future);
        final host = BetaBottomSearchHost(
          location: '/downloads',
          openMusicSearch: () {},
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          host.dispose();
          container.dispose();
          manager.dispose();
        });
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: theme144(dark),
              builder: (context, child) => RepaintBoundary(
                key: const ValueKey('capture153'),
                child: BetaBottomSearchScope(host: host, child: child!),
              ),
              home: const AudioDownloadsPage(downloadedOnly: true),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          manager.taskById('missing')?.phase,
          AudioDownloadPhase.corrupted,
        );
        expect(find.textContaining('已损坏 · 原文件不可读取'), findsOneWidget);
        final good = find.byKey(const ValueKey('download-dismiss-good'));
        await tester.drag(good, const Offset(-120, 0));
        await tester.pumpAndSettle();
        await _capture(tester, 'download-swipe-$dark');
        await tester.tap(find.descendant(of: good, matching: find.text('删除')));
        await tester.pumpAndSettle();
        expect(find.text('删除已下载的歌曲？'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(manager.taskById('good'), isNotNull);
        expect(deleted, isEmpty);
        await tester.drag(good, const Offset(-120, 0));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: good, matching: find.text('删除')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除').hitTestable().last);
        await tester.pumpAndSettle();
        expect(manager.taskById('good'), isNull);
        expect(deleted, ['content://good']);
        final missing = find.byKey(const ValueKey('download-dismiss-missing'));
        await tester.drag(missing, const Offset(-120, 0));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: missing, matching: find.text('删除')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除').hitTestable().last);
        await tester.pumpAndSettle();
        expect(manager.taskById('missing'), isNull);
        expect(deleted, ['content://good']);
        await tester.tap(find.text('下载任务'));
        await tester.pumpAndSettle();
        final pending = find.byKey(const ValueKey('download-dismiss-pending'));
        await tester.drag(pending, const Offset(-120, 0));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: pending, matching: find.text('删除')),
        );
        await tester.pumpAndSettle();
        expect(find.text('删除这条下载记录？'), findsOneWidget);
        manager.cancel('pending');
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除').hitTestable().last);
        await tester.pumpAndSettle();
        expect(manager.taskById('pending'), isNull);
        expect(deleted, ['content://good']);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'release153 playback-mode notice uses transparent live glass $dark',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(
                await SharedPreferences.getInstance(),
              ),
            ],
            child: MaterialApp(
              theme: theme144(dark),
              builder: (context, child) => RepaintBoundary(
                key: const ValueKey('capture153'),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showMusicNotice(
                      context,
                      icon: CupertinoIcons.shuffle,
                      title: '随机播放',
                      message: '',
                    ),
                    child: const Text('切换播放模式'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('切换播放模式'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        final notice = find.byKey(const ValueKey('apple-status-notice'));
        expect(notice, findsOneWidget);
        expect(
          tester
              .widget<Material>(
                find
                    .ancestor(of: notice, matching: find.byType(Material))
                    .first,
              )
              .color,
          Colors.transparent,
        );
        await _capture(tester, 'notice-$dark');
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(notice, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('CAPTURE_153')) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture153')),
  );
  final pending = boundary.toImage();
  await tester.runAsync(() async {
    final image = await pending;
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File(
      'D:/AnLi/.codex-artifacts/2026-11-16-repair271/ui/$name.png',
    );
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
