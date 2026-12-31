import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct SettingSwitch: View {
  let name: String
  @AppStorage private var value: Bool
  let changed: () -> Void
  init(_ key: String, _ name: String, _ changed: @escaping () -> Void = {}) {
    self.name = name
    self._value = AppStorage(wrappedValue: UserDefaults.standard.bool(forKey: key), key)
    self.changed = changed
  }
  var body: some View { Toggle(name, isOn: $value).onChange(of: value) { _, _ in changed() } }
}
private struct Delay: View {
  let name: String
  @AppStorage private var seconds: Double
  init(_ key: String, _ name: String) {
    self.name = name
    self._seconds = AppStorage(wrappedValue: 0.5, key)
  }
  var body: some View {
    Picker(name, selection: $seconds) {
      Text("0.25 s").tag(0.25)
      Text("0.5 s").tag(0.5)
      Text("1 s").tag(1.0)
    }.pickerStyle(.segmented)
  }
}

struct Preferences: View {
  @ObservedObject var app: FlowApp
  @AppStorage("language") var language = "zh-Hans"
  @AppStorage("screenPreviews.v1") var previews = false
  @AppStorage("look") var look = 0
  @AppStorage("gap") var gap: Double = 8
  @AppStorage("magnet") var radius: Double = 44
  @AppStorage("registeredActionShortcut.v1") var shortcut = 0
  @AppStorage("extraPath") var extra = ""
  @AppStorage("edgeRight") var right = false
  @State private var eraseSign = false
  @State private var actionFilter = ""
  @State private var exclusions =
    UserDefaults.standard.stringArray(forKey: "layoutExclusions") ?? []
  @State private var saved = [String]()
  @State private var previewRatio = 0.58
  @State private var selection: String?
  private var visiblePages: [Int] {
    WindowScope.isLocal ? [0, 2, 5, 6, 7] : [0, 1, 8, 2, 3, 4, 5, 6, 7]
  }
  var pages: [(String, String)] {
    [
      (PF("通用", "General"), "slider.horizontal.3"),
      (PF("窗口组合", "Windows"), "rectangle.split.2x1"),
      (PF("文件与编辑", "Files & edits"), "folder"),
      ("Dock", "dock.rectangle"),
      (PF("菜单栏", "Menu bar"), "menubar.rectangle"),
      (PF("侧边架", "Shelf"), "rectangle.leftthird.inset.filled"),
      (PF("外观", "Appearance"), "circle.lefthalf.filled"),
      (PF("权限与隐私", "Privacy"), "hand.raised"),
      (PF("智能布局", "Smart layouts"), "display.2"),
    ]
  }
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
          PaneFlowWordmark(width: 110)
        }.padding(.bottom, 17)
        #if LOCAL_ONLY
        Text("LOCAL  ·  SANDBOX").font(.caption.monospaced().bold()).padding(.leading, 8)
        #endif
        ForEach(visiblePages, id: \.self) { i in
          Button {
            app.pane = i
          } label: {
            HStack(spacing: 10) {
              Image(systemName: pages[i].1).frame(width: 21)
              Text(pages[i].0).fontWeight(i == app.pane ? .semibold : .regular)
              Spacer()
            }.frame(height: 31).padding(.horizontal, 8).contentShape(Rectangle())
          }.buttonStyle(.plain).background(
            RoundedRectangle(cornerRadius: 10).fill(
              app.pane == i ? Color.primary.opacity(0.095) : .clear))
        }
        Spacer(minLength: 14)
        Button {
          app.pause()
        } label: {
          Label(
            app.paused ? PF("继续运行", "Resume") : PF("暂停自动操作", "Pause automation"),
            systemImage: app.paused ? "play.circle" : "pause.circle")
        }.buttonStyle(.plain).padding(8)
        Text((Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") + "   ·   BETA").font(.caption.monospaced()).foregroundStyle(.secondary).padding(
          .leading, 9)
      }.padding(.horizontal, 13).padding(.top, 40).padding(.bottom, 18).frame(width: 182)
        .background(.thinMaterial)
      Divider()
      VStack(alignment: .leading, spacing: 0) {
        HStack {
          Text(pages[app.pane].0).font(.system(size: 21, weight: .semibold))
          Spacer()
          Picker("Language", selection: $language) {
            Text("简体中文").tag("zh-Hans")
            Text("English").tag("en")
          }.labelsHidden().frame(width: 114)
        }.padding(.top, 36).padding(.horizontal, 24).padding(.bottom, 5)
        Form {
          switch visiblePages.contains(app.pane) ? app.pane : 0 {
          case 1: layouts
          case 2: files
          case 3: dock
          case 4:
            Section { SettingSwitch("trayOn", PF("启用菜单栏面板", "Enable menu bar panel"), app.reload) }
            TraySettings(tray: app.tray)
          case 5: landing
          case 6: styles
          case 7: permissions
          case 8:
            if !app.trusted { access }
            DisplaySettings(profiles: app.displayProfiles, arrange: app.arrange)
            SceneSettings(director: app.sceneDirector, arrange: app.arrange)
            LayoutSyncSettings(sync: app.layoutSync).disabled(app.paused)
            if app.paused {
              Text(PF("自动操作与同步已暂停。", "Automation and sync are paused.")).foregroundStyle(.secondary)
            }
          default: general
          }
        }.formStyle(.grouped).scrollContentBackground(.hidden).toggleStyle(.switch).id(
          String(app.pane) + language)
      }.background(Color(nsColor: .windowBackgroundColor))
    }.ignoresSafeArea().frame(minWidth: 750, minHeight: 520)
      .environment(\.locale, Locale(identifier: language))
      .onChange(of: language) { _, _ in
        app.localizeMenu()
        app.reload()
      }
  }
  private var general: some View {
    Group {
      Section {
        HStack(spacing: 17) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 76, height: 76)
          VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
              if language == "zh-Hans" { Text("浮光").font(.system(size: 19, weight: .semibold)) }
              PaneFlowWordmark(width: 151)
            }.padding(.bottom, 2)
            Text(
              PF(
                "从菜单栏的斜纹图标打开工具。手动编辑和分屏预览无需窗口控制权限。",
                "Open the striped menu bar icon. Manual editing and split previews need no window access."
              )
            ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
        }.padding(.vertical, 6)
      }
      FirstLayout(app: app, arrange: app.arrange)
      Section(PF("无需辅助功能", "Works without Accessibility")) {
        HStack {
          Button(PF("编辑文件…", "Edit files…")) { app.pick() }
          Button(PF("浏览文件夹…", "Browse folder…")) { app.pick(true) }
          Button(PF("打开侧边架", "Open shelf")) { app.shelf.show() }
        }
      }
      Section {
        #if !LOCAL_ONLY
        Picker(PF("系统快捷键", "System shortcut"), selection: $shortcut) {
          Text(PF("关闭", "Off")).tag(0)
          Text("⌃ ⌥ Space").tag(1)
          Text("⌃ ⌥ P").tag(2)
          Text("⌃ ⌥ ⌘ P").tag(3)
        }.onChange(of: shortcut) { _, _ in app.updateShortcut() }
        if app.shortcutUnavailable {
          Text(PF("系统无法注册该组合，请换一个。", "Shortcut unavailable. Choose another combination.")).foregroundStyle(.orange)
        } else {
          Text(PF("窗口控制可用时仅注册所选组合。浮光不监听全局按键，暂停时释放快捷键。",
                  "When window access is available, only this shortcut is registered. No global keystroke monitoring. Pausing releases it."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        #endif
        Toggle(
          PF("登录时打开浮光", "Open at login"),
          isOn: Binding(get: { app.login }, set: { app.startup($0) }))
      }
    }
  }
  private var layouts: some View {
    Group {
      if !app.trusted { access }
      Section {
        SettingSwitch("tilesOn", PF("拖动窗口靠近时吸附", "Snap nearby windows"), app.reload)
        SettingSwitch("linkedMinimize", PF("整组最小化与恢复", "Minimize and restore together"))
        LabeledContent(PF("新组合的间距", "Gap for new groups")) {
          Slider(value: $gap, in: 4...24, step: 1).frame(width: 150)
          Text("\(Int(gap)) pt").monospacedDigit().frame(width: 46)
        }
        LabeledContent(PF("吸附距离", "Snap distance")) {
          Slider(value: $radius, in: 14...82, step: 2).frame(width: 150)
          Text("\(Int(radius)) pt").monospacedDigit().frame(width: 46)
        }
      }
      Section(PF("排列最前面的窗口", "Arrange front windows")) {
        HStack {
          Button(PF("左右", "Columns")) { app.arrange.quick(2) }
          Button(PF("上下", "Rows")) { app.arrange.quick(2, vertical: false) }
          Button(PF("左一右二", "1 + 2")) { app.arrange.quick(3) }
          Button(PF("四宫格", "Grid")) { app.arrange.quick(4) }
          Spacer()
          LayoutUndoButton(arrange: app.arrange)
        }.disabled(!app.trusted)
        Text(
          PF(
            "在同一桌面拖动标题栏。按 ⌥ 拖出组合可拆分。应用的最小尺寸可能限制布局。",
            "Drag title bars on the same desktop. Hold ⌥ to detach. Minimum window sizes can limit a layout."
          )
        ).font(.callout).foregroundStyle(.secondary)
      }
      Section(PF("我的布局", "My layouts")) {
        Button(PF("保存最近一组…", "Save last group…")) {
          app.arrange.saveWorkspace()
          saved = app.arrange.workspaces
        }.disabled(!app.trusted)
        ForEach(saved, id: \.self) { name in
          HStack {
            Text(name).lineLimit(1)
            Spacer()
            Button(PF("套用", "Apply")) { app.arrange.restoreWorkspace(name) }
              .disabled(!app.trusted)
            Button(PF("移除", "Remove")) {
              app.arrange.deleteWorkspace(name)
              saved = app.arrange.workspaces
            }
          }
        }
        Text(
          PF(
            "只记录应用和位置，不记录标题或文件名。请先打开相应窗口。",
            "Only app identities and layout are saved. Open the matching windows first.")
        ).font(.caption).foregroundStyle(.secondary)
      }.onAppear { saved = app.arrange.workspaces }
        .onReceive(NotificationCenter.default.publisher(for: WorkspaceStore.changed)) { _ in
          saved = app.arrange.workspaces
        }
      Section(PF("不参与排列的应用", "Excluded apps")) {
        Button(PF("选择应用…", "Choose apps…")) { excludeApp() }
        Text(
          PF(
            "排除后会解除该应用所在的组合。吸附和快速排列会跳过它，Dock 切换仍可用。",
            "Excluding an app dissolves its groups and skips it when snapping or arranging. Dock switching still works."
          )
        ).font(.caption).foregroundStyle(.secondary)
        ForEach(exclusions, id: \.self) { id in
          HStack {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            if let url {
              Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(
                width: 19, height: 19)
            }
            Text(url?.deletingPathExtension().lastPathComponent ?? id).lineLimit(1).truncationMode(
              .middle
            ).help(id)
            Spacer()
            Button(PF("移除", "Remove")) {
              exclusions.removeAll { $0 == id }
              app.arrange.updateExclusions(exclusions)
            }
          }
        }
      }
    }
  }
  private func excludeApp() {
    let picker = NSOpenPanel()
    picker.allowedContentTypes = [.applicationBundle]
    picker.directoryURL = URL(fileURLWithPath: "/Applications")
    picker.allowsMultipleSelection = true
    picker.prompt = PF("排除", "Exclude")
    if picker.runModal() == .OK {
      let chosen = picker.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
      exclusions = Array(Set(exclusions + chosen)).sorted()
      app.arrange.updateExclusions(exclusions)
      if chosen.count != picker.urls.count {
        app.notice(PF("部分应用没有可用的标识符，已跳过。", "Skipped apps with no bundle identifier."))
      }
    }
  }
  private var files: some View {
    Group {
      Section(PF("访达", "Finder")) {
        #if !LOCAL_ONLY
        SettingSwitch("dropOn", PF("拖到文件夹时展开子目录", "Expand folders while dragging"), app.reload)
        Delay("dropDelay", PF("悬停时间", "Hover delay"))
        #endif
        SettingSwitch("dropRemember", PF("记住投放路径，关闭即清除", "Remember destinations until turned off")) {
          DropNavigator.clearUnusedHistory()
        }
        SettingSwitch("dropNewFolder", PF("允许随手新建文件夹", "Create folders during a drag"))
        SettingSwitch(
          "dropMatch", PF("优先显示含同类文件的文件夹", "Prioritize folders with matching file types"))
        Button(PF("选择文件夹浏览…", "Choose a folder…")) { app.pick(true) }
      }
      Section(PF("快速编辑", "Quick edits")) {
        #if LOCAL_ONLY
        Text(PF("手动选择文件，并选择用于导出副本的文件夹。", "Choose files manually and select an export folder for copies."))
        #else
        SettingSwitch("editOn", PF("用快捷键打开编辑面板", "Open edits with the shortcut"))
        Text(
          PF(
            "选中图片、音视频或 PDF 后使用快捷键。编辑会生成副本，重命名会改动原文件。",
            "Select images, audio, videos or PDFs, then use the shortcut. Edits create copies. Rename changes the original."
          )
        ).fixedSize(horizontal: false, vertical: true)
        #endif
        HStack {
          Button(PF("选择文件…", "Choose files…")) { app.pick() }
          Button(PF("清除本次签名…", "Forget signature…")) { eraseSign = true }
        }
      }.confirmationDialog(PF("清除本次签名？", "Forget this session’s signature?"), isPresented: $eraseSign, titleVisibility: .visible) {
        Button(PF("清除", "Forget"), role: .destructive) {
          FileEditor.shared.forgetSignature()
        }
      } message: {
        Text(PF("会清除编辑中的笔迹和暂存签名，不会更改已签名的 PDF。", "Clears the drawing and remembered signature. Signed PDFs stay unchanged."))
      }
    }
  }
  private var dock: some View {
    Group {
      Section {
        SettingSwitch("dockOn", PF("启用 Dock 窗口切换", "Enable Dock window switcher"), app.reload)
        SettingSwitch("dockHover", PF("悬停在应用上时显示窗口", "Show windows on hover"))
        Delay("dockDelay", PF("悬停时间", "Hover delay"))
        SettingSwitch("dockMinimized", PF("包括最小化的窗口", "Include minimized windows"))
        SettingSwitch("dockDrop", PF("拖入文件时展开窗口", "Show windows during file drags"))
        SettingSwitch("dockRestore", PF("投放后恢复先前的窗口", "Restore previous window after drop"))
      }
      Section {
        Text(
          PF(
            "只显示已选择并允许的应用窗口。未授权录屏时以图标和编号区分窗口。",
            "Only selected, permitted apps appear. Without screen recording, use app icons and window numbers."
          )
        ).foregroundStyle(.secondary)
        Button(PF("查看权限", "Privacy settings")) { app.pane = 7 }
      }
    }
  }
  private var landing: some View {
    Group {
      Section {
        #if !LOCAL_ONLY
        SettingSwitch("edgeOn", PF("触碰屏幕边缘展开", "Open at screen edge"), app.reload)
        Picker(PF("显示位置", "Show on"), selection: $right) {
          Text(PF("左侧", "Left")).tag(false)
          Text(PF("右侧", "Right")).tag(true)
        }.pickerStyle(.segmented)
        Delay("edgeDelay", PF("停留时间", "Delay"))
        SettingSwitch("edgePeek", PF("收到新文件时短暂显示", "Peek when a file arrives"))
        #else
        Text(PF("仅显示手动导入的文件，保存在本机沙盒内。", "Only manually added files appear here. They stay in the local container."))
        #endif
        SettingSwitch("edgeOCR", PF("在本机识别侧边架图片文字", "Recognize shelf text on device"), app.reload)
      }
      #if !LOCAL_ONLY
      Section(PF("收集新的文件", "Collect new files")) {
        SettingSwitch("edgeShots", PF("系统截图与录屏", "System screenshots and recordings"), app.reload)
        SettingSwitch("edgeAir", PF("下载目录中的隔空投送", "AirDrops in Downloads"), app.reload)
        SettingSwitch(
          "edgeMove", PF("移至侧边架（关闭时复制）", "Move to shelf instead of copying"), app.reload)
        Text(
          PF(
            "只收集有系统标记的文件。额外文件夹中的原图也参与可选的本机文字识别，重命名会改动原件。",
            "Collection requires system metadata. Optional text recognition includes images in the extra folder. Rename changes the original.")
        ).font(.caption).foregroundStyle(.secondary)
        HStack {
          Button(PF("添加文件夹…", "Choose folder…")) { app.shelf.setWatch(paused: app.paused) }
          if !extra.isEmpty {
            Text(extra).lineLimit(1).truncationMode(.middle)
            Button(PF("移除", "Remove")) {
              extra = ""
              app.shelf.restart(app.paused)
            }
          }
        }
      }
      #endif
      Section {
        HStack {
          Button(PF("打开侧边架", "Open shelf")) { app.shelf.show() }
          Button(PF("手动导入…", "Import…")) { app.shelf.importFiles() }
          Button(PF("显示保存位置", "Show folder")) { app.shelf.revealFolder() }
        }
      }
    }
  }
  private var styles: some View {
    let names = [
      PF("液态玻璃", "Liquid glass"), PF("通透", "Clear"), PF("磨砂", "Frosted"), PF("烟色", "Smoke"),
      PF("纸张", "Paper"), PF("纯色", "Solid"),
    ]
    return Section(PF("面板外观", "Panel material")) {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 144))], spacing: 19) {
        ForEach(0..<6) { i in
          Button {
            look = i
          } label: {
            VStack(alignment: .leading) {
              ZStack {
                LinearGradient(
                  colors: [
                    Color(red: 0.23, green: 0.24, blue: 0.28), .gray,
                    Color(red: 0.92, green: 0.84, blue: 0.73),
                  ], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "circle.fill").font(.system(size: 57)).foregroundStyle(.orange)
                  .offset(x: 16, y: 11)
                HStack {
                  Image(systemName: "folder.fill")
                  Text(PF("文稿", "Files")).font(
                    i == 4 ? .system(.headline, design: .serif) : .headline)
                }
                .padding(14).background { sample(i) }.clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.5)))
                .foregroundStyle(i == 3 ? Color.white : Color.black)
              }.frame(height: 113).clipShape(RoundedRectangle(cornerRadius: 15))
              HStack {
                Text(names[i])
                Spacer()
                if look == i { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
              }
            }
          }.buttonStyle(.plain)
        }
      }.padding(6)
      Text(
        PF(
          "下次打开面板时生效。旧版 macOS 使用系统磨砂材质替代液态玻璃。",
          "Applies to newly opened panels. Earlier macOS versions fall back to system materials.")
      ).font(.caption).foregroundStyle(.secondary)
    }
  }
  @ViewBuilder func sample(_ i: Int) -> some View {
    switch i {
    case 0: Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .light)
    case 1: Color.white.opacity(0.28)
    case 2: Rectangle().fill(.thickMaterial).environment(\.colorScheme, .light)
    case 3: Color.black.opacity(0.76)
    case 4: Color(red: 0.97, green: 0.92, blue: 0.84)
    default: Color.white
    }
  }
  private var access: some View {
    Section {
      Button(PF("选择可控制的应用…", "Choose apps to control…")) { app.request() }
      Text(PF("只添加排版需要的应用，保留系统保护。", "Add only the apps you need. Keep system protections on."))
        .font(.caption).foregroundStyle(.secondary)
    }
  }
  private var permissions: some View {
    Group {
      AccessSettings(app: app)
      #if !LOCAL_ONLY
      Section(PF("屏幕录制 · 可选", "Screen recording · optional")) {
        Text(
          PF("仅为 Dock 窗口预览和菜单栏图标读取静态缩略图。", "For still previews of Dock windows and menu bar icons.")
        )
        Toggle(PF("显示静态预览", "Show still previews"), isOn: $previews)
          .onChange(of: previews) { _, enabled in if !enabled { app.clearScreenPreviews() } }
        if !previews {
          Text(PF("关闭时即便系统已授权也不会截图。", "Off means no capture, even if previously permitted."))
            .font(.caption).foregroundStyle(.secondary)
        } else if app.recording {
          Label(PF("已允许", "Allowed"), systemImage: "checkmark.circle")
        } else {
          Button(PF("打开系统设置…", "Open System Settings…")) {
            if !CGRequestScreenCaptureAccess() { app.openPrivacy("ScreenCapture") }
          }
        }
      }
      #endif
      Section(PF("本地处理", "Local processing")) {
        Text(
          PF(
            "不做行为统计，不监听全局键盘输入。仅在你选择保存时读取剪贴板图片。云盘或共享目录可能同步导出内容。",
            "No analytics or global keyboard monitoring. Clipboard images are read only on request. Cloud or shared folders may sync exported files."
          )
        ).fixedSize(horizontal: false, vertical: true)
        Button(PF("清除投放位置历史", "Clear folder history")) {
          DropNavigator.clearUnusedHistory(force: true)
        }
      }
    }
  }
}
