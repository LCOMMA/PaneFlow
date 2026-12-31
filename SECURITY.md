# 安全说明与反馈 · Security notes and reports

## 0.2.2 Beta

两版均启用强化运行时，采用本地临时签名，尚无 Developer ID 分发签名及 Apple 公证。核对 SHA-256 只能确认文件与参考值一致，不能验证发布者身份或保证没有安全缺陷。若 macOS 阻止启动，请取消，保留系统保护。不要为了安装而关闭 Gatekeeper 或移除隔离标记。[Apple 说明](https://support.apple.com/zh-cn/102445)

- 只想编辑文件、浏览目录、使用侧边架或预览分屏时，优先选 **PaneFlow Local**。它启用 App 沙盒，除沙盒外仅声明用户所选文件的读写权限。避免选择包含重要资料的整个目录。
- **PaneFlow 主版** 没有启用 App 沙盒。允许启动与授予辅助功能是两个独立决定。若要实际移动窗口，只为需要的应用授权。macOS 27.3 及以上搭配对应或更新 SDK 构建时，支持逐个目标请求。请核对系统提示，优先选「先询问」。只提供全局访问时请取消，使用 Local 或手动功能。
- 主版未启用快捷键时无快捷键注册，启用后只向系统注册一组。输入监控、完全磁盘访问和屏幕录制都不是分屏前提。旧版已有授权请到系统设置单独核对。更多信息见[隐私说明](PRIVACY.md)。

请使用 [GitHub 私密报告](https://github.com/LCOMMA/PaneFlow/security/advisories/new) 报告安全问题。提供版本、主版或 Local、系统版本、复现步骤及脱敏示例即可。请勿在公开 Issue 中附带私人文件、完整日志、路径、窗口标题、凭据或密钥。

### 下载后如何核对

从[该版本的发布页](https://github.com/LCOMMA/PaneFlow/releases/tag/v0.2.2-beta)获取 `SHA256SUMS.txt`，与下载的安装包放在同一目录。在终端进入此目录，运行 `shasum -a 256 PaneFlow-Local-Mac.zip`，主版请把文件名改成 `PaneFlow-Mac.zip`。将输出与同名文件那一行逐位比对。不一致时请勿打开。校验值只适用于发布页的具名附件，GitHub 自动打包的源码文件不同。

本次验证包括两版安装包的签名完整性、权限声明、默认关闭状态、未聚焦时的按键拒收和模拟文件编辑。未授予真实的跨应用控制权限，未覆盖所有系统版本或设备。以上属于项目自测，未经独立安全审计。

## English

Both 0.2.2 betas use Hardened Runtime and ad hoc signing. Neither has a Developer ID distribution signature or Apple notarization. A matching SHA-256 checksum verifies consistency with a reference file. It cannot establish the publisher’s identity or guarantee security. If macOS blocks launch, cancel and keep protections enabled. Do not disable Gatekeeper or remove quarantine flags to install. [Apple’s guidance](https://support.apple.com/en-us/102445)

- Prefer **PaneFlow Local** for manual edits, folder browsing, the shelf and split previews. It uses App Sandbox with only user-selected file read/write access in addition to the sandbox entitlement. Avoid choosing an entire folder of sensitive files.
- **Standard PaneFlow** runs outside App Sandbox. Launch approval and Accessibility are separate decisions. Grant access only for the apps you want to arrange. On macOS 27.3 or later, builds made with the macOS 27.3 or later SDK support per-app requests. Check the system prompt and prefer **Ask First**. Cancel if only broad access is offered. Use Local or the manual tools instead.
- The standard edition registers a single shortcut only when enabled. Window tiling requires no Input Monitoring, Full Disk Access or Screen Recording. Review any previous grants in System Settings. See [Privacy](PRIVACY.md#english) for details.

Please use [GitHub private reporting](https://github.com/LCOMMA/PaneFlow/security/advisories/new) for security concerns. Include the version, edition, macOS version, steps and a minimal sample with dummy data. Keep private files, raw logs, paths, window titles, credentials and keys out of public issues.

### Verify a download

Save `SHA256SUMS.txt` from [this release](https://github.com/LCOMMA/PaneFlow/releases/tag/v0.2.2-beta) beside the archive. In Terminal, open that folder and run `shasum -a 256 PaneFlow-Local-Mac.zip`. For the standard edition use `PaneFlow-Mac.zip` instead. Compare every character with the entry for that filename. If they differ, do not open it. These hashes apply to the named release assets. GitHub’s automatically generated source archives differ.

Project checks covered signature integrity, entitlements, default settings, input rejection without focus and file editing with test data. Testing did not grant live control of other apps or cover every Mac and OS version. No independent security audit has been performed.
