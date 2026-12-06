import 'package:flutter/services.dart';

enum NeteaseOfficialFreeListenLaunch { opened, notInstalled, unavailable }

enum NeteaseOfficialFreeListenStatus {
  opening('正在读取网易云任务…', busy: true),
  waitingForReturn('请在网易云完成任务，然后返回 Mesting。', busy: true),
  refreshing('正在刷新网易云时长…', busy: true),
  refreshed('已刷新网易云免费听时长。'),
  refreshFailed('暂未获取最新时长，可下拉重试。'),
  entryMissing('当前账号暂无可打开的网易云免费听任务。'),
  entryReadFailed('读取网易云任务失败，请稍后重试。'),
  notInstalled('请先安装官版网易云音乐。'),
  launchFailed('当前无法打开网易云免费听任务。'),
  interrupted('本次打开已中断，可重新尝试。');

  const NeteaseOfficialFreeListenStatus(this.message, {this.busy = false});
  final String message;
  final bool busy;
}

/// Reports whether Android dispatched the task. Return and reward status use
/// the app lifecycle and the separate balance read.
Future<NeteaseOfficialFreeListenLaunch> openNeteaseOfficialFreeListen(
  Uri entry,
) async {
  const channel = MethodChannel('com.mesting.music/netease_free_listen');
  try {
    return switch (await channel.invokeMethod<String>(
      'open',
      entry.toString(),
    )) {
      'opened' => NeteaseOfficialFreeListenLaunch.opened,
      'notInstalled' => NeteaseOfficialFreeListenLaunch.notInstalled,
      _ => NeteaseOfficialFreeListenLaunch.unavailable,
    };
  } on MissingPluginException {
    return NeteaseOfficialFreeListenLaunch.unavailable;
  } on PlatformException {
    return NeteaseOfficialFreeListenLaunch.unavailable;
  }
}
