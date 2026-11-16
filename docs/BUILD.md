# 从源码构建 1.1.34

## 环境

- Flutter **3.41.9**（Dart 3.11.5）；生产 beta flavor 的引擎校验固定于该 SDK 对应修订。
- JDK 17；原构建使用 17.0.20.1+1、Gradle wrapper 8.14。
- Android SDK 和 NDK **28.2.13676358**；配置自己的 `android/local.properties`，不提交本机路径。
- Windows PowerShell，用于仓库提供的构建脚本。

## 获取与构建

```powershell
git clone https://github.com/Mesting42/MestingMusic.git
cd MestingMusic
git checkout v1.1.34
flutter pub get
powershell -ExecutionPolicy Bypass -File .\tool\build_android_release_apk.ps1 -VersionName 1.1.34 -VersionCode 155 -FlutterSdkRoot 'D:\SDK\flutter-3.41.9'
```

将 SDK 路径替换为自己的路径。脚本显式指定版本，避免沿用历史默认参数；使用内部 `beta` flavor，但安装包名仍为 `com.mesting.music`。输出为 `build/app/outputs/flutter-apk/app-beta-release.apk`。本地路径依赖、固定原生库和许可证已随快照提供，不需要获取维护者私有配置。

`third_party/flutter_engine/android-release/` 中保留固定 ARM 引擎成员及校验清单。不要随意升级 Flutter 或替换这些文件；引擎说明见该组件的 README。酷狗 Rust 原生库源码和构建入口位于 `third_party/md3music/rust/` 与 `tool/build_md3_beta_native.ps1`。

## 签名

仓库 Gradle 配置默认使用开发机 debug key，**自行构建产物不等于 Releases 的原签名 APK**，通常无法直接覆盖官方分发的 Mesting 安装。原发布私钥及密码不进入仓库。

需要自己的分发签名时，使用 `tool/sign_android_release_apk.ps1`，通过 `-KeyStore`、`-KeyAlias` 和密码环境变量提供自己的密钥；同时将 `-ExpectedCertificateSha256` 显式设为自己的证书摘要，脚本默认摘要属于现有发布身份。不得把密钥或密码加入 Git。

## 测试

```powershell
flutter analyze
flutter test --flavor beta
```

完整历史测试集中有既有失败与设备相关条件，不能据此承诺全套均通过。1.1.34 发布说明只记录该版已有的相关回归结果。本次发布整理未重新构建或运行产品测试。
