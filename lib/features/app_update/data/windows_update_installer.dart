import 'dart:io';

import 'package:flutter/services.dart';

/// Launches a verified Inno installer and hands off only an installed copy.
/// A portable copy can still open the regular installation wizard.
class WindowsUpdateInstaller {
  static const _chrome = MethodChannel('com.mesting.music/window_chrome');
  late final Directory _appDirectory = File(Platform.resolvedExecutable).parent;
  late final bool isInstalledCopy = _findUninstaller();

  bool _findUninstaller() {
    try {
      final base = _appDirectory.path;
      return _appDirectory.listSync(followLinks: false).whereType<File>().any((
        file,
      ) {
        final name = file.path.split(Platform.pathSeparator).last;
        return RegExp(
              r'^unins\d{3}\.exe$',
              caseSensitive: false,
            ).hasMatch(name) &&
            File(
              '$base${Platform.pathSeparator}${name.substring(0, name.length - 3)}dat',
            ).existsSync();
      });
    } on FileSystemException {
      return false;
    }
  }

  Future<void> install(String path) async {
    if (!isInstalledCopy) {
      await Process.start(path, const [], mode: ProcessStartMode.detached);
      return;
    }
    final file = File(path);
    final logPath =
        '${file.parent.path}${Platform.pathSeparator}windows-update-install.log';
    await Process.start(path, [
      '/VERYSILENT',
      '/SUPPRESSMSGBOXES',
      '/NORESTART',
      '/NOCLOSEAPPLICATIONS',
      '/NORESTARTAPPLICATIONS',
      '/DIR=${_appDirectory.path}',
      '/MESTINGPID=$pid',
      '/LOG=$logPath',
    ], mode: ProcessStartMode.detached);
    // Posting the regular close command lets the runner release its windows
    // and native plugins through the same teardown as a normal user exit.
    await _chrome.invokeMethod<void>('close');
  }
}
