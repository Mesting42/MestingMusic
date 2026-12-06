import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import '../../../core/network/music_network_diagnostics.dart';

typedef _StartNative = Int32 Function(Int32, Pointer<Utf8>);
typedef _StartDart = int Function(int, Pointer<Utf8>);

/// Calls the upstream C ABI rather than JNI names tied to md3Music's package.
/// dlopen and server startup run off the UI isolate. Rust binds only loopback.
int _startNative(String directory, String libraryPath) {
  final library = DynamicLibrary.open(libraryPath);
  final start = library.lookupFunction<_StartNative, _StartDart>(
    'start_server',
  );
  final path = directory.toNativeUtf8();
  try {
    return start(0, path);
  } finally {
    calloc.free(path);
  }
}

abstract interface class MusicServer {
  Future<Uri> start();
}

/// Owns only the local transport, never Mesting authentication or audio output.
/// Concurrent callers share startup; failures release the future for retry.
class EmbeddedMusicServer implements MusicServer {
  Future<Uri>? _starting;

  @override
  Future<Uri> start() => _starting ??= _start().catchError((Object error) {
    _starting = null;
    throw error;
  });

  Future<Uri> _start() async {
    final String libraryPath;
    if (Platform.isWindows) {
      // Resolve beside the packaged executable, never from a caller's working
      // directory or DLL search path.
      libraryPath = path.join(
        path.dirname(Platform.resolvedExecutable),
        'kugou_server.dll',
      );
      if (!await File(libraryPath).exists()) {
        throw StateError('酷狗音乐运行组件缺失，请重新安装 Mesting Music');
      }
    } else if (Platform.isAndroid) {
      libraryPath = 'libkugou_server.so';
      await _prepareAndroidTransport();
    } else {
      throw StateError('此系统暂不支持音乐平台本机服务');
    }
    final root = await getApplicationSupportDirectory();
    final directory = Directory(
      path.join(root.path, 'music_platform', 'runtime'),
    );
    await directory.create(recursive: true);
    final directoryPath = directory.path;
    final port = await Isolate.run(
      () => _startNative(directoryPath, libraryPath),
    );
    return _awaitLoopback(port);
  }

  Future<void> _prepareAndroidTransport() async {
    // Install the captured Java class/VM before any Rust module can dispatch an
    // external request. A missing engine plugin is retried only before dispatch;
    // no SMS/login is replayed through a second transport after an uncertain send.
    const network = MethodChannel('com.mesting.music/network');
    final watch = Stopwatch()..start();
    try {
      for (var attempt = 0; ; attempt++) {
        try {
          final ready = await network
              .invokeMethod<bool>('prepareKugou')
              .timeout(const Duration(seconds: 8));
          if (ready != true) {
            throw const FormatException('System transport not ready');
          }
          break;
        } on MissingPluginException {
          if (attempt >= 15) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    } on Object catch (error) {
      final outcome = classifyMusicNetworkError(error);
      MusicNetworkDiagnostics.shared.record(
        platform: 'kugou',
        operation: MusicNetworkOperation.other,
        outcome: outcome,
        phase: MusicDiagnosticPhase.networkPrepare,
        transport: 'system',
        elapsedMs: watch.elapsedMilliseconds,
      );
      throw MusicTransportException(outcome);
    }
  }

  Future<Uri> _awaitLoopback(int port) async {
    if (port < 1 || port > 65535) throw StateError('音乐平台本机服务启动失败，请重试');
    // Startup is lazy: an unavailable platform must never block guest entry.
    for (var attempt = 0; attempt < 30; attempt++) {
      try {
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          port,
          timeout: const Duration(milliseconds: 200),
        );
        socket.destroy();
        return Uri(scheme: 'http', host: '127.0.0.1', port: port);
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    throw TimeoutException('音乐平台本机服务尚未就绪，请重试');
  }
}
