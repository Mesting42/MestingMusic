# 致谢、代码来源与参考项目

Mesting Music 的现有功能建立在许多作者与项目的工作之上。以下清单按 **1.1.34 的固定源码、NOTICE/PROVENANCE、依赖锁和历史实现记录**整理，区分直接集成、改编、间接来源和研究参考。感谢不替代许可证；原作者声明和固定版本说明随源码保留。

## 音乐平台与协议

| 项目 / 作者 | 在 Mesting 中的用途 | 来源与许可说明 |
| --- | --- | --- |
| [md3Music — zzyoxml 与贡献者](https://github.com/zzyoxml/md3Music) | 酷狗本地 Rust 服务、部分推荐/会员/账号与一起听契约，以及本仓库介绍组织参考 | 固定 `a69503b84e8829f888684f67c163be03c589c014`；包含本地修改，AGPL-3.0，见 [NOTICE](../third_party/md3music/NOTICE.md)、[LICENSE](../third_party/md3music/LICENSE) |
| [KuGouMusicApi — MakcRe 与贡献者](https://github.com/MakcRe/KuGouMusicApi) | 酷狗时长、最近播放、评论/MV 等接口契约的核对参考，也是 md3Music 的相关上游 | 本项目历史协议研究使用多个固定版本；不把文档参考描述为完整导入 Node 服务 |
| [MoeKoeMusic 与贡献者](https://github.com/MoeKoeMusic/MoeKoeMusic) | 酷狗统计基线、开始/结束事件与实际增量的研究对照 | 历史对照含 `4cbba2619b8ca99cce0a91b864a2656590ccabf2`；研究参考，不宣称嵌入其 UI |
| [Binaryify/NeteaseCloudMusicApi](https://github.com/Binaryify/NeteaseCloudMusicApi) 与 `@neteaseapireborn/api` 维护者 | 网易云请求格式、加密契约和完整接口目录转为 Dart 适配 | 固定 npm 4.29.7；保留 MIT 文件，见 [NOTICE](../third_party/netease_protocol/NOTICE.md) |
| [NeteaseCloudMusicApiEnhanced/api-enhanced](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced) | 网易云增强音质、私信和播放日志协议的后续核对 | 具体模块与版本记录在网易云 NOTICE；不以该致谢替代对应上游条款 |
| [YesPlayMusic — qier222 与贡献者](https://github.com/qier222/YesPlayMusic) | 网易云接口家族与客户端实现参考 | 未嵌入其界面或 Node 运行时；见网易云 NOTICE |
| [AlgerMusicPlayer — algerkong 与贡献者](https://github.com/algerkong/AlgerMusicPlayer) | 音乐、播客与备用资源契约对照 | 固定参考 `f57204d4205769a4457f5975796a35e41785f1d8`，见网易云 NOTICE |
| [Music163Api-Go — XiaoMengXinX](https://github.com/XiaoMengXinX/Music163Api-Go) | 私信图片字段、上传与发送顺序参考 | 固定 `9167996e9052ab8a0b3826f0614d5f5f0b092241`；仅核对互操作字段，未复制或嵌入其 GPL-3.0 Go 代码 |
| [music-party — tabidachinokaze](https://github.com/tabidachinokaze/music-party) | 网易云私信卡片与 nativeUrl 网页包装结构核对 | 历史实现记录明确为协议样例参考；Dart 解析和界面独立实现 |
| [kumone — missuo](https://github.com/missuo/kumone) | 网易云最近播放/收听事件公开说明对照 | 参考其公开问题修复信息，见网易云 NOTICE |
| mos9527/ncm-afp（固定 npm 包内来源） | 本地音频指纹匹配参考与资源 | 固定 npm 发布包内 `afp/` 文件与 MIT 许可已保留；历史记录中独立仓库曾不可达，不虚构其当前可用性 |
| [myMusic — mytv-android](https://github.com/mytv-android/myMusic) | 汽水本机认证流程、官方媒体处理与播放事件契约适配 | 固定 `5a9a4cbd…` / `9c0f1f0c…`，AGPL-3.0 相关文件及本地改动见汽水各目录 NOTICE |
| [libresoda — sodahub-org](https://github.com/sodahub-org/libresoda) | 汽水认证、媒体及上报适配的间接上游 | 固定 `5edd2ff3b825f0a16b1e281204822ee06842df9c`；保留来源与 AGPL-3.0 文件 |
| `music-lib/soda` 原贡献者 | myMusic 现有媒体处理说明中声明的更早上游 | 按 myMusic 的既有署名保留，不在无明确记录时猜测仓库或作者身份 |

历史还评估过 [guowenye/qishui-api](https://github.com/guowenye/qishui-api)，属于早期可行性研究；本版的本地认证集成以 myMusic/libresoda 固定来源为准，不能将早期候选写成已集成依赖。

## 第三方音乐源与备用适配

| 项目 / 作者 | 用途与来源边界 |
| --- | --- |
| [pdone/lx-music-source](https://github.com/pdone/lx-music-source) | 收集来源，固定 `000578ddca4a676012cf735abdc3489efdc67c74` 的 11 个脚本；不等同于所有脚本均由 pdone 创作或采用统一许可。原始头注释、SHA256 见 [来源清单](../third_party/lx_music_source/upstream.json) |
| [LX Music — lyswhut 与贡献者](https://github.com/lyswhut/lx-music-desktop) | LX 自定义音源协议与生态。Mesting 只实现受限兼容桥，不内嵌 LX 桌面客户端 |
| [UnblockNeteaseMusic/server](https://github.com/UnblockNeteaseMusic/server) | Bilibili/酷我等匿名备用源顺序与匹配适配，固定 `1d64281c0fae81a4e3cf21f176706b0baa3a606d`；相关改编模块为 LGPL-3.0-only，保留 [NOTICE](../third_party/unblock_netease/NOTICE.md)、COPYING 与 COPYING.LESSER |
| [bilibili-API-collect — SocialSisterYi 与贡献者](https://github.com/SocialSisterYi/bilibili-API-collect) | 上述备用源 WBI 相关说明所致谢的间接文档来源 |
| [CryptoJS](https://github.com/brix/crypto-js) | LX 兼容所用 4.2.0 原始 bundle；MIT 原文保留于 `third_party/lx_music_source/crypto-js/LICENSE` |
| BugPk 与其他请求服务的维护者 | 部分备用资源请求接口；接口使用不表示转移音乐版权、账号权益或服务稳定性保证 |

### 随包 LX 脚本作者

下表仅转述固定脚本的原始署名；主页和许可缺失时不代作者补写。各脚本可能再引用其他服务与作者，其原始正文保持不变。

| 脚本 | 原始署名 / 项目 | 许可或限制记录 |
| --- | --- | --- |
| 长青 SVIP | SVIP / 元力菌 | 以 [脚本头注释](../third_party/lx_music_source/scripts/changqing.js) 为准 |
| fish_music | 大鱼吃小鱼 | 以 [原脚本](../third_party/lx_music_source/scripts/fish.js) 为准 |
| Hello World | hello world | 以 [原脚本](../third_party/lx_music_source/scripts/helloworld.js) 为准 |
| 幻音 | 竹佀 | 以 [原脚本](../third_party/lx_music_source/scripts/huanyin.js) 为准 |
| Huibq | Huibq | [原脚本](../third_party/lx_music_source/scripts/huibq.js) 明示禁止批量下载 |
| HYWmusic | Ryn / [Macrohard0001/HYWmusic_source](https://github.com/Macrohard0001/HYWmusic_source) | 头注释声明 MIT；见 [原脚本](../third_party/lx_music_source/scripts/hyw.js) |
| 杰翔聚合音源 | [haonanren118/jiexiang-Music-Source](https://github.com/haonanren118/jiexiang-Music-Source) | 头注释声明 MIT；作者字段保留于 [原脚本](../third_party/lx_music_source/scripts/jiexiang.js)，不把联系链接推断为实名 |
| 独家音源 | w / 洛雪科技 | 以 [原脚本](../third_party/lx_music_source/scripts/lx.js) 为准 |
| 全豆要 | 全豆要、Gemini 优化、Toskysun 去混淆、TZB679 兼容处理；另注 DeepSeek 优化 | 按 [原脚本署名](../third_party/lx_music_source/scripts/qdy.js) 转述，不把这些署名认定为本项目测试或授权结论 |
| 星海 | 万去了了 / 科学大魔王 | [原脚本](../third_party/lx_music_source/scripts/xinghai.js) 声明仅供学习交流、支持正版 |
| 玉宁熙 | ynx | [原脚本](../third_party/lx_music_source/scripts/yuningxi.js) 声明切勿短时间批量下载 |

## 玻璃、交互、图形与基础组件

| 项目 / 作者 | 用途与固定来源 |
| --- | --- |
| [liquid_glass_easy — AhmeedGamil](https://github.com/AhmeedGamil/liquid_glass_easy) | 当前液态玻璃光学、shader、Morph/Lite 与弹簧路径；5.2.0 / `ba732aa38927a05c2a8604f843fa4bb54b87fb14`，MIT；Mesting 的触感策略和 Lite 模糊预算改动见 [NOTICE](../third_party/liquid_glass_easy/NOTICE.md) |
| [liquid_glass_widgets — Sebastian Degenaar](https://github.com/sdegenaar/liquid_glass_widgets) | Apple Music 示例、控件与交互适配；1.15.0，MIT；见 [NOTICE](../third_party/liquid_glass_widgets/NOTICE.md) 与 MESTING_PATCHES.md |
| [flutter_liquid_glass / liquid_glass_renderer — Tim Lehmann / whynotmake.it](https://github.com/whynotmake-it/flutter_liquid_glass) | 上述 widgets 所保留引擎的更早来源；保留 [引擎归属说明](../third_party/liquid_glass_widgets/package/lib/src/engine/ATTRIBUTION.md) 与 MIT LICENSE，不将其改写为 Mesting 原创 |
| [rivership — whynotmake.it](https://github.com/whynotmake-it/rivership) | widgets 内部弹簧工具代码注释声明的参考来源；以随包注释和许可为准 |
| [PAIDAX01/math-curve-loaders](https://github.com/PAIDAX01/math-curve-loaders) 与 `math_curve_loaders` 维护者 | 加载动效灵感及 MIT Flutter 实现依赖；用途见 pubspec 注释，固定依赖见锁文件 |
| [Compose Cupertino — alexzhirkevich 与贡献者](https://github.com/alexzhirkevich/compose-cupertino) | AirPods Pro 图形路径来源；固定 `f66875aa…`，保留上游源码许可及 [来源说明](../third_party/audio_glyphs/NOTICE.md)；符号本身另受 Apple 条款约束 |
| [Tabler Icons](https://github.com/tabler/tabler-icons) | 早期音频设备轮廓图形参考；MIT 声明作为历史来源保留，不冒称当前图形仍来自 Tabler |
| [Flutter 与贡献者](https://github.com/flutter/flutter) | 跨平台框架、Cupertino 图标及固定 ARM 引擎；3.41.9 的窄范围 Release 补丁和完整引擎许可见 `third_party/flutter_engine/` |
| [just_audio — Ryan Heise 与贡献者](https://github.com/ryanheise/just_audio) / audio_service / audio_session | 播放、后台媒体与音频会话；just_audio 0.10.6 的本地输出适配见 [NOTICE](../third_party/just_audio/NOTICE.md)，MIT 原文保留 |
| [flutter_secure_storage 维护者](https://github.com/juliansteenbakker/flutter_secure_storage) | 加密存储，10.3.1 本地提交与账号槽位修正；BSD-3-Clause，见 [NOTICE](../third_party/flutter_secure_storage/NOTICE.md) |
| [OkHttp / Okio — Square 与贡献者](https://github.com/square/okhttp) | Android HTTPS 传输；5.3.2 / 3.16.4，Apache-2.0，见 [NOTICE](../third_party/okhttp/NOTICE.md) |
| [Administrative-divisions-of-China — modood](https://github.com/modood/Administrative-divisions-of-China) | 离线地区选择数据，固定 `c49d495b…`；WTFPL，见 [NOTICE](../third_party/region_data/NOTICE.md) |
| [tiny_http 与贡献者](https://github.com/tiny-http/tiny-http) | 酷狗 Rust 服务的本地 HTTP 依赖；vendored 源码内 MIT / Apache 原文保留 |
| React / Meta 与贡献者 | 汽水认证资源中的 React 17.0.2；MIT 原文保留，不将官方安全脚本归为 React 或 AGPL 授权 |
| Ring Download SDK 的作者与维护者 | 应用更新与下载组件；固定 1.2.1 的来源及历史修改见 [SOURCE](../third_party/ring_download_sdk.SOURCE.md)，适用 SDK 自有 LICENSE 及内部第三方条款，不另行声明为 MIT |

完整锁定 Dart 和 Rust 包名/版本另见 [依赖版本索引](DEPENDENCIES.md)。其内部的间接依赖沿用各自原始声明；Flutter 引擎和 Ring SDK 的随包第三方清单亦保留。

## 非开源资源与媒体来源

- 汽水官方安全脚本及部分音效二进制是既有固定样本资源，**不能因为被其他开源项目引用就宣称其本身开源**。来源、字节摘要与限制见 `third_party/qishui_web_auth/`、`qishui_effects/NOTICE.md` 和各 PROVENANCE。
- Apple Music / iOS 26 为视觉参考，Apple 商标与 SF Symbols 不因参考而成为本项目资产；图形来源及符号限制见 audio_glyphs 声明。
- 启动伙伴、主题场景与角色图集中有用户参考和生成图像；已保留 `assets/branding/welcome/provenance.json` 与 `assets/themes/bikini_bottom/PROVENANCE.json`。生成或改绘不意味着取得所涉角色 IP 的授权。
- 音乐、歌词、封面、角色、平台商标与用户截图中的内容属于对应权利人。本项目致谢不代表相关作者或平台背书。

## 整理方法与范围

本次核对 16 个顶层第三方组件目录、全部固定产品输入、源码内的上游注释/ATTRIBUTION/PROVENANCE、Dart/Rust 锁文件，以及本地 468 份交接与顶层实现记录中的外部项目链接。历史仅评估而未集成的项目标注为研究参考；上游 README 的推荐软件名单不自动当成本项目依赖。性能分析用 Perfetto/AOSP 等开发工具不描述为产品内嵌组件。

这是一份来源与署名整理，不声称所有第三方代码、媒体、商标或专有二进制均获统一再分发许可。今后引入新组件时，应同步维护本清单与各组件原始声明。
