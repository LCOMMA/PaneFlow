# 浮光的隐私说明 · Privacy in PaneFlow

适用版本 0.2.1 Beta · [English](#english)

浮光是一款本机运行的 Mac 工具。无需注册，应用没有遥测、广告、行为分析、后台更新或开发者运营的文件服务器。可以先试分屏预览或从菜单编辑文件，确认需要某项功能后再授权。

| 什么时候 | 使用什么 | 如何控制 |
|---|---|---|
| 排列、切换窗口和快捷操作 | 辅助功能可以读取和控制其他应用的窗口。浮光在内存中处理窗口标题、应用标识、位置、鼠标和快捷键事件，不记录键入的文字 | 在「系统设置 → 隐私与安全性」撤销。菜单栏的「暂停自动操作」会移除全局快捷键监听并暂停自动同步，已启动的文件操作可能继续 |
| 显示程序坞和菜单栏预览 | 可选的屏幕录制权限只用于静态预览。仅排列窗口不需要这项权限 | 不需要缩略图可拒绝。演示前可以暂停自动操作 |
| 编辑、投放与侧边架 | 手动保存剪贴板图片、导入文件或按需访问文件夹。编辑会在原文件目录内临时处理，通常另存副本。移动和重命名会更改原件。复制路径与识字会写入系统剪贴板 | 侧边架默认在 `~/Pictures/PaneFlow`。截图与隔空投送自动收集、到达时弹出、侧边架图片识字、记住投放路径默认关闭。开启识字也会处理额外文件夹里的图片。关闭路径记忆会清除投放历史 |
| 处理 PDF | 密码不写入应用偏好。手写签名默认不复用，勾选后仅在本次运行期间保留。首次正常启动会移除旧版偏好里的签名 | 取消记住、清除或退出即可忘记笔迹。导出的 PDF 和既有备份不变。遮盖结果需人工核对 |
| 启用跨 Mac 同步 | 默认关闭。选择的目录会存放布局名、应用标识、窗口次序、位置、大小和历史，不含窗口标题、文档或路径。布局文件没有应用层加密 | 使用私人目录。同步服务和拥有目录权限的人可能看到布局。删除也会同步。撤销授权不会抹掉历史文件，删除共享数据前先断开各台设备并备份 |
| 启用额外集成 | 日历的完整访问授权用于只读查询下一场会议。定位权限用于 Wi-Fi 名称。蓝牙可用于耳机电量。访达、播放器和 iWork 可能请求自动化权限 | 按需要开启。拒绝可选权限不影响手动编辑普通图片 |

偏好、固定文件路径、布局和授权目录书签可保存在本机。投放历史可在「权限与隐私」清除。卸载应用不等于删除侧边架文件、偏好、备份、同步目录或导出副本。云盘、网络盘、通用剪贴板、系统备份及第三方应用仍依照各自的设置和政策工作。

下载页只用浏览器本地存储记住语言，不要求上传文件。托管方可能处理 IP、浏览器和请求路径等访问数据。访问 GitHub、Apple 或其他外部网站时，适用相应服务的政策。报告问题请不要附带私人文件、真实窗口标题、完整路径、密码或令牌。

## English

**Version 0.2.1 Beta.** PaneFlow runs locally, with no account, app telemetry, advertising, automatic updater or developer-operated file server. Try a split preview or choose a file from the menu before granting any optional permissions.

- **Window controls.** Accessibility can read and control other apps. PaneFlow processes window titles, app IDs, geometry, mouse and shortcut events in memory. It does not log your typing. Optional Screen Recording provides still previews of windows and icons. Revoke access in System Settings → Privacy & Security. Pause automation removes the global shortcut monitors and suspends automatic sync. Work already underway may finish.
- **Files.** Edits use temporary space next to the original and normally create a new file. Rename and move change originals. Clipboard images are read on request. Copy Path and copying recognized text write to the system clipboard. Screenshot and AirDrop collection, arrival previews, shelf text recognition and remembering destinations are off by default. Enabling recognition also includes images in the extra folder. Turning off destination history clears those paths.
- **PDFs.** Passwords are not written to preferences. Drawn signatures are not reused by default. Opt in for the current session only. Uncheck, clear or quit to forget a drawing. The first normal launch removes the legacy preference. Exported PDFs and existing backups are unaffected. Check any redactions manually.
- **Sync.** Off by default. A directory you choose contains layout names, app IDs, order, positions, dimensions and revisions, excluding window titles, documents and paths. PaneFlow adds no encryption. Use a private directory. The provider and anyone with access may see these records. Deletions sync. Disconnecting does not erase history. Disconnect all devices and back up first.
- **Integrations.** Calendar full access is used only to read upcoming events for the next meeting. Location enables the Wi-Fi name. Bluetooth can supply headphone battery information. Finder, media players and iWork may request Automation. You can decline these permissions and still edit a normal image manually.
- **Storage.** Preferences, pinned paths, layout records and folder bookmarks can remain on this Mac. Uninstalling does not delete preferences, shelf files in `~/Pictures/PaneFlow`, exports, backups or synced files. Network drives, cloud providers, Universal Clipboard, backups and other apps have their own policies.
- **Website.** The download page remembers the selected language in browser storage. It does not require file uploads. Hosting providers may process requests including IP addresses, browser information and paths. GitHub, Apple and other sites apply their own policies. Omit private files, real titles, paths, passwords and tokens from reports.
