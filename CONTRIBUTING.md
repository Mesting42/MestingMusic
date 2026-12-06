# 贡献指南

拥有仓库访问权限的协作者可以提交问题、功能建议、文档修订和代码改动。

## 报告问题或提出建议

- 先查看[常见问题](docs/FAQ.md)和[已有 Issues](https://github.com/Mesting42/MestingMusic/issues)，确认是否已有相关记录。
- 在 [Issue 入口](https://github.com/Mesting42/MestingMusic/issues/new/choose) 选择 **Bug 报告** 或 **功能建议**。Bug 报告请写清版本、系统、设备、涉及的音乐平台、复现步骤以及实际和预期结果。功能建议请描述遇到的场景和希望完成的操作。
- 截图和日志只需保留与问题相关的片段。提交前遮挡账号标识、手机号、验证码、Cookie、Token、私信正文及完整本机路径。

## 选择分支

| 改动范围 | PR 目标 |
| --- | --- |
| Android 界面、Android 原生代码或仅 Android 可用的功能 | `main` |
| Windows 桌面界面、Windows 原生代码或仅 Windows 可用的功能 | `windows` |
| 两端共有的业务或文档 | 从各自的基础分支验证，在两个目标分支分别提交需要同步的改动，并关联对应的 PR |

从目标分支创建工作分支。构建环境和命令见[构建指南](docs/BUILD.md)，模块入口见[架构导读](docs/ARCHITECTURE.md)。每个 PR 聚焦一项改动，说明影响的平台、复现或使用场景，以及验证结果。新增或更新第三方素材和代码时，说明来源并随改动保留相应许可及原作者声明。

## 提交前验证

1. Dart 改动按仓库现有风格格式化，并在对应分支执行 `flutter analyze`。运行与改动相关的测试。Android 使用 `flutter test --flavor beta`，Windows 使用 `flutter test`，均可指定相关测试文件。
2. 播放、账号切换、原生音频或界面改动，记录实际验证的系统、设备或选择的模式。界面改动可附脱敏前后截图。
3. 纯文档改动检查链接、命令、分支和平台说明。PR 中写清实际完成了哪些验证，以及仍需验证的部分。

正式版本的源码与附件对应各自的发布标签。查看[源码说明](docs/SOURCE.md)和[版本历史](CHANGELOG.md)。
