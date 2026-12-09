# Flutter Windows 接入补充

Android 和 Windows 引入同一个 `ring_download_sdk` 包，采用同一 SDK 版本。Windows 使用独立应用标识（例如 `music-windows`）和对应 EXE 下载，APK 应用仍使用原标识。发布 SDK 不会改动已安装 APK 或宿主内嵌的旧依赖。

Windows 使用 `RingDownloadRequest.versionCode`；原有 Android `androidVersionCode` 继续兼容。后台 health 的 `version_code` 通过 `latestRelease()` 自动读取。已有业务后台可直接构造请求：

```dart
final sdk = RingDownloadSdk(const RingDownloadConfig(
  appId: 'music-windows',
  enableP8P: true,
  allowSharing: false,
));
final request = await sdk.latestRelease();
// 宿主按自己的版本规则比较 request.versionCode 与 PackageInfo.buildNumber。
final task = sdk.download(request);
final receipt = await task.completed;
await receipt.revalidate();
// 此后由宿主原有安装器消费 receipt.file。SDK 不自动执行 EXE。
await sdk.dispose();
```

当前开发版在 Windows 上启用 P8P 后，接收端默认先发 ICE 检查。需要对照旧行为时可显式设置 `p8pReceiverFirstIce: false`。

Windows 初版只接收，HTTPS 立即开始，RTC 与 HTTPS 共用有界预取、逐片和整包校验流程；1.2.8 最多 8 个物理请求、32 片/32 MiB 组合缓冲，128 片前瞻仅用于选片。尚未实现 Windows 网络费用分类，网络返回 `unknown`，下载遵守服务端允许联网接收的策略；缓存分享和上传禁用。业务更新清单、用户资格、安装参数和管理员权限仍由宿主处理。

需要 Visual Studio 2022 C++ 构建工具、CMake 和 Windows SDK。中文 Windows 编译 `flutter_webrtc 1.6.2+hotfix.3` 时，将下列设置放在宿主 `windows/CMakeLists.txt` 的插件子目录和 `generated_plugins.cmake` 之前，使 UTF-8 源码不被当前 ANSI 代码页解释：

```cmake
if(MSVC)
  add_compile_options(/utf-8)
endif()
```

此设置仅用于 Windows 工程，无需修改共享依赖或 Android 原生代码。Flutter 的插件链接生成需要系统开发者模式或一次有权限的构建终端；不要把 Windows 构建目录、插件链接或本机工具路径提交为 SDK 源码。

HTTPS 回退完成不等于 RTC 已供片。原生验收应分别核对校验后的 RTC 字节、整包 SHA、取消、原生释放结果，并记录设备和网络，不能据单轮下载推算百兆带宽或所有网络的稳定性。
