import 'dart:async';
import 'dart:io';

import 'package:ring_download_sdk/ring_download_sdk.dart';

import '../../../core/platform/distribution_channel.dart';
import '../domain/app_update_models.dart';
import '../domain/release_history.dart';
import 'app_update_release_source.dart';
import 'app_update_repository.dart';

/// One lifecycle-aware SDK instance for Music's update feature. No user login,
/// music playback, administrator credential or extra health lookup enters it.
/// Optional observation capability; legacy HTTPS transports remain compatible.
abstract interface class AppUpdateStatisticsSource {
  RingTransferStatistics? get latestStatistics;
  Stream<RingTransferStatistics?> get statistics;
}

class RingAppUpdateTransport extends AppUpdateDownloadTransport
    implements AppUpdateStatisticsSource, AppUpdateReleaseSource {
  RingAppUpdateTransport({
    required UpdateDirectoryProvider directoryProvider,
    RingDownloadSdk Function(RingDownloadConfig)? sdkFactory,
    String appId = 'music',
  }) : _directoryProvider = directoryProvider,
       _sdkFactory = sdkFactory ?? RingDownloadSdk.new,
       _appId = appId;

  static const windowsAppId = 'music-windows';

  final String _appId;
  final UpdateDirectoryProvider _directoryProvider;
  final RingDownloadSdk Function(RingDownloadConfig) _sdkFactory;
  Future<RingDownloadSdk>? _sdkFuture;
  RingDownloadTask? _active;
  bool _disposed = false;
  bool _clearing = false;
  bool _downloading = false;
  final _statistics = StreamController<RingTransferStatistics?>.broadcast();
  RingTransferStatistics? _latestStatistics;
  @override
  RingTransferStatistics? get latestStatistics => _latestStatistics;
  @override
  Stream<RingTransferStatistics?> get statistics => _statistics.stream;

  void _publishStatistics(RingTransferStatistics? value) {
    if (_disposed || _statistics.isClosed) return;
    _latestStatistics = value;
    _statistics.add(value);
  }

  Future<Directory> _storageDirectory() async {
    final base = await _directoryProvider();
    return Directory(
      '${base.path}${Platform.pathSeparator}app_updates'
      '${Platform.pathSeparator}.ring-sdk',
    );
  }

  Future<RingDownloadSdk> _sdk() {
    if (_disposed) {
      throw const RingDownloadException(RingDownloadError.disposed);
    }
    if (_clearing) {
      throw const RingDownloadException(RingDownloadError.busy);
    }
    return _sdkFuture ??= _createSdk();
  }

  Future<RingDownloadSdk> _createSdk() async {
    try {
      final directory = await _storageDirectory();
      if (_disposed) {
        throw const RingDownloadException(RingDownloadError.disposed);
      }
      return _sdkFactory(
        RingDownloadConfig(
          appId: _appId,
          enableP2P: true,
          enableP8P: true,
          p8pReceiverFirstIce: true,
          // Music has not opted into user uploads. Nodes can still assist it.
          allowSharing: false,
          observeLifecycle: true,
          storageDirectory: directory,
        ),
      );
    } catch (_) {
      _sdkFuture = null; // A temporary storage failure remains retryable.
      rethrow;
    }
  }

  /// Windows compares the service's generic build code, never Android's code.
  @override
  Future<AppUpdateManifest> latest() async {
    try {
      final release = await (await _sdk()).latestRelease();
      final build = release.versionCode;
      if (build == null ||
          build <= 0 ||
          release.url.path != '/$_appId/download') {
        throw const AppUpdateException('Windows 发布信息不完整', code: 'manifest');
      }
      return AppUpdateManifest(
        packageName: DistributionChannel.packageName,
        versionName: release.version,
        versionCode: build,
        minimumVersionCode: 1,
        mandatory: false,
        title: '发现新版本',
        releaseNotes: release.releaseNotes.isNotEmpty
            ? release.releaseNotes
            : notesForMusicVersion(release.version),
        apkUrl: release.url,
        apkBackupUrl: release.backupUrl,
        downloadEtag: release.etag,
        sha256: release.sha256,
        sizeBytes: release.fileSize,
        publishedAt: DateTime.now().toUtc(),
      );
    } on RingDownloadException catch (error) {
      throw switch (error.code) {
        RingDownloadError.invalidMetadata || RingDownloadError.invalidRequest =>
          const AppUpdateException('Windows 发布信息不完整', code: 'manifest'),
        _ => const AppUpdateException('无法连接 Windows 更新服务', code: 'network'),
      };
    }
  }

  static RingDownloadRequest requestFor(
    AppUpdateManifest manifest, {
    bool windows = false,
  }) {
    final external = !RingDownloadRequest.hostedHosts.contains(
      manifest.apkUrl.host.toLowerCase(),
    );
    final backup = manifest.apkBackupUrl;
    return RingDownloadRequest(
      releaseId: windows
          ? 'hosted:${manifest.sha256}'
          : 'music-${manifest.versionCode}-${manifest.sha256}',
      version: manifest.versionName,
      url: manifest.apkUrl,
      backupUrl:
          external &&
              backup != null &&
              RingDownloadRequest.hostedHosts.contains(
                backup.host.toLowerCase(),
              )
          ? null
          : backup,
      fileSize: manifest.sizeBytes,
      sha256: manifest.sha256,
      androidVersionCode: windows ? null : manifest.versionCode,
      versionCode: windows ? manifest.versionCode : null,
      etag: manifest.downloadEtag ?? '',
    );
  }

  @override
  Future<File> download(
    AppUpdateManifest manifest, {
    required UpdateDownloadProgress onProgress,
    UpdateDownloadCancellationToken? cancellationToken,
  }) async {
    StreamSubscription<RingDownloadProgress>? subscription;
    StreamSubscription<RingTransferStatistics>? statisticsSubscription;
    RingDownloadTask? task;
    var ownsDownload = false;
    try {
      if (_clearing || _downloading) {
        throw const RingDownloadException(RingDownloadError.busy);
      }
      _downloading = ownsDownload = true;
      _publishStatistics(null); // A resumed/new task never inherits old rates.
      final sdk = await _sdk();
      if (_disposed || cancellationToken?.isCancelled == true) {
        throw const RingDownloadException(RingDownloadError.cancelled);
      }
      task = sdk.download(
        requestFor(manifest, windows: _appId == windowsAppId),
      );
      _active = task;
      final observedTask = task;
      _publishStatistics(task.latestStatistics);
      statisticsSubscription = task.statistics.listen((value) {
        // Old task callbacks cannot publish into its replacement's display.
        if (identical(_active, observedTask)) _publishStatistics(value);
      });
      subscription = task.progress.listen((progress) {
        if (cancellationToken?.isCancelled != true) {
          onProgress(progress.receivedBytes, progress.totalBytes);
        }
      });
      final activeTask = task;
      await cancellationToken?.attach(() async {
        activeTask.cancel();
        try {
          await activeTask.completed;
        } on Object {
          // Cancellation completion is a cleanup barrier, not a second error.
        }
      });
      final result = await task.completed;
      await result.revalidate();
      return result.file;
    } on RingDownloadException catch (error) {
      throw switch (error.code) {
        RingDownloadError.cancelled => const AppUpdateException(
          '下载已暂停',
          code: 'paused',
        ),
        RingDownloadError.integrity => const AppUpdateException(
          '安装包校验失败，请重新下载',
          code: 'sha256',
        ),
        RingDownloadError.storage => const AppUpdateException(
          '无法保存安装包，请检查可用空间',
          code: 'storage',
        ),
        RingDownloadError.invalidRequest ||
        RingDownloadError.invalidMetadata ||
        RingDownloadError.releaseUnavailable => const AppUpdateException(
          '发布信息已变化，请重新检查更新',
          code: 'manifest',
        ),
        RingDownloadError.rateLimited => const AppUpdateException(
          '下载请求过于频繁，请稍后重试',
          code: 'download_http',
        ),
        RingDownloadError.busy => const AppUpdateException(
          '已有更新正在下载',
          code: 'download_busy',
        ),
        _ => const AppUpdateException('下载已中断，进度已保留，请稍后继续', code: 'interrupted'),
      };
    } finally {
      // A rejected overlapping call must not detach another task's cancel hook.
      if (task != null) {
        // A queued progress event can race with cancel(). Preserve the SDK's
        // final display checkpoint after the writer cleanup barrier completes.
        onProgress(task.latest.receivedBytes, task.latest.totalBytes);
        cancellationToken?.detach();
        if (identical(_active, task)) {
          _publishStatistics(task.latestStatistics);
          _active = null;
        }
      }
      await statisticsSubscription?.cancel();
      await subscription?.cancel();
      if (ownsDownload) _downloading = false;
    }
  }

  @override
  Future<void> reconcileInstalledBuild(int build) async {
    try {
      await (await _sdk()).reconcileInstalledBuild(build);
    } catch (_) {}
  }

  @override
  Future<void> rememberInstallation(AppUpdateManifest manifest) async {
    try {
      await (await _sdk()).rememberInstallation(
        requestFor(manifest, windows: _appId == windowsAppId),
      );
    } catch (_) {}
  }

  @override
  Future<void> reportInstallationFailure(AppUpdateManifest manifest) async {
    try {
      await (await _sdk()).reportInstallationFailure(
        requestFor(manifest, windows: _appId == windowsAppId),
      );
    } catch (_) {}
  }

  @override
  Future<void> clearDownloads() async {
    if (_downloading || _clearing) {
      throw const AppUpdateException('请先暂停下载', code: 'download_busy');
    }
    _clearing = true;
    try {
      final previous = _sdkFuture;
      if (previous != null) {
        try {
          await (await previous).dispose();
        } finally {
          _sdkFuture = null;
        }
      }
      _publishStatistics(null);
      final directory = await _storageDirectory();
      if (await directory.exists()) await directory.delete(recursive: true);
    } finally {
      _clearing = false;
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final pending = _sdkFuture;
    if (pending != null) {
      try {
        await (await pending).dispose();
      } catch (_) {}
    }
    unawaited(_statistics.close());
  }
}
