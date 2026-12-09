# 从源码构建

首次检出私有仓库时请使用有访问权限的 GitHub 账号。

```powershell
git clone https://github.com/Mesting42/MestingMusic.git
cd MestingMusic
git fetch --tags
```

## Android 1.2.11（249）

使用 Flutter 3.41.9（Dart 3.11.5）、JDK 17、Android SDK 和 NDK 28.2.13676358。Gradle 使用仓库的 wrapper。配置自己的 `android/local.properties`。

```powershell
git switch --detach v1.2.11
flutter pub get
powershell -ExecutionPolicy Bypass -File .\tool\build_android_release_apk.ps1 -VersionName 1.2.11 -VersionCode 249 -FlutterSdkRoot 'D:\SDK\flutter-3.41.9'
```

将 SDK 路径替换为实际路径。脚本使用内部 `beta` flavor，构建 `arm64-v8a`，应用包名为 `com.mesting.music`。输出位于 `build/app/outputs/flutter-apk/`。固定引擎成员及说明位于 `third_party/flutter_engine/android-release/`。

Gradle 默认使用开发机调试签名。覆盖 GitHub 上安装的正式 APK 需要同包名、兼容签名及正确的版本号。用自己的密钥分发时，可通过 `tool/sign_android_release_apk.ps1` 提供自己的密钥库、别名、密码环境变量和明确的 `-ExpectedCertificateSha256`。

## Windows 1.0.38（269）

在 Windows x64 上准备 Flutter 3.41.9、Visual Studio 的「使用 C++ 的桌面开发」工作负载（含 MSVC、CMake 与 Windows SDK）、Rust MSVC 工具链，以及用于制作安装包的 Inno Setup。确保相应命令在 PATH 中，或将实际路径传给脚本。

```powershell
git switch --detach windows-v1.0.38-269
flutter pub get
powershell -ExecutionPolicy Bypass -File .\tool\build_windows_release.ps1
```

脚本构建本地酷狗服务 DLL 和 Windows x64 runner，并在 `build/windows/dist/` 输出安装包和便携 ZIP。如果无法自动定位 MSVC x64 可再分发运行库，使用 `-VCRuntimeDirectory` 指定包含 `vcruntime140.dll` 的目录。按需通过 `-SpatialMingwBin` 指定 MinGW 工具链以构建空间音频解码组件。应用内更新清单可通过 `-UpdateManifest` 传入自己的 HTTPS 地址。

## 开发验证

在目标标签执行 `flutter analyze`。Android 可运行 `flutter test --flavor beta`，Windows 可从目标标签运行 `flutter test` 并在 Windows 主机上验证对应的原生能力。账号授权、音源、音频设备和第三方服务仍需在实际运行环境验证。安装包的发布校验值见[下载与安装](DOWNLOAD.md)。

开发前可查看[架构导读](ARCHITECTURE.md)和[贡献指南](../CONTRIBUTING.md)，确认模块入口、目标分支与验证范围。
