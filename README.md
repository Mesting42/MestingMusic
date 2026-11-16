<div align="center">

<img src="assets/branding/mesting-app-icon.png" width="112" alt="Mesting Music 图标" />

# Mesting Music

**把喜欢的音乐，放进喜欢的界面。**

面向 Android 的三平台音乐播放器 · iOS 26 Apple Music 风格 · 液态玻璃交互

![Version](https://img.shields.io/badge/version-1.1.34-E74758)
![Android](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-3.41.9-02569B?logo=flutter)

[下载安装](https://github.com/Mesting42/MestingMusic/releases/latest) · [功能亮点](#功能亮点) · [界面预览](docs/SCREENSHOTS.md) · [构建指南](docs/BUILD.md) · [常见问题](docs/FAQ.md)

</div>

<p align="center">
  <img src="docs/screenshots/discover.jpg" width="240" alt="发现页与液态玻璃底栏" />
  <img src="docs/screenshots/player.jpg" width="240" alt="沉浸式全屏播放器" />
  <img src="docs/screenshots/lyrics.jpg" width="240" alt="Apple Music 风格大字歌词" />
</p>

Mesting Music 将**网易云音乐、酷狗音乐、汽水音乐**放进统一的 Android 界面。保留各平台账号与音乐数据，以大标题、沉浸封面、流动歌词、悬浮胶囊播放器和液态玻璃导航组织日常听歌体验。界面灵感来自 iOS 26 的 Apple Music；本项目为独立应用，与 Apple 及上述音乐平台无官方隶属关系。

本仓库是 Mesting Music 的正式版本发布仓库，从 **1.1.34 / Android code155** 的完整产品源码快照开始维护；当前暂设私有。下载入口位于 [Releases](https://github.com/Mesting42/MestingMusic/releases)，安装包名为 **Mesting Music1.1.34.apk**。

## 功能亮点

### 01 · 熟悉的 Apple Music 气质，更自由的 Android 体验

- **iOS 26 Apple Music 风格**：大标题、圆角卡片、封面取色背景、深浅色界面与沉浸式播放布局。
- **液态玻璃交互**：悬浮底栏、胶囊播放器、菜单及选择控件使用统一玻璃材质，配合平滑的展开、收回和页面过渡。
- **完整与性能两种模式**：可按设备选择玻璃表现与绘制预算；性能模式仍保留所选样式的基础动效和音乐装饰。
- **手机与平板布局**：适配不同宽度，平板导航居中显示，常用控制保持触手可及。

### 02 · 三平台无感切换，多账号独立管理

- 在网易云、酷狗与汽水之间切换，无需为更换音乐平台退出应用。
- 已登录账号可保留授权并快捷切换；登录过期或平台要求验证时，需要重新授权。
- 按平台和账号隔离音乐数据与播放状态，避免收藏、歌单和账号信息混在一起。
- 切回时恢复对应账号的歌曲、队列和进度，并保持暂停，便于主动继续播放。

“无感切换”指有效授权下的快捷切换与状态恢复，不代表跨平台共享会员权益或自动合并曲库。

### 03 · 网易云与酷狗听歌时长，与官版保持连接

支持**网易云、酷狗官方听歌统计的读取与真实收听上报**，可以在应用中查看平台提供的时长、足迹和统计页面。维护者已确认这两个平台的实际账号同步体验，并提供了本页的统计截图。

- **网易云**：云村听歌足迹，按周、月、年查看平台返回的统计；官方音源按真实收听上报；第三方在线流不计入官方上报。已完成的本地下载，仅在同一录音、当前官方会员和完整播放权限均核验后，才为后续真实收听申请同步，不追溯历史。
- **酷狗**：账号听歌时长、听歌统计及相关账号资料；部分统计能力需要补充同账号的酷狗官方授权。
- 平台最终入账、统计延迟和展示口径由各自服务器决定；此功能不承诺每次播放立即计入或所有账号结果完全一致。
- **汽水不在本次官方时长同步声明范围内。**

<p align="center">
  <img src="docs/screenshots/netease-statistics.jpg" width="240" alt="网易云云村听歌足迹" />
  <img src="docs/screenshots/kugou-statistics.png" width="240" alt="酷狗听歌统计" />
  <img src="docs/screenshots/accounts.png" width="240" alt="酷狗多账号与官方授权管理" />
</p>

### 04 · 播放器也可以有自己的个性

- **七种封面样式**：沉浸封面、黑胶唱片、流光唱片、星环脉冲、液态频谱、音律声环与玩转奶茶。
- **角色进度条**：提供角色与同系列轨道，也支持自定义搭配，让进度随播放移动。
- **主题与装扮**：全应用主题、启动页、播放器样式、头像与个人页特效集中管理。
- **音乐响应动效**：唱片旋转、频谱与角色动画随所选样式呈现；后台、隐藏页面和系统减少动态效果策略会影响动效。

### 05 · 从找歌到收藏，听歌流程更完整

| 能力 | 使用体验 |
| --- | --- |
| 发现与搜索 | 访问平台提供的推荐、榜单、歌单、歌曲、专辑、歌手和 MV；内容因平台而异 |
| 音乐库与收藏 | 查看喜欢的音乐、自建歌单与最近播放，收藏操作对接当前账号 |
| 歌词 | Apple Music 风格大字歌词、滚动与高亮显示，支持全局偏移及单曲微调 |
| 待播队列 | 顺序、循环、随机与队列管理，切换账号时保留独立状态 |
| 音源与音质 | 显示实际音源，可手动选择；实际可播音质由账号权限和资源决定 |
| 下载与离线 | 下载管理、任务恢复、完成下载文件优先播放，降低对在线解析的依赖 |
| 网易云会员下载 | 逐档读取真实下载资格，默认选择已确认的最高官方音质，也可手动选档或下载来源 |
| 歌曲与 MV 评论 | 阅读支持平台的评论，进行账号权限允许的互动；评论来源与播放权限分别处理 |
| 更多控制 | 均衡器、睡眠定时、后台播放与系统媒体控制 |

各平台能力存在差异，不将某个平台独有入口描述为三平台均支持。会员、版权、地区限制和资源可用性仍遵循对应平台的实际返回。

## 更多界面

<p align="center">
  <img src="docs/screenshots/appearance.jpg" width="240" alt="装扮设置" />
  <img src="docs/screenshots/progress-characters.jpg" width="240" alt="角色与进度轨道" />
  <img src="docs/screenshots/platforms.jpg" width="240" alt="网易云、酷狗、汽水平台切换" />
</p>

发现、播放器、歌词、评论、装扮、统计、多账号及消息等 **13 张用户提供的安装后截图**见 [完整界面预览](docs/SCREENSHOTS.md)。截图反映提供时的账号与界面状态，平台内容可能变化；其中消息截图展示的是网易云，不代表 1.1.35 的酷狗社交候选功能已纳入本版。

## 下载与安装

1. 打开 [1.1.34 发布页](https://github.com/Mesting42/MestingMusic/releases/tag/v1.1.34)。
2. 下载 **Mesting Music1.1.34.apk**，在 Android 上允许所用浏览器或文件管理器安装应用。
3. 已安装相同包名、相同签名的版本可尝试覆盖安装；建议先备份重要本机数据。1.1.35 用户请勿直接降级覆盖。
4. 首次使用选择平台并登录自己的账号；播放与下载权益取决于该账号和平台资源。

该 APK 为原签名双 ARM 包（`arm64-v8a` / `armeabi-v7a`），包名 `com.mesting.music`，大小 **129,629,345 字节**，已核对原交付 SHA256：

```text
c0c8464c4da6437f281dbc706c7fb74df40ad21fdd89f403cd2ebfa464971142
```

Windows 可用 `Get-FileHash -Algorithm SHA256 -LiteralPath '.\Mesting Music1.1.34.apk'` 校验。仓库当前为私有，查看代码及下载附件需要被授权的 GitHub 账号。

## 1.1.34 更新摘要

- 修复从搜索结果的底部胶囊打开播放器后，返回事件越级退出搜索的问题，保留搜索词、结果和滚动位置。
- 网易云会员下载独立核验每档真实下载资格，默认选择已确认的最高档位；保留手选音质与第三方下载来源。
- 下载选择不影响当前播放源；批量下载选择共同可用档位，等待与恢复过程中保留选择。
- 移除歌曲菜单重复的“播放来源”入口，保留当前音源信息与手动切源。

本版已有相关回归 130 项通过、导航验证 31 项通过及 8 项布局截图检查；各组有重叠，不相加。分析为 0 错误、1 项既有依赖警告。以上是既有本地验证记录，本次上传未重建 APK，也不将主机测试表述为 Android 性能或所有真实账号的验收。

## 源码与开发

完整产品源码以快照提交，包含 Dart 应用、Android 原生层、测试、资源、本地依赖源码及所需固定原生构建成员。**不迁入旧 Git 历史**，不包含签名私钥、账号登录数据、构建缓存和内部交接材料。

```text
lib/          应用、平台适配、播放、账号与界面
android/      Android 宿主、原生桥接与固定运行库
assets/       品牌、主题、音效资源、歌词与版本元数据
third_party/  固定依赖、补丁、来源说明与许可证
test/         Flutter/Dart 回归测试
tool/         构建、验证及开发工具
docs/         构建、使用说明与截图
```

构建基线为 **Flutter 3.41.9 / Dart 3.11.5 / JDK 17 / Android NDK 28.2.13676358**。详细命令、原签名与自行构建的区别见 [构建指南](docs/BUILD.md)，快照范围见 [源码说明](docs/SOURCE.md)。

## 致谢与第三方说明

感谢以下项目作者与贡献者为 Mesting 提供的代码、组件、接口研究和设计参考：

- **酷狗**：[md3Music / zzyoxml](https://github.com/zzyoxml/md3Music)、[KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi)、[MoeKoeMusic](https://github.com/MoeKoeMusic/MoeKoeMusic)。
- **液态玻璃**：[liquid_glass_easy / AhmeedGamil](https://github.com/AhmeedGamil/liquid_glass_easy)、[liquid_glass_widgets / Sebastian Degenaar](https://github.com/sdegenaar/liquid_glass_widgets)，以及其引擎来源 [Tim Lehmann / whynotmake.it](https://github.com/whynotmake-it/flutter_liquid_glass)。
- **网易云接口**：Binaryify/NeteaseCloudMusicApi、@neteaseapireborn/api、api-enhanced，以及 YesPlayMusic、AlgerMusicPlayer、Music163Api-Go、music-party、kumone 和 ncm-afp 的相关公开工作。
- **第三方音源**：[pdone/lx-music-source](https://github.com/pdone/lx-music-source) 收录的各脚本作者、LX Music 生态、[UnblockNeteaseMusic](https://github.com/UnblockNeteaseMusic/server)、CryptoJS 及相关接口维护者。
- **汽水**：[myMusic](https://github.com/mytv-android/myMusic)、[libresoda](https://github.com/sodahub-org/libresoda) 与原始贡献者。
- **基础组件与资源**：Flutter、Riverpod、just_audio、audio_service、audio_session、flutter_secure_storage、OkHttp/Okio、Ring Download SDK、Compose Cupertino、Tabler Icons、地区数据和其他锁定依赖的维护者。

各项目的**具体用途、代码改编、固定版本、原作者、许可文件及参考边界**见 [完整致谢与来源清单](docs/ACKNOWLEDGEMENTS.md)，包版本见 [依赖索引](docs/DEPENDENCIES.md)。原有 LICENSE、NOTICE、ATTRIBUTION 与 PROVENANCE 随源码保留。

本项目包含多种许可与来源，不将所有代码和媒体统称为 MIT 开源。音乐、封面、歌词、商标、角色及专有组件的权利仍属于各自权利人；致谢不等于另行获得授权或官方背书。

## 反馈

可在 [Issues](https://github.com/Mesting42/MestingMusic/issues) 提交问题，请附版本、手机型号、Android 版本、平台及复现步骤。请先移除手机号、Cookie、Token、验证码、私信正文等个人信息。
