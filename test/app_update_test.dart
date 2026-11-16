import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/core/platform/distribution_channel.dart';
import 'package:mesting_music/features/auth/presentation/first_launch_auth_coordinator.dart';
import 'package:mesting_music/features/app_update/app_update_providers.dart';
import 'package:mesting_music/features/app_update/data/app_update_platform.dart';
import 'package:mesting_music/features/app_update/data/app_update_repository.dart';
import 'package:mesting_music/features/app_update/data/release_notes_receipt.dart';
import 'package:mesting_music/features/app_update/domain/app_update_models.dart';
import 'package:mesting_music/features/app_update/presentation/app_update_sheet.dart';
import 'package:mesting_music/features/app_update/presentation/upgrade_celebration.dart';
import 'package:mesting_music/features/app_update/presentation/app_update_coordinator.dart';
import 'package:mesting_music/features/app_update/data/upgrade_celebration_receipt.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ui_fix_capture.dart';

const _currentVersion = AppVersionInfo(
  packageName: 'com.mesting.music',
  versionName: '1.0.14',
  versionCode: 15,
);

void _checkConfettiBurst() {
  testWidgets('升级礼花从提示卡片中心向四个方向散开', (tester) async {
    const boundaryKey = ValueKey('confetti-capture');
    const width = 390;
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(width: 390, height: 620, child: UpgradeConfetti()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 450));
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(boundaryKey),
    );
    final image = boundary.toImageSync();
    addTearDown(image.dispose);
    final pixels = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    final visible = List<int>.filled(4, 0);
    // Sample beyond the card footprint so a central glow cannot satisfy this.
    for (var y = 0; y < 320; y++) {
      for (var x = 0; x < width; x++) {
        if ((x - width / 2).abs() < 54 && (y - 128).abs() < 54) continue;
        if (pixels.getUint8((y * width + x) * 4 + 3) < 64) continue;
        final quadrant = (y > 128 ? 2 : 0) + (x > width / 2 ? 1 : 0);
        visible[quadrant]++;
      }
    }
    expect(visible, everyElement(greaterThan(8)));
  });
}

Map<String, Object?> _manifestJson({
  required List<int> apkBytes,
  int versionCode = 16,
  int minimumVersionCode = 1,
  String? sha,
}) {
  return {
    'packageName': 'com.mesting.music',
    'versionName': '1.0.15',
    'versionCode': versionCode,
    'minimumVersionCode': minimumVersionCode,
    'mandatory': false,
    'title': '发现新版本',
    'releaseNotes': ['新增应用内更新', '优化我的喜欢页面'],
    'apkUrl': 'https://updates.example.com/mesting.apk',
    'sha256': sha ?? sha256.convert(apkBytes).toString(),
    'sizeBytes': apkBytes.length,
    'publishedAt': '2026-07-24T12:00:00Z',
  };
}

class _FakeUpdatePlatform extends AppUpdatePlatform {
  _FakeUpdatePlatform();

  bool installPermission = true;
  bool permissionOpened = false;
  String? installedPath;

  @override
  Future<AppVersionInfo> currentVersion() async => _currentVersion;

  @override
  Future<bool> canRequestPackageInstalls() async => installPermission;

  @override
  Future<void> openInstallPermission() async {
    permissionOpened = true;
  }

  @override
  Future<void> installApk(String path) async {
    installedPath = path;
  }
}

class _AvailableUpdateController extends AppUpdateController {
  @override
  AppUpdateState build() {
    final manifest = AppUpdateManifest.fromJson(
      _manifestJson(apkBytes: const [1, 2, 3], minimumVersionCode: 16),
    );
    return AppUpdateState(
      phase: AppUpdatePhase.available,
      currentVersion: _currentVersion,
      manifest: manifest,
    );
  }
}

class _DownloadingUpdateController extends AppUpdateController {
  @override
  AppUpdateState build() {
    final manifest = AppUpdateManifest.fromJson(
      _manifestJson(apkBytes: const [1, 2, 3, 4], minimumVersionCode: 16),
    );
    return AppUpdateState(
      phase: AppUpdatePhase.downloading,
      currentVersion: _currentVersion,
      manifest: manifest,
      receivedBytes: 2,
      totalBytes: 4,
    );
  }
}

class _StreamClient extends http.BaseClient {
  _StreamClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

void main() {
  _checkConfettiBurst();
  testWidgets('覆盖更新首进提示一次，装好同一版本后不再播放', (tester) async {
    SharedPreferences.setMockInitialValues({
      firstLaunchAuthCompletedPreferenceKey: true,
    });
    final prefs = await SharedPreferences.getInstance();
    const installed = AppVersionInfo(
      packageName: 'com.mesting.music',
      versionName: '1.0.97',
      versionCode: 118,
      firstInstallTime: 100,
      lastUpdateTime: 200,
    );
    var taps = 0;
    Widget host() {
      final navigator = GlobalKey<NavigatorState>();
      return ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appVersionProvider.overrideWith((_) async => installed),
          autoAppUpdateChecksEnabledProvider.overrideWithValue(false),
          autoInstalledReleaseNotesEnabledProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          navigatorKey: navigator,
          builder: (_, child) =>
              AppUpdateCoordinator(navigatorKey: navigator, child: child!),
          home: Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => taps++,
                child: const Text('操作'),
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(host());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('更新成功'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('upgrade-celebration-overlay')),
      findsOneWidget,
    );
    await tester.tap(find.text('操作'));
    expect(taps, 1);
    await tester.pump(const Duration(milliseconds: 2200));
    await tester.pumpAndSettle();
    expect(find.text('更新成功'), findsNothing);
    expect(
      find.byKey(const ValueKey('app-update-centered-dialog')),
      findsNothing,
    );
    expect(ReleaseNotesReceipt(prefs).hasSeen(installed), true);
    expect(UpgradeCelebrationReceipt(prefs).shouldCelebrate(installed), false);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('更新成功'), findsNothing);
  }, skip: !DistributionChannel.isBeta);

  test('首次安装和回退不会消耗更高版本已确认的升级记录', () async {
    SharedPreferences.setMockInitialValues({});
    final receipt = UpgradeCelebrationReceipt(
      await SharedPreferences.getInstance(),
    );
    const fresh = AppVersionInfo(
      packageName: 'com.mesting.music',
      versionName: '1.0.97',
      versionCode: 118,
      firstInstallTime: 100,
      lastUpdateTime: 100,
    );
    const older = AppVersionInfo(
      packageName: 'com.mesting.music',
      versionName: '1.0.96',
      versionCode: 117,
      firstInstallTime: 100,
      lastUpdateTime: 150,
    );
    expect(receipt.shouldCelebrate(fresh), false);
    await receipt.acknowledge(fresh);
    expect(receipt.shouldCelebrate(older), false);
    await receipt.acknowledge(older);
    const reinstalled = AppVersionInfo(
      packageName: 'com.mesting.music',
      versionName: '1.0.97',
      versionCode: 118,
      firstInstallTime: 100,
      lastUpdateTime: 250,
    );
    expect(receipt.shouldCelebrate(reinstalled), false);
  });

  testWidgets('下载更新在屏幕中央并保持说明与操作区域分离', (tester) async {
    // Layout and MediaQuery must describe the same regular-height display.
    // Short displays intentionally use PR20's fully scrolling layout.
    tester.view.physicalSize = const Size(390, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.binding.setSurfaceSize(const Size(390, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    if (uiFixCaptureDirectory.isNotEmpty) {
      await tester.runAsync(initializeUiFixCapture);
    }
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          appUpdateControllerProvider.overrideWith(
            _DownloadingUpdateController.new,
          ),
        ],
        child: MaterialApp(
          builder: (context, child) =>
              RepaintBoundary(key: uiFixCaptureKey, child: child),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppUpdateSheet(context),
                child: const Text('检查更新'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    final dialog = find.byKey(const ValueKey('app-update-centered-dialog'));
    expect(tester.getCenter(dialog), const Offset(195, 550));
    await captureUiFix(tester, '207-update-dialog');
    final actions = find.byKey(const ValueKey('app-update-primary'));
    final before = tester.getRect(actions);
    await tester.drag(
      find.byKey(const ValueKey('update-notes-scroll')),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(actions), before);
    final transfer = find.byKey(
      const ValueKey('update-transfer-details-toggle'),
    );
    expect(transfer.hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('app-update-progress')), findsNothing);
    await tester.tap(transfer);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-update-progress')), findsOneWidget);
    expect(tester.getRect(actions).bottom, closeTo(before.bottom, .1));
    expect(tester.takeException(), isNull);
    // Close the route so its shared open guard is released before the next test.
    Navigator.of(tester.element(dialog)).pop();
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  }, skip: !DistributionChannel.isBeta);
  test('更新清单严格比较包名、版本号与强制更新范围', () {
    final manifest = AppUpdateManifest.fromJson(
      _manifestJson(apkBytes: const [4, 5, 6], minimumVersionCode: 16),
    );

    expect(manifest.isNewerThan(_currentVersion), isTrue);
    expect(manifest.isMandatoryFor(_currentVersion), isTrue);
    expect(manifest.sizeLabel, '0.0 MB');

    final invalid = _manifestJson(apkBytes: const [4, 5, 6])
      ..['apkUrl'] = 'http://updates.example.com/app.apk';
    expect(
      () => AppUpdateManifest.fromJson(invalid),
      throwsA(isA<FormatException>()),
    );
  });

  test('仓库下载 APK 后校验大小和 SHA-256 再交给安装桥接', () async {
    final apkBytes = List<int>.generate(1024 * 8, (index) => index % 251);
    final manifestJson = _manifestJson(apkBytes: apkBytes);
    final client = MockClient((request) async {
      if (request.url.path.endsWith('latest.json')) {
        return http.Response(
          jsonEncode(manifestJson),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response.bytes(
        apkBytes,
        200,
        headers: {'content-type': 'application/vnd.android.package-archive'},
      );
    });
    final platform = _FakeUpdatePlatform();
    final directory = await Directory.systemTemp.createTemp(
      'mesting_update_test_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final repository = AppUpdateRepository(
      client: client,
      platform: platform,
      manifestUrl: Uri.parse('https://updates.example.com/latest.json'),
      directoryProvider: () async => directory,
    );

    final check = await repository.check();
    expect(check.updateAvailable, isTrue);
    var received = 0;
    final path = await repository.download(
      check.manifest,
      onProgress: (value, _) => received = value,
    );

    expect(received, apkBytes.length);
    expect(await File(path).readAsBytes(), apkBytes);
    expect(path, endsWith('.apk'));
    await repository.installApk(path);
    expect(platform.installedPath, path);
  });

  test('SHA-256 不匹配时删除临时安装包并阻止安装', () async {
    final directory = await Directory.systemTemp.createTemp(
      'mesting_update_bad_hash_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final bytes = const <int>[7, 8, 9, 10];
    final manifest = AppUpdateManifest.fromJson(
      _manifestJson(apkBytes: bytes, sha: List.filled(64, '0').join()),
    );
    final repository = AppUpdateRepository(
      client: MockClient((_) async => http.Response.bytes(bytes, 200)),
      platform: _FakeUpdatePlatform(),
      directoryProvider: () async => directory,
    );

    await expectLater(
      repository.download(manifest, onProgress: (_, _) {}),
      throwsA(
        isA<AppUpdateException>().having(
          (error) => error.code,
          'code',
          'sha256',
        ),
      ),
    );
    final updateDirectory = Directory('${directory.path}/app_updates');
    expect(
      updateDirectory.existsSync()
          ? updateDirectory.listSync().whereType<File>()
          : const <File>[],
      isEmpty,
    );
  });

  test('主动暂停会保留已写入的安装包进度', () async {
    final bytes = List<int>.generate(1024 * 1024, (index) => index % 251);
    final firstChunkLength = 600 * 1024;
    final manifest = AppUpdateManifest.fromJson(_manifestJson(apkBytes: bytes));
    final directory = await Directory.systemTemp.createTemp(
      'mesting_update_pause_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final client = _StreamClient((_) async {
      return http.StreamedResponse(
        (() async* {
          yield bytes.sublist(0, firstChunkLength);
          await Future<void>.delayed(Duration.zero);
          yield bytes.sublist(firstChunkLength);
        })(),
        200,
        contentLength: bytes.length,
      );
    });
    final repository = AppUpdateRepository(
      client: client,
      platform: _FakeUpdatePlatform(),
      directoryProvider: () async => directory,
    );
    final cancellation = UpdateDownloadCancellationToken();

    await expectLater(
      repository.download(
        manifest,
        cancellationToken: cancellation,
        onProgress: (received, _) {
          if (received >= firstChunkLength) {
            unawaited(cancellation.cancel());
          }
        },
      ),
      throwsA(
        isA<AppUpdateException>().having(
          (error) => error.code,
          'code',
          'paused',
        ),
      ),
    );

    final snapshot = await repository.inspectDownload(manifest);
    expect(snapshot.receivedBytes, firstChunkLength);
    expect(snapshot.completedPath, isNull);
  });

  test('下载流仍未结束时已把已报告进度直接写入持久文件', () async {
    final bytes = List<int>.generate(768 * 1024, (index) => index % 241);
    final firstChunkLength = 320 * 1024;
    final manifest = AppUpdateManifest.fromJson(_manifestJson(apkBytes: bytes));
    final directory = await Directory.systemTemp.createTemp(
      'mesting_update_durable_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final stream = StreamController<List<int>>();
    addTearDown(stream.close);
    final repository = AppUpdateRepository(
      client: _StreamClient(
        (_) async => http.StreamedResponse(
          stream.stream,
          200,
          contentLength: bytes.length,
        ),
      ),
      platform: _FakeUpdatePlatform(),
      directoryProvider: () async => directory,
    );
    final cancellation = UpdateDownloadCancellationToken();
    final progressWritten = Completer<void>();

    final download = repository.download(
      manifest,
      cancellationToken: cancellation,
      onProgress: (received, _) {
        if (received >= firstChunkLength && !progressWritten.isCompleted) {
          progressWritten.complete();
        }
      },
    );
    stream.add(bytes.sublist(0, firstChunkLength));
    await progressWritten.future.timeout(const Duration(seconds: 2));

    final liveSnapshot = await repository.inspectDownload(manifest);
    expect(liveSnapshot.receivedBytes, firstChunkLength);
    expect(liveSnapshot.completedPath, isNull);

    await cancellation.cancel();
    await expectLater(
      download,
      throwsA(
        isA<AppUpdateException>().having(
          (error) => error.code,
          'code',
          'paused',
        ),
      ),
    );
  });

  test('进程重建后识别残片并使用 HTTP Range 继续下载', () async {
    final bytes = List<int>.generate(256 * 1024, (index) => index % 239);
    final prefixLength = 72 * 1024;
    final manifestJson = _manifestJson(apkBytes: bytes);
    final manifest = AppUpdateManifest.fromJson(manifestJson);
    final directory = await Directory.systemTemp.createTemp(
      'mesting_update_resume_',
    );
    addTearDown(() => directory.delete(recursive: true));

    final interruptedRepository = AppUpdateRepository(
      client: _StreamClient((_) async {
        return http.StreamedResponse(
          (() async* {
            yield bytes.sublist(0, prefixLength);
            throw const SocketException('connection lost');
          })(),
          200,
          contentLength: bytes.length,
        );
      }),
      platform: _FakeUpdatePlatform(),
      directoryProvider: () async => directory,
    );
    await expectLater(
      interruptedRepository.download(manifest, onProgress: (_, _) {}),
      throwsA(
        isA<AppUpdateException>().having(
          (error) => error.code,
          'code',
          'interrupted',
        ),
      ),
    );
    expect(
      (await interruptedRepository.inspectDownload(manifest)).receivedBytes,
      prefixLength,
    );

    String? resumeRange;
    final platform = _FakeUpdatePlatform();
    final resumedRepository = AppUpdateRepository(
      client: MockClient((request) async {
        if (request.url.path.endsWith('latest.json')) {
          return http.Response(
            jsonEncode(manifestJson),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        resumeRange = request.headers['range'];
        return http.Response.bytes(
          bytes.sublist(prefixLength),
          206,
          headers: {
            'content-type': 'application/vnd.android.package-archive',
            'content-range':
                'bytes $prefixLength-${bytes.length - 1}/${bytes.length}',
          },
        );
      }),
      platform: platform,
      manifestUrl: Uri.parse('https://updates.example.com/latest.json'),
      directoryProvider: () async => directory,
    );
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final checkpointStarted = Completer<void>();
    final finishCheckpoint = Completer<void>();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        appUpdateRepositoryProvider.overrideWithValue(resumedRepository),
        beforeAppUpdateInstallProvider.overrideWithValue(() async {
          checkpointStarted.complete();
          await finishCheckpoint.future;
        }),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(appUpdateControllerProvider.notifier);

    await controller.check(manual: true);
    var state = container.read(appUpdateControllerProvider);
    expect(state.phase, AppUpdatePhase.paused);
    expect(state.receivedBytes, prefixLength);
    expect(state.totalBytes, bytes.length);

    final install = controller.downloadAndInstall();
    await checkpointStarted.future;
    expect(platform.installedPath, isNull);
    finishCheckpoint.complete();
    await install;
    state = container.read(appUpdateControllerProvider);
    expect(resumeRange, 'bytes=$prefixLength-');
    expect(state.phase, AppUpdatePhase.installLaunched);
    expect(state.receivedBytes, bytes.length);
    expect(platform.installedPath, isNotNull);
    expect(await File(platform.installedPath!).readAsBytes(), bytes);
  });

  test('服务器忽略 Range 时校验重复前缀且进度不归零', () async {
    final bytes = List<int>.generate(128 * 1024, (index) => index % 227);
    final prefixLength = 36 * 1024;
    final manifest = AppUpdateManifest.fromJson(_manifestJson(apkBytes: bytes));
    final directory = await Directory.systemTemp.createTemp(
      'mesting_update_range_fallback_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final interruptedRepository = AppUpdateRepository(
      client: _StreamClient((_) async {
        return http.StreamedResponse(
          (() async* {
            yield bytes.sublist(0, prefixLength);
            throw const SocketException('connection lost');
          })(),
          200,
          contentLength: bytes.length,
        );
      }),
      platform: _FakeUpdatePlatform(),
      directoryProvider: () async => directory,
    );
    await expectLater(
      interruptedRepository.download(manifest, onProgress: (_, _) {}),
      throwsA(isA<AppUpdateException>()),
    );

    String? requestedRange;
    final progress = <int>[];
    final repository = AppUpdateRepository(
      client: MockClient((request) async {
        requestedRange = request.headers['range'];
        return http.Response.bytes(bytes, 200);
      }),
      platform: _FakeUpdatePlatform(),
      directoryProvider: () async => directory,
    );
    final path = await repository.download(
      manifest,
      onProgress: (received, _) => progress.add(received),
    );

    expect(requestedRange, 'bytes=$prefixLength-');
    expect(progress, isNot(contains(0)));
    expect(progress.first, prefixLength);
    expect(progress.last, bytes.length);
    expect(await File(path).readAsBytes(), bytes);
  });

  testWidgets('更新抽屉展示版本、更新内容和强制更新状态', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          appUpdateControllerProvider.overrideWith(
            _AvailableUpdateController.new,
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: AppUpdateSheet())),
      ),
    );

    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('v1.0.15 · 0.0 MB'), findsOneWidget);
    expect(find.text('新增应用内更新'), findsOneWidget);
    expect(find.text('优化我的喜欢页面'), findsOneWidget);
    expect(find.text('必须更新'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-update-primary')), findsOneWidget);
    expect(find.byKey(const ValueKey('app-update-later')), findsNothing);
    expect(find.textContaining('当前版本 v1.0.14 ·'), findsOneWidget);
    expect(find.textContaining('当前版本 v1.0.14（15）'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('版本更新入口使用共享液态玻璃且内容层保持透明', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          appUpdateControllerProvider.overrideWith(
            _AvailableUpdateController.new,
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                key: const ValueKey('open-app-update-sheet'),
                onPressed: () => showAppUpdateSheet(context),
                child: const Text('打开更新'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-app-update-sheet')));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('app-update-centered-dialog')),
        matching: find.byType(BetaGlassMenuSurface),
      ),
      findsOneWidget,
    );
    final contentMaterial = tester.widget<Material>(
      find.byKey(appUpdateSheetContentKey),
    );
    expect(contentMaterial.type, MaterialType.transparency);
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.byKey(appUpdateSheetContentKey))).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('下载抽屉可以暂停并显示持久化续传进度', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          appUpdateControllerProvider.overrideWith(
            _DownloadingUpdateController.new,
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: AppUpdateSheet())),
      ),
    );

    expect(find.byKey(const ValueKey('app-update-progress')), findsOneWidget);
    expect(find.text('下载进度会保存在本机，关闭应用后可继续'), findsOneWidget);
    expect(find.text('暂停下载 50%'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('app-update-primary')));
    await tester.pumpAndSettle();

    expect(find.text('下载已暂停，进度已保存在本机'), findsOneWidget);
    expect(find.text('继续下载 50%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
