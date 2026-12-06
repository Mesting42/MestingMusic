import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/ring_download_sdk.dart';
import 'package:ring_download_sdk/ring_download_sdk_windows.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_p2p_protocol.dart';
import 'package:ring_download_sdk/src/sdk/engine.dart';
import 'package:ring_download_sdk/src/sdk/network.dart';
import 'package:ring_download_sdk/src/sdk/platform_support.dart';
import 'package:ring_download_sdk/src/sdk/release_source.dart';

Map<String, dynamic> release() => {
  'status': 'ok',
  'app_slug': 'music-windows',
  'version': '1.0.9',
  'filename': 'Music-Setup.exe',
  'file_size': 4,
  'sha256': sha256.convert([1, 2, 3, 4]).toString(),
  'primary_url': 'https://download.csnas.asia/music-windows/download',
  'backup_url': 'https://download1.csnas.asia/music-windows/download',
  'platform': 'windows',
  'artifact_type': 'exe',
  'version_code': 232,
  'android_version_code': null,
  'android_version_code_major': 0,
  'android_long_version_code': null,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Android capabilities remain native sharing and P2P; Windows receives only',
    () {
      final android = RingPlatformSupport.forOperatingSystem('android');
      expect(android.p2pReceive, true);
      expect(android.cacheSharing, true);
      final windows = RingPlatformSupport.forOperatingSystem('windows');
      expect(windows.p2pReceive, true);
      expect(windows.cacheSharing, false);
      for (final name in ['ios', 'linux', 'macos', 'unknown']) {
        expect(RingPlatformSupport.forOperatingSystem(name).p2pReceive, false);
      }
    },
  );
  test(
    'Windows network reads never call Android channels or advertise Wi-Fi',
    () async {
      if (!Platform.isWindows) return;
      var calls = 0;
      const channel = MethodChannel('ring_download_sdk/network');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            calls++;
            return 'wifi_unmetered';
          });
      try {
        RingDownloadSdkWindows.registerWith();
        RingDownloadSdkWindows.registerWith();
        expect(await RingNetwork.read(), AppUpgradeP2PNetwork.unknown);
        expect(await RingNetwork.events.toList(), isEmpty);
        expect(calls, 0);
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      }
    },
  );
  test('Windows hosted metadata exposes valid release notes in order', () {
    final request = parseHostedRelease({
      ...release(),
      'release_notes': [' 自动退出并覆盖安装 ', '', 240, '启动后显示更新说明'],
    }, 'music-windows');
    expect(request.releaseNotes, ['自动退出并覆盖安装', '启动后显示更新说明']);
    expect(parseHostedRelease(release(), 'music-windows').releaseNotes, isEmpty);
  });

  test(
    'Windows hosted EXE carries its generic build without Android identity',
    () {
      final request = parseHostedRelease(release(), 'music-windows');
      expect(request.versionCode, 232);
      expect(request.artifactVersionCode, 232);
      expect(request.androidVersionCode, isNull);
      expect(request.version, '1.0.9');
      request.validate(appId: 'music-windows');
    },
  );
  for (final invalid in [null, 0, -1, '232', true, 2.5, 0x80000000]) {
    test('rejects invalid advertised Windows build $invalid', () {
      expect(
        () => parseHostedRelease({
          ...release(),
          'version_code': invalid,
        }, 'music-windows'),
        throwsA(
          isA<RingDownloadException>().having(
            (e) => e.code,
            'code',
            RingDownloadError.invalidMetadata,
          ),
        ),
      );
    });
  }
  test(
    'wrong artifact and Android identities cannot be spliced into Windows',
    () {
      for (final patch in [
        <String, dynamic>{'filename': 'Music.apk'},
        {'artifact_type': 'apk'},
        {'android_version_code': 42},
        {'android_version_code_major': 1},
      ]) {
        expect(
          () => parseHostedRelease({...release(), ...patch}, 'music-windows'),
          throwsA(isA<RingDownloadException>()),
        );
      }
    },
  );
  test('legacy Android build parser remains independent of generic fields', () {
    final android = {
      ...release(),
      'platform': 'android',
      'artifact_type': 'apk',
      'filename': 'Music.apk',
      'android_version_code': 42,
      'android_long_version_code': '42',
      'version_code': 999,
    };
    final request = parseHostedRelease(android, 'music-windows');
    expect(request.androidVersionCode, 42);
    expect(request.artifactVersionCode, 42);
    expect(request.versionCode, isNull);
  });
  test('conflicting generic and legacy requested identities are rejected', () {
    final request = RingDownloadRequest(
      url: Uri.parse('https://cdn.example.test/Setup.exe'),
      versionCode: 232,
      androidVersionCode: 42,
    );
    expect(request.validate, throwsA(isA<RingDownloadException>()));
  });
  test(
    'Windows default engine reports receiving capability but cannot share',
    () async {
      if (!Platform.isWindows) return;
      final directory = await Directory.systemTemp.createTemp(
        'ring-windows-policy-',
      );
      final config = RingDownloadConfig(
        appId: 'music-windows',
        observeLifecycle: false,
        storageDirectory: directory,
        allowSharing: true,
      );
      final sdk = RingDownloadSdk(config);
      try {
        expect((await sdk.inspect()).p2pEnabled, true);
        expect(sdk.sharingResourcesAllowed, false);
        sdk.setSharingEnabled(true);
        expect(sdk.sharingResourcesAllowed, false);
        expect(
          await sdk.restoreSharing(
            parseHostedRelease(release(), 'music-windows'),
            File('${directory.path}/Setup.exe'),
          ),
          false,
        );
      } finally {
        await sdk.dispose();
        await directory.delete(recursive: true);
      }
    },
  );
  test(
    'Windows external EXE completes with real file SHA and no hosted dependency',
    () async {
      if (!Platform.isWindows) return;
      final directory = await Directory.systemTemp.createTemp(
        'ring-windows-exe-',
      );
      final bytes = Uint8List.fromList(
        List.generate(1024 * 1024 + 79, (i) => i % 251),
      );
      final adapter = _Body(bytes);
      final config = RingDownloadConfig(
        appId: 'music-windows',
        storageDirectory: directory,
        observeLifecycle: false,
        enableP8P: true,
      );
      final sdk = RingDownloadSdk.withEngine(
        config,
        DefaultRingTransferEngine(
          config,
          http: Dio()..httpClientAdapter = adapter,
        ),
      );
      try {
        final task = sdk.download(
          RingDownloadRequest(
            url: Uri.parse('https://business.cos.example.test/Setup.exe'),
            version: '1.0.9',
            versionCode: 232,
            fileSize: bytes.length,
            sha256: sha256.convert(bytes).toString(),
          ),
        );
        final result = await task.completed;
        expect(result.file.path.endsWith('.exe'), true);
        expect(await result.file.readAsBytes(), bytes);
        await result.revalidate();
        expect(result.verification, RingDownloadVerification.sha256);
        expect(adapter.calls, 1);
      } finally {
        await sdk.dispose();
        await directory.delete(recursive: true);
      }
    },
  );
}

class _Body implements HttpClientAdapter {
  _Body(this.bytes);
  final Uint8List bytes;
  int calls = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    expect(request.uri.host, 'business.cos.example.test');
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        'content-length': ['${bytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
