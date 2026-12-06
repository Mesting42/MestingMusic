# 酷狗 Android 音效运行库

本目录保留酷狗音乐 Android 20.8.8 的 `libeffect0.so`、`libviper4android.so` 与其同包 `libc++_shared.so`。来源为[酷狗官方 Android 下载页面](https://download.kugou.com/android.html)所列两个架构的安装包。ARM64 音效库与先前留存整个安装包中的同名成员哈希一致。ARMv7 成员来自官网 APK 的 ZIP 成员并核对了解压 CRC。两份范围读取记录未验证完整 APK 签名。酷狗及运行库的权利仍归各自权利人。本记录不代表获得原生库的开源许可或额外再分发授权。

| 架构 | 文件 | SHA-256 |
| --- | --- | --- |
| ARM64 | `libeffect0.so` | `648b76c0d1b8ea4590f26674ee5f5ea251e83e199a9e7f46dbb73e153a6a60b4` |
| ARM64 | `libc++_shared.so` | `7527012f70011313a113a34e95deb1adabcaff1fd81ab37c369af534941eb7ad` |
| ARMv7 | `libeffect0.so` | `2219f59b519ced4e6a3118b13b5f8f7beb6ac60369f806385dc73778a07996bc` |
| ARMv7 | `libc++_shared.so` | `ed30332d819d7fb7572ab2a40d693b09bca4171619581a9ee7b4bf51555126e7` |
| ARM64 | `libviper4android.so` | `de5f26c7f257bab6e4c525d1eb669a3cfd69a62ae3a036facd54c8bdc44feafc` |
| ARMv7 | `libviper4android.so` | `1d646007ac93e3138cfdad70e38ac3a318a1cf4e9dfd37bcc3e570e636eba2c9` |

Mesting 的独立 JNI 桥目前实现 A1 3D丽音、A2 超重低音、A3 纯净人声、A4 3D旋转、A6 5.1全景、A7 黑胶唱片、A9 声乐古风、A11 演唱会和 A12 空间音效的已核对官方默认处理链。声音处理由上述厂商引擎完成，Mesting 负责参数、实际输出路由、姿态、PCM 分块与生命周期适配。A1 的原始 `3d_output2.vpf`（SHA-256 `ef9cdd54bea9bee041c3272cde4c942e7cb502e790b68d7b9a83d0ffee2ae52f`）保存于 Android assets。实现和静态控制验证不代表两个 ARM 架构上的实际音频或听感已验收。

本实现不链接 `libkugouplayer.so` 或 `libsuperR.so`。当前格式边界包括：空间及演唱会使用双声道；3D旋转仅接收 44.1 kHz 双声道；黑胶要求至少 44.1 kHz 双声道；3D丽音外放仅接收 44.1/48 kHz 双声道。未覆盖的转换路径保留原声并报告格式不支持，不能宣称已处理。需要继续核对两种 ARM 解码器的实际 PCM、连续切歌、16 位及浮点音频、姿态和输出路由切换及 16 KiB ARM64 设备。

正式 APK 从 1.1.45 的后续版本起只打包 ARM64。已下线的 HiFi 现场、黑钻蝰蛇、3D 环绕、Livehouse 与 3D 丽音 Plus 不再打包其专用模型、预设、脉冲响应或 CreativeCore 动态库。`libviper4android.so` 继续供 3D 丽音与 3D 旋转使用。
