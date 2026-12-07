# Mesting Music

<div align="center">

<p><img src="assets/branding/mesting-app-icon.png" width="128" alt="Mesting Music 应用图标" /></p>

<p><strong>An Apple Music–inspired player for Android and Windows, built with Flutter.</strong><br />
在 Android 和 Windows 上使用网易云音乐、酷狗音乐与汽水音乐，体验 Apple Music 风格的播放器、大字歌词与液态玻璃界面。</p>

[![Flutter 3.41.9](https://img.shields.io/badge/Flutter-3.41.9-02569B?logo=flutter)](docs/BUILD.md) [![Platform: Android and Windows](https://img.shields.io/badge/Platform-Android%20%7C%20Windows-green)](#正式版本) [![Android 1.2.5](https://img.shields.io/badge/Android-1.2.5-blue)](https://github.com/Mesting42/MestingMusic/releases/tag/v1.2.5) [![Windows 1.0.34](https://img.shields.io/badge/Windows-1.0.34-blue)](https://github.com/Mesting42/MestingMusic/releases/tag/windows-v1.0.34-258)

<p>
  <a href="docs/SOURCE.md">项目说明</a> ·
  <a href="#正式版本">下载最新版</a> ·
  <a href="#功能特性">功能特性</a> ·
  <a href="#快速开始">构建指南</a> ·
  <a href="CHANGELOG.md">版本历史</a> ·
  <a href="CONTRIBUTING.md">贡献指南</a>
</p>

</div>

<p align="center">
  <a href="docs/screenshots/android/discover-recommendations.jpg"><img src="docs/screenshots/android/discover-recommendations.jpg" width="185" alt="Android · 默认主题发现页" /></a>
  <a href="docs/screenshots/android/bikini-bottom-discover.jpg"><img src="docs/screenshots/android/bikini-bottom-discover.jpg" width="185" alt="Android · 比奇堡主题发现页" /></a>
  <a href="docs/screenshots/android/now-playing-cover.jpg"><img src="docs/screenshots/android/now-playing-cover.jpg" width="185" alt="Android · 全屏封面播放器" /></a>
  <a href="docs/screenshots/android/portrait-lyrics.jpg"><img src="docs/screenshots/android/portrait-lyrics.jpg" width="185" alt="Android · 竖屏大字歌词" /></a>
  <br />
  <sub>默认主题发现页 · 比奇堡主题发现页 · 全屏封面播放器 · 竖屏大字歌词</sub>
</p>

<p align="center">
  <a href="docs/screenshots/windows/discover-lyrics-sidebar.png"><img src="docs/screenshots/windows/discover-lyrics-sidebar.png" width="740" alt="Windows · 桌面发现与右侧歌词" /></a>
  <br />
  <sub>Windows · 桌面发现与右侧歌词</sub>
</p>

Mesting Music 是一款面向 Android 和 Windows 的独立音乐播放器。它在统一界面中接入网易云音乐、酷狗音乐和汽水音乐，按平台与账号保留各自的音乐库和播放状态，也支持导入本地音乐。两端提供各自的触屏或桌面布局。

> **版本说明**　Android 与 Windows 独立发布，版本号分别维护。Android 源码在 `main`，Windows 源码在 `windows`。访问源码及安装包需要仓库授权。
>
> **使用说明**　内容、音质、试听、下载资格与听歌统计由对应音乐平台判定。详见[常见问题](docs/FAQ.md)。

---

## <img src="docs/readme-icons/releases.png" width="23" height="20" alt="" />正式版本

| 系统 | 当前正式版 | Release 附件 |
| --- | --- | --- |
| Android ARM64 | 1.2.5（233） | [APK 与 SHA-256 校验文件](https://github.com/Mesting42/MestingMusic/releases/tag/v1.2.5) |
| Windows 10/11 x64 | 1.0.34（258） | [安装版、便携版与 SHA-256 校验文件](https://github.com/Mesting42/MestingMusic/releases/tag/windows-v1.0.34-258) |

安装、覆盖升级、便携包解压及校验方法见[下载与安装](docs/DOWNLOAD.md)。

## <img src="docs/readme-icons/history.png" width="23" height="20" alt="" />版本历史

- **Android 1.2.5**支持按歌名、歌手或专辑在网易云和酷狗音乐库中筛选歌曲，修复标签栏玻璃胶囊裁切，改善网易云遇到不可用音源时的自动续播。
- **Windows 1.0.34**更新蓝白粒子鲸与五彩琉璃神凤歌词特效，调整音源和下载音质弹窗，修正网易云一起听累计时长的读取与刷新。

[查看各版本的完整更新记录](CHANGELOG.md)

---

## <img src="docs/readme-icons/features.png" width="23" height="20" alt="" />功能特性

本节对应 Android **1.2.5（233）** 和 Windows **1.0.34（258）**。账号、地区、曲目权益及平台服务状态会影响实际可用性。

### 网易云音乐

- **发现与搜索**　浏览推荐、排行榜、精品歌单、新碟与私人 FM。可搜索歌曲、专辑、歌手等内容，并查看可用的歌曲评论和 MV。
- **音乐库与云盘**　查看喜欢的音乐、创建或收藏的歌单、最近播放和音乐云盘。云盘支持通过文件选择器上传，Android 1.2.5 可在音乐库歌曲页按歌名、歌手或专辑筛选收藏。
- **播放与下载**　查看实际音源和可用音质。会员下载按曲目核验官方档位资格，下载音质和来源可独立选择。Android 自动续播遇到不可用音源或音频打开失败时会尝试下一首。
- **账号与互动**　支持多账号切换、个人资料、状态、消息、签到和会员服务入口，以及听歌识曲。可邀请好友一起听、通过私信卡片加入房间，并在播放器查看房间状态。Windows 1.0.34 修正了按好友读取和刷新官方一起听累计时长的逻辑。
- **听歌足迹**　云村听歌足迹支持按周、月、年查看平台统计和可用的唱片墙。符合条件的实际播放可提交官方统计，入账以平台读回结果为准。

### 酷狗音乐

- **发现与搜索**　查看推荐、榜单、歌单、歌曲、歌手、专辑与可用的 MV，也可打开有声书和听歌识曲。
- **音乐库与播放**　管理喜欢的音乐、歌单、收藏与最近播放，查看已下载内容，按资源与账号权限选择可用音质。Android 1.2.5 支持按歌名、歌手或专辑筛选收藏歌曲。
- **个人中心**　支持多账号切换，提供听歌统计、乐龄、听歌等级、徽章、好友、访客、消息中心、签到和会员入口。部分官方统计需要为同一账号补充官方授权。
- **一起听**　支持好友邀请、房间播放及房间氛围。房间内的完整播放、试听与续播取决于账号和曲目权限。Android 可在房间允许时使用语音对讲，需麦克风授权。
- **音效与歌词**　提供酷狗音效入口、歌词与播放设置。Windows 提供桌面音效、输出设备选择和独立桌面歌词窗口。

### 汽水音乐

- **发现与搜索**　支持汽水独立的发现页、推荐内容、歌单和听歌模式，能搜索歌曲和歌手。Windows 还展示热门歌单、场景音乐与榜单分类。
- **登录与音乐库**　两端提供汽水扫码入口。可查看个人资料、关注与粉丝、喜欢的歌曲、可用的歌单、最近播放与已下载列表。账号权限和服务状态会影响列表内容及操作结果。
- **播放、歌词与音效**　提供汽水歌曲播放、歌词及汽水音效入口。曲目是否可播、可用音质、试听与已下载内容的可用性取决于平台返回与账号资格。
- **听歌时长**　统计页分别显示平台返回的「官方累计」和「Mesting 本机记录」。提交状态可能显示「尚未确认」，新增时长及最近播放是否记入官方账号，以平台回读为准。
- **当前未提供**　两个正式版本的汽水入口均未提供一起听、听歌识曲、有声书或签到奖励。播放兼容性和统计同步的限制见[汽水音乐使用说明](docs/QISHUI.md)。

### 一起听与官版同步

- **各自账号一起听**　两个人都使用 Mesting Music，可以分别用自己的网易云账号加入同一个网易云房间，或分别用自己的酷狗账号加入同一个酷狗房间。房间同步曲目与播放进度。
- **网易云房间音源**　双方可完整播放官方音源时优先使用官方音源。任一方缺少会员权限或官方音源不可完整播放时，客户端按双方可用性尝试同曲备用音源。可在房间手动选源，队列中不同曲目可以使用官方或第三方音源。已登录且可用的酷狗概念版账号也可作为网易云同曲补源。
- **酷狗房间音源**　按双方各自的概念版账号权益和曲目可用性选择播放资格。双方均可完整播放时可一起听完整版，试听曲目按对应权限播放。
- **听歌数据上报**　网易云向当前官版账号上报符合条件的官方音源收听。**使用第三方在线音源播放时，只保留本机记录，不向网易云官版上报**。已下载文件按单独的录音匹配与官方权限规则核验。酷狗开启播放同步后可向当前账号提交符合条件的播放记录和实际收听时长；官版入账以平台回读为准。

### 酷狗概念版会员与消息提醒

- **自动签到与广告奖励**　可分别开启自动签到与自动广告领取。已保存有效的酷狗登录后，即使当前切换到网易云或汽水，应用启动后也可按设置为酷狗账号执行领取。奖励、每日次数和最终到账以平台回执为准。
- **Android 后台消息提醒**　支持网易云和酷狗的消息通知，包括支持的好友邀请及消息类别。送达取决于账号状态、类别设置、系统通知权限和后台运行限制。

### 音效、装扮与本地音乐

- **九种音效**　网易云与酷狗播放可使用 3D 丽音、超重低音、空间音效、演唱会、声乐古风、纯净人声、5.1 全景、3D 旋转和黑胶唱片。空间音效是界面中的预设名称。实际处理链、输出与可用性取决于客户端、设备及音效适用条件。
- **社区与明星音效**　网易云音效页可浏览社区、耳机与明星分类，应用支持的条目时会启用本地均衡器并保存对应预设。
- **个性装扮**　提供播放器样式、启动页、分享卡片、听歌纪念卡、胶囊播放器外观、配色套装、歌词样式、头像挂件、个人主页特效、进度条角色与轨道，以及深浅色模式。Android 首屏截图展示「比奇堡奇遇」应用主题。
- **下载与文件管理**　按曲目和账号权益核验可下载的来源及音质。可选择系统授权的下载目录、管理任务、导出已下载的音乐文件，或从文件及目录导入本地音乐。

### 两端共用与设备特色

- **两端共用**　导入本地音乐、管理下载任务、查看待播队列、切换顺序或循环与随机播放、设置睡眠定时。播放器提供大字歌词、偏移微调、封面取色、深浅主题与个性化装扮。
- **Android**　支持手机与平板、浮动标签栏、胶囊播放器、后台媒体控制、悬浮歌词，以及兼容设备上的状态栏歌词和灵动岛歌词。可选择完整玻璃效果版、性能版与动态性能模式。
- **Windows**　提供侧栏、桌面曲目表、播放栏、窗口按钮样式、右侧歌词栏和独立桌面歌词窗口。支持桌面音效、均衡器和输出设备切换。部分高规格音质与空间音频取决于音源、解码组件和设备。

---

## <img src="docs/readme-icons/architecture.png" width="23" height="20" alt="" />架构说明

### 客户端架构

```mermaid
flowchart TD
    UI["Flutter 界面与导航"] --> Features["音乐平台、音乐库、播放和下载"]
    Features --> Services["网易云、酷狗与汽水服务"]
    Features --> Storage["本地数据库与缓存"]
    Features --> Bridge["系统能力与原生媒体桥接"]
    Bridge --> Android["Android 宿主"]
    Bridge --> Windows["Windows 桌面宿主"]
```

### 主要组件

- **共享业务**涵盖平台适配、账号、搜索、资料库、播放、下载和歌词。
- **原生宿主**接入系统媒体会话、音频设备、歌词窗口和其他系统功能。
- **酷狗原生服务**使用随源码提供的 Rust 实现。其他本地组件及固定依赖位于 `third_party/`。

[模块入口与平台实现](docs/ARCHITECTURE.md)

---

## <img src="docs/readme-icons/build-release.png" width="23" height="20" alt="" />构建与发布流程

| 平台 | 源码分支 | 当前发布标签 | 构建产物 |
| --- | --- | --- | --- |
| Android | [`main`](https://github.com/Mesting42/MestingMusic/tree/main) | [`v1.2.5`](https://github.com/Mesting42/MestingMusic/tree/v1.2.5) | ARM64 APK |
| Windows | [`windows`](https://github.com/Mesting42/MestingMusic/tree/windows) | [`windows-v1.0.34-258`](https://github.com/Mesting42/MestingMusic/tree/windows-v1.0.34-258) | x64 安装程序和便携 ZIP |

维护者从对应平台构建产物，经签名或打包并核对校验值后上传 GitHub Releases。Release 页面源码归档来自同版本标签。 [源码与发布标签](docs/SOURCE.md)

---

## <img src="docs/readme-icons/previews.png" width="23" height="20" alt="" />更多界面预览

以下按 Android 和 Windows 分开展示。点击图片可查看原图。

### Android · 横屏歌词与粒子特效

<p align="center">
  <a href="docs/screenshots/android/landscape-lyrics.jpg"><img src="docs/screenshots/android/landscape-lyrics.jpg" width="720" alt="Android · 横屏双栏歌词" /></a>
  <br />
  <sub>横屏双栏歌词</sub>
</p>

<p align="center">
  <a href="docs/screenshots/android/blue-whale-lyrics.jpg"><img src="docs/screenshots/android/blue-whale-lyrics.jpg" width="720" alt="Android · 蓝白粒子鲸歌词特效" /></a>
  <br />
  <sub>蓝白粒子鲸歌词特效</sub>
</p>

### Android · 灵动岛歌词与状态栏歌词

<p align="center">
  <a href="docs/screenshots/android/island-lyrics.png"><img src="docs/screenshots/android/island-lyrics.png" width="360" alt="Android · 灵动岛歌词" /></a>
  <br />
  <sub>灵动岛歌词</sub>
</p>

<p align="center">
  <a href="docs/screenshots/android/status-bar-lyrics-preview.png"><img src="docs/screenshots/android/status-bar-lyrics-preview.png" width="360" alt="Android · 状态栏歌词显示效果" /></a>
  <br />
  <sub>状态栏歌词</sub>
</p>

灵动岛歌词适用于兼容设备。[查看状态栏歌词的布局与颜色设置](docs/SCREENSHOTS.md#灵动岛与状态栏歌词)。

### Android · 平台切换、听歌统计与一起听

<p align="center">
  <a href="docs/screenshots/android/switch-music-platform.jpg"><img src="docs/screenshots/android/switch-music-platform.jpg" width="220" alt="Android · 切换音乐平台" /></a>
  <a href="docs/screenshots/android/netease-listening-footprint.jpg"><img src="docs/screenshots/android/netease-listening-footprint.jpg" width="220" alt="Android · 网易云云村听歌足迹" /></a>
  <a href="docs/screenshots/android/kugou-together-atmosphere.jpg"><img src="docs/screenshots/android/kugou-together-atmosphere.jpg" width="220" alt="Android · 酷狗一起听房间氛围" /></a>
  <br />
  <sub>切换音乐平台 · 网易云云村听歌足迹 · 酷狗一起听房间氛围</sub>
</p>

### Android · 音效预设与社区音效

<p align="center">
  <a href="docs/screenshots/android/netease-sound-effects-presets.jpg"><img src="docs/screenshots/android/netease-sound-effects-presets.jpg" width="220" alt="Android · 网易云音效预设" /></a>
  <a href="docs/screenshots/android/netease-sound-effects-community.jpg"><img src="docs/screenshots/android/netease-sound-effects-community.jpg" width="220" alt="Android · 网易云社区与明星音效" /></a>
  <br />
  <sub>网易云音效预设 · 社区与明星音效</sub>
</p>

[查看全部 27 张 Android 界面预览](docs/SCREENSHOTS.md)

### Windows 界面预览

#### 桌面发现与右侧歌词

<p align="center">
  <a href="docs/screenshots/windows/discover-lyrics-sidebar.png"><img src="docs/screenshots/windows/discover-lyrics-sidebar.png" width="740" alt="Windows · 桌面发现与右侧歌词" /></a>
  <br />
  <sub>桌面发现与右侧歌词</sub>
</p>

#### 一起听小窗与全屏播放器

<p align="center">
  <a href="docs/screenshots/windows/together-popup.png"><img src="docs/screenshots/windows/together-popup.png" width="365" alt="Windows · 一起听小窗" /></a>
  <a href="docs/screenshots/windows/together-fullscreen.png"><img src="docs/screenshots/windows/together-fullscreen.png" width="365" alt="Windows · 一起听全屏播放器" /></a>
  <br />
  <sub>一起听小窗 · 一起听全屏播放器</sub>
</p>

#### 全屏歌词特效与场景选择

<p align="center">
  <a href="docs/screenshots/windows/immersive-lyrics.png"><img src="docs/screenshots/windows/immersive-lyrics.png" width="365" alt="Windows · 全屏歌词特效" /></a>
  <a href="docs/screenshots/windows/lyric-effects-picker.png"><img src="docs/screenshots/windows/lyric-effects-picker.png" width="365" alt="Windows · 歌词特效选择" /></a>
  <br />
  <sub>全屏歌词特效 · 歌词特效选择</sub>
</p>

#### 欢迎页与个人主页

<p align="center">
  <a href="docs/screenshots/windows/welcome-sign-in.png"><img src="docs/screenshots/windows/welcome-sign-in.png" width="365" alt="Windows · 欢迎页与平台登录" /></a>
  <a href="docs/screenshots/windows/profile-library.png"><img src="docs/screenshots/windows/profile-library.png" width="365" alt="Windows · 个人主页与音乐库" /></a>
  <br />
  <sub>欢迎页与平台登录 · 个人主页与音乐库</sub>
</p>

[查看完整 Windows 图集](docs/SCREENSHOTS.md#windows-界面预览)

---

## <img src="docs/readme-icons/quickstart.png" width="23" height="20" alt="" />快速开始

### 前置要求

- 两端使用 Flutter **3.41.9** 与 Dart **3.11.5**。
- Android 构建需要 JDK 17、Android SDK 和 NDK **28.2.13676358**。
- Windows 构建需要 Visual Studio 的「使用 C++ 的桌面开发」工作负载、Windows SDK、Rust MSVC 工具链和 Inno Setup。

### 1. 克隆仓库

```powershell
git clone https://github.com/Mesting42/MestingMusic.git
cd MestingMusic
git fetch --tags
```

### 2. 检出版本与安装依赖

Android 使用 `git switch --detach v1.2.5`。Windows 使用 `git switch --detach windows-v1.0.34-258`。选好平台后执行 `flutter pub get`。

### 3. 构建目标平台

```powershell
# Android：将 SDK 路径替换为本机目录
powershell -ExecutionPolicy Bypass -File .\tool\build_android_release_apk.ps1 -VersionName 1.2.5 -VersionCode 233 -FlutterSdkRoot 'D:\SDK\flutter-3.41.9'

# Windows：在 Windows 发布标签中运行
powershell -ExecutionPolicy Bypass -File .\tool\build_windows_release.ps1
```

构建工具、输出目录、自行签名与测试命令见[构建指南](docs/BUILD.md)。

## <img src="docs/readme-icons/project-tree.png" width="23" height="20" alt="" />项目结构

```text
lib/app/       应用启动、导航和桌面界面（Windows 分支）
lib/core/      播放、平台桥接、缓存与数据库
lib/features/  平台服务、音乐库、歌词、搜索、主题等功能
android/       Android 宿主与原生代码
windows/       Windows runner、桌面歌词和原生音频桥接（Windows 分支）
assets/        品牌、主题、歌词与版本资源
third_party/   固定依赖、Rust 原生服务、补丁与来源声明
test/          回归测试
tool/          构建与验证脚本
docs/          下载、构建、源码说明和界面预览
```

## <img src="docs/readme-icons/tech-stack.png" width="23" height="20" alt="" />技术栈

| 部分 | 技术 |
| --- | --- |
| 客户端与状态 | Flutter、Dart、Riverpod、go_router |
| 播放与存储 | just_audio、audio_service、Drift |
| Android 宿主 | Kotlin、Gradle、Android NDK |
| Windows 宿主 | C++、CMake、MSVC |
| 酷狗原生服务 | Rust |

[固定依赖与来源索引](docs/DEPENDENCIES.md)

## <img src="docs/readme-icons/settings.png" width="23" height="20" alt="" />配置说明

- **音乐平台**　从欢迎页选择平台并按页面指引授权。汽水扫码、签名服务设置和各类状态见[汽水音乐使用说明](docs/QISHUI.md)。
- **播放与外观**　可按资源和设备选择音质、输出设备、主题及歌词样式。Android 可在性能版、完整玻璃效果版和动态性能模式间切换。
- **本机开发**　Android 使用自己的 `android/local.properties`。Windows 打包可指定 MSVC 运行库目录及可选空间音频工具链，参数见[构建指南](docs/BUILD.md)。

## <img src="docs/readme-icons/development.png" width="23" height="20" alt="" />开发说明

- **业务改动**　从 `lib/features/` 找对应功能。播放队列、音源准备和音频输出主要在 `lib/core/audio/`。
- **平台改动**　按目标端选择 `main` 或 `windows`。共享改动在两端各自验证，涉及账号、原生音频或界面交互的部分记录实际测试环境。
- **提交前检查**　在对应分支执行 `flutter analyze` 和相关测试，具体命令与 PR 流程见[贡献指南](CONTRIBUTING.md)。

## <img src="docs/readme-icons/faq.png" width="23" height="20" alt="" />常见问题

- **在哪里下载？** 使用有访问权限的 GitHub 账号打开对应发布页，在 **Assets** 下载目标安装包。
- **Android 为什么无法覆盖安装？** 检查 ARM64、包名、签名与版本号是否兼容，卸载前先备份本机数据。
- **Windows 便携包怎么启动？** 完整解压后运行 `mesting_music.exe`，保留同目录的 DLL 和 `data` 文件夹。
- **为什么某档音质不可用？** 曲目资源、平台版权、地区和账号资格都会影响可用性。

[完整 FAQ](docs/FAQ.md)

---

## <img src="docs/readme-icons/credits.png" width="23" height="20" alt="" />致谢

感谢以下项目的作者和贡献者。

- [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) 提供酷狗听歌时长、最近播放、评论与 MV 的接口参考。
- [liquid_glass_easy](https://github.com/AhmeedGamil/liquid_glass_easy) 提供玻璃折射、模糊和形变渲染。
- [liquid_glass_widgets](https://github.com/sdegenaar/liquid_glass_widgets) 提供液态玻璃控件与交互示例。
- [Flutter](https://flutter.dev/) 支撑 Android 与 Windows 客户端的界面开发。
- [Riverpod](https://pub.dev/packages/flutter_riverpod) 用于应用状态管理。
- [just_audio](https://github.com/ryanheise/just_audio) 提供音频播放基础。
- [audio_service](https://pub.dev/packages/audio_service) 用于后台播放与系统媒体控制。

完整的实现来源、固定版本、许可及原作者声明见[致谢与来源清单](docs/ACKNOWLEDGEMENTS.md)。

## <img src="docs/readme-icons/contribute.png" width="23" height="20" alt="" />反馈与贡献

欢迎提交问题、功能建议、文档修订与代码改动。反馈时附应用版本、系统、设备、音乐平台及复现步骤，截图或日志请先脱敏。 [新建 Issue](https://github.com/Mesting42/MestingMusic/issues/new/choose) · [贡献指南](CONTRIBUTING.md)

## <img src="docs/readme-icons/licenses.png" width="23" height="20" alt="" />第三方许可

Mesting Music 是独立应用，界面灵感来自 Apple Music。音乐、歌词、封面、商标、角色及第三方组件适用各自的权利和许可声明。 [第三方声明](NOTICE.md)
