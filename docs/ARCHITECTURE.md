# 架构导读

Mesting Music 以 Flutter 和 Dart 实现界面与业务，通过平台适配层和原生宿主使用系统媒体能力。本页适用于两个维护分支。

```mermaid
flowchart TD
    UI["Flutter 界面、导航和页面状态"] --> Domain["音乐平台、音乐库、播放与下载"]
    Domain --> Local["本地数据、缓存和账号状态"]
    Domain --> Host["平台桥接与原生宿主"]
    Domain --> Services["网易云、酷狗和汽水服务"]
    Host --> Android["Android 系统媒体与原生音频"]
    Host --> Windows["Windows 音频输出与桌面集成"]
```

## 从哪里开始

| 任务 | 入口 |
| --- | --- |
| 应用启动与导航 | `lib/main.dart`、`lib/app/` |
| 平台账号、曲库和音质入口 | `lib/features/music_platform/` |
| 队列、音频输出、播放和睡眠定时 | `lib/core/audio/`、`lib/features/player/`、`lib/features/queue/` |
| 音乐库、搜索、本地文件和下载 | `lib/features/library/`、`lib/features/search/`、`lib/features/local_music/`、`lib/features/downloads/` |
| 歌词、播放器界面和装扮 | `lib/features/lyrics/`、`lib/features/experience/`、`lib/features/themes/` |
| 本地数据和缓存 | `lib/core/database/`、`lib/core/cache/`、`lib/core/persistence/` |
| 固定依赖与验证 | `third_party/`、`test/`、`tool/` |

## 平台实现

- **Android（`main`）**。原生宿主在 `android/app/`，其中 `src/main/kotlin/` 包含音频输出、歌词悬浮和系统桥接，`src/main/cpp/` 包含原生音效桥接。Android 正式包从仓库构建脚本进入。
- **Windows（`windows`）**。桌面侧栏、窗口区域和播放栏在 `lib/app/windows/`，Windows runner、独立桌面歌词窗口和部分原生音效实现位于 `windows/runner/`。打包脚本生成 x64 安装版和便携包。
- **酷狗原生服务**。Rust 实现及构建入口随 `third_party/md3music/rust/` 保存。其他本地组件的来源以各目录内的许可、来源说明和锁定依赖为准。

请从对应分支查看以上目录。[构建指南](BUILD.md) · [源码与发布标签](SOURCE.md) · [贡献指南](../CONTRIBUTING.md)
