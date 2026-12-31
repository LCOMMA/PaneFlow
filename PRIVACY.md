# 浮光的隐私说明 · Privacy in PaneFlow

适用版本 0.2.2 Beta · [English](#english)

浮光无需账户。应用没有广告、遥测、自动更新服务或开发者运营的文件接收服务器。编辑和识字在 Mac 上进行。选用云盘、网络盘、系统备份、通用剪贴板或其他应用时，这些服务仍可能传送数据。

## 先决定你需要的访问范围

- **PaneFlow Local** 启用 App 沙盒，签名中只声明沙盒与用户所选文件的读写权限。可手动选择文件和文件夹、使用侧边架、预览分屏和导出副本。没有网络权限，不请求辅助功能、录屏或跨应用自动化，不注册全局快捷键。选择文件夹可能允许读写其中多份文件，建议先建立一个仅含测试文件的新目录。
- **PaneFlow 主版** 没有启用 App 沙盒。窗口控制目标列表初始为空。分屏预览、手动选文件和编辑不要求授权辅助功能。跨应用控制可以读取或操作其他应用的界面，请将密码管理器、银行、钱包和私人聊天等敏感应用留在列表外。
- 两版使用独立应用标识。安装 Local 不会关闭已运行的主版，也不会撤销旧授权。若要停用主版，请先退出，再在「系统设置 → 隐私与安全性」中核对和撤销授权。

## 主版怎样控制窗口

1. 在「设置 → 权限与隐私」中点「添加应用…」。只加分屏所需的应用。访达、程序坞等另在「系统组件」中选择。
2. macOS 27.3 及以上、使用对应或更新 SDK 构建时，可点「仅请求此应用」。核对系统显示的目标，优先选「先询问」。如果系统只提供全局授权，请取消。新系统搭配较旧 SDK 时，主版会停用窗口控制。
3. 较旧系统仅有较宽的辅助功能授权。主版也会检查自己的列表，但系统无法逐个应用隔离。希望限制范围时，保持关闭并使用手动功能或 Local。
4. 「移除」只停止对该目标的辅助功能操作。请在系统设置中另行撤销对应授权及播放器等自动化权限。「暂停自动操作」会释放快捷键，停止窗口拖动监测及布局同步。手动打开的文件夹面板仍会检测外部点击以关闭面板。进行中的文件操作可能继续。

窗口排列按应用标识、窗口位置、尺寸与编号处理，无需读取文档标题。访达投放可能读取所选项目路径，程序坞和菜单栏工具会使用图标标签等界面信息。「显示静态预览」默认关闭。开启并授予录屏权限后，缩略图可能显示私人内容。仅排列窗口无需开启。

## 数据留在哪里

| 功能 | 数据与控制 |
| --- | --- |
| 快捷键与鼠标 | 主版快捷键默认关闭，启用时仅向系统注册一组组合键。不会监听全局按键或修饰键事件流。窗口控制可用时，鼠标点击与拖动用于吸附等操作。投放面板获得焦点后才接收键入。 |
| 文件 | 处理中的临时文件放在单独的私有临时目录，操作结束时尝试清理。主版一般在原件旁保存副本。Local 将编辑结果写入你选择的目录。移动和主版重命名会改动原件。共享目录中的输出可能被其他人读取。 |
| 侧边架与剪贴板 | 主版默认保存在 `~/Pictures/PaneFlow`。Local 手动导入副本至沙盒内的应用支持目录。点击保存时才读取剪贴板图片。复制路径或识字结果会写入系统剪贴板。主版的截图与隔空投送自动收集、到达提示、侧边架识字和投放路径记忆默认关闭。开启识字也会处理额外文件夹内的图片。 |
| PDF | 密码不写入偏好。手写签名默认不复用，勾选后仅保留到本次退出。首次正常启动会移除旧版偏好中的签名。既有导出和备份不变。分享前请人工核对遮盖结果。 |
| 主版布局同步 | 默认关闭。启用后会在指定文件夹写入布局名称、应用标识、次序、位置、尺寸和历史版本，不包含窗口标题、文档或路径。浮光不额外加密。目录服务和有权限的人可能读到这些信息。删除也会同步。断开连接不会抹掉历史，删除共享数据前请先断开所有设备并备份。 |
| 主版可选集成 | 日历完整访问用于查找下一场会议，程序只读。定位用于 Wi-Fi 名称，蓝牙用于耳机电量。访达、播放器和 iWork 可能需要自动化授权，按需使用。 |

偏好、应用列表、固定项目路径、布局和目录书签可能保存在本机。卸载应用不会保证清除导出副本、侧边架文件、偏好、备份和同步历史。下载页在浏览器中保存语言偏好，无需上传文件。托管方可能处理 IP、浏览器及访问路径等请求信息。GitHub 和 Apple 链接适用各自的政策。

两版均为临时签名测试版，尚未取得 Developer ID 分发签名和 Apple 公证。见[安全说明](SECURITY.md)。

## English

**Version 0.2.2 Beta.** PaneFlow has no accounts, ads, app telemetry, automatic updater or developer-operated file upload server. Editing and text recognition run on your Mac. Cloud folders, network drives, backups, Universal Clipboard and other apps may still transfer data under their own settings.

### Choose how much access to grant

- **PaneFlow Local** uses App Sandbox. Its only entitlements are the sandbox and read/write access to files you select. Pick files and folders, use the shelf, preview a split and export copies. It has no network entitlement and requests no Accessibility, screen capture or cross-app Automation access. It registers no global shortcut. Selecting a folder can grant access to multiple files. Try a new folder with sample files first.
- **Standard PaneFlow** runs outside App Sandbox. Its list of apps to control starts empty. Split previews, manual file selection and editing work without Accessibility. Cross-app controls can read or act on another app’s interface. Leave password managers, banking apps, wallets and private chats off the list.
- The editions have separate app identities. Installing Local leaves the standard edition and its grants intact. Quit the standard app and review its permissions in **System Settings → Privacy & Security** if you want to stop using it.

### Window access in the standard edition

1. Open **Settings → Privacy → Add apps…** and select just the apps you want to arrange. Add Finder or the Dock separately under **System apps**.
2. On macOS 27.3 or later, builds made with the macOS 27.3 or later SDK offer **Request this app**. Check the target in macOS and prefer **Ask First**. Cancel if only broad access is offered. Builds made with older SDKs disable window control on those systems.
3. Earlier versions of macOS offer a broader Accessibility permission. PaneFlow also checks its own list, but the OS cannot isolate each target. For narrower access, leave that permission off and use the manual tools or Local.
4. **Remove** stops Accessibility actions for that app. Revoke system access and separate Automation permissions for integrations such as music players in System Settings. **Pause automation** releases the shortcut and stops window drag monitoring and layout sync. A folder panel you open manually still detects outside clicks to dismiss itself. Active file operations may finish.

Window arrangements use app IDs, geometry and numbers without querying document titles. Finder drops can read selected paths. Dock and menu bar tools can read labels. Still previews may show private content. They require both Show still previews (off by default) and Screen Recording permission. Window tiling works without it.

### Where data goes

- **Shortcuts and mouse events.** The standard edition’s shortcut starts off. If enabled, it registers a single combination with macOS. PaneFlow does not monitor a global stream of keystrokes or modifier changes. Clicks and drags support snapping when window control is active. Focus the drop panel before typing.
- **Files.** Intermediate files go into a private temporary directory. PaneFlow attempts to clear it at the end of each job. Standard edits usually create copies alongside the original. Local writes edits to your chosen folder. Moving files and using Rename in the standard edition change originals. Other people may see shared exports.
- **Shelf and clipboard.** The standard shelf defaults to `~/Pictures/PaneFlow`. Local imports copies to Application Support inside its sandbox. Clipboard images are read when you ask to save one. Copying paths or recognized text writes to the system clipboard. Automatic screenshot and AirDrop collection, arrival previews, shelf text recognition and destination history start off in the standard edition. Text recognition also covers images in the extra folder when enabled.
- **PDFs.** Passwords stay out of preferences. Reusing signatures is optional and lasts only for the current session. The first normal launch removes old signature preferences. Existing exports and backups remain. Check redactions manually before sharing.
- **Layout sync in the standard edition.** Off by default. A folder you choose stores layout names, app IDs, order, geometry and revisions, excluding document contents, paths and window titles. PaneFlow adds no encryption. The provider and anyone with folder access may read those records. Deletions sync. Disconnecting leaves history intact. Disconnect all devices and back up first before deleting shared data.
- **Optional integrations in the standard edition.** Calendar full access enables read-only searches for the next meeting. Location enables Wi-Fi names and Bluetooth can provide battery details. Finder, media players and iWork may need Automation access.

Preferences, app lists, pinned paths, layouts and folder bookmarks can persist locally. Removing the app may leave exports, shelf files, preferences, backups and sync history behind. The download page saves your language choice in browser storage. It requires no file uploads. Its host may process IP addresses, browser details and request paths. GitHub and Apple handle visits under their own policies.

Both betas are signed ad hoc, without Developer ID distribution signatures or Apple notarization. See [Security notes](SECURITY.md).
