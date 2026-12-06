import './windows_update_installer.dart';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../core/platform/distribution_channel.dart';
import '../../../core/platform/windows_desktop.dart';

import '../domain/app_update_models.dart';

class AppUpdatePlatform {
  AppUpdatePlatform({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const _channelName = 'com.mesting.music/app_update';
  final MethodChannel _channel;
  final _windowsInstaller = WindowsUpdateInstaller();

  bool get automaticallyRestartsWindows =>
      isWindowsDesktop && _windowsInstaller.isInstalledCopy;

  Future<AppVersionInfo> currentVersion() async {
    if (isWindowsDesktop) {
      final package = await PackageInfo.fromPlatform();
      final buildNumber = int.tryParse(package.buildNumber);
      if (buildNumber == null || buildNumber <= 0 || package.version.isEmpty) {
        throw const AppUpdateException('无法读取当前应用版本', code: 'app_info');
      }
      return AppVersionInfo(
        packageName: DistributionChannel.packageName,
        versionName: package.version,
        versionCode: buildNumber,
        firstInstallTime: 0,
        lastUpdateTime: 0,
      );
    }
    final result = await _channel.invokeMapMethod<String, Object?>(
      'getAppInfo',
    );
    final packageName = result?['packageName'];
    final versionName = result?['versionName'];
    final versionCode = result?['versionCode'];
    if (packageName is! String ||
        packageName.isEmpty ||
        versionName is! String ||
        versionName.isEmpty ||
        versionCode is! int ||
        versionCode <= 0) {
      throw const AppUpdateException('无法读取当前应用版本', code: 'app_info');
    }
    return AppVersionInfo(
      packageName: packageName,
      versionName: versionName,
      versionCode: versionCode,
      firstInstallTime: (result?['firstInstallTime'] as num?)?.toInt() ?? 0,
      lastUpdateTime: (result?['lastUpdateTime'] as num?)?.toInt() ?? 0,
    );
  }

  Future<bool> canRequestPackageInstalls() async {
    if (isWindowsDesktop) return true;
    return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ??
        false;
  }

  Future<void> openInstallPermission() async {
    if (isWindowsDesktop) return;
    return _channel.invokeMethod<void>('openInstallPermission');
  }

  // Keep the existing bridge method name for Android callers.
  Future<void> installApk(String path) async {
    if (isWindowsDesktop) {
      await _windowsInstaller.install(File(path).absolute.path);
      return;
    }
    return _channel.invokeMethod<void>('installApk', {'path': path});
  }
}
