# 下载与安装

请用有仓库访问权限的 GitHub 账号登录，再打开对应发布页的 **Assets**。

| 版本 | 文件 | 用途 |
| --- | --- | --- |
| [Android 1.2.11（249）](https://github.com/Mesting42/MestingMusic/releases/tag/v1.2.11) | `Mesting-Music-v1.2.11.apk` | Android ARM64 安装包，应用包名为 `com.mesting.music` |
| [Windows 1.0.38（269）](https://github.com/Mesting42/MestingMusic/releases/tag/windows-v1.0.38-269) | `Mesting-Music-1.0.38-Windows-x64-Setup.exe` | Windows 10/11 x64 安装包 |
| [Windows 1.0.38（269）](https://github.com/Mesting42/MestingMusic/releases/tag/windows-v1.0.38-269) | `Mesting-Music-1.0.38-Windows-x64-Portable.zip` | Windows 10/11 x64 便携包 |

## Android

1. 下载 APK 并打开。系统提示时，允许当前浏览器或文件管理器安装应用。
2. 如果从同包名、同签名的较旧版本升级，可直接尝试覆盖安装。安装失败时先检查设备架构、已安装版本及签名，卸载前备份需要保留的本机数据。
3. 启动后选择音乐平台，按页面提示使用自己的账号授权。

## Windows

- 安装版运行 `Setup.exe` 并按向导操作。升级前退出正在运行的应用。
- 便携版先完整解压，再从解压目录启动 `mesting_music.exe`。保留同目录的 DLL 和 `data` 文件夹。
- 便携包可以免安装运行。应用配置、账号和缓存仍可能按 Windows 应用数据目录存储。

## 校验文件

两个发布页均提供各自的 `SHA256SUMS.txt`。下载后在 PowerShell 用 `Get-FileHash -Algorithm SHA256 -LiteralPath '实际文件路径'` 计算摘要，并与同一发布页中对应文件名的值比较。

发布页的 **Source code** 归档用于阅读源码和自行构建。详见[构建指南](BUILD.md)。

遇到安装或升级问题可查阅[常见问题](FAQ.md)。过往正式包见[版本历史](../CHANGELOG.md)。

[查看全部正式版本](https://github.com/Mesting42/MestingMusic/releases)。
