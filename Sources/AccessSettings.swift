import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AccessSettings: View {
  @ObservedObject var app: FlowApp
  @State private var pending: String?
  @State private var invalidApp = false
  private func add(_ id: String) {
    guard WindowScope.valid(id) else { invalidApp = true; return }
    WindowScope.set(id, enabled: true)
    app.refreshScope()
  }
  private func choose() {
    let picker = NSOpenPanel()
    picker.directoryURL = URL(fileURLWithPath: "/Applications")
    picker.allowedContentTypes = [.applicationBundle]
    picker.message = PF("只选择需要排列窗口的应用。", "Choose only the apps whose windows you want to arrange.")
    picker.allowsMultipleSelection = true
    picker.prompt = PF("加入列表", "Add to list")
    guard picker.runModal() == .OK else { return }
    for url in picker.urls {
      guard let id = Bundle(url: url)?.bundleIdentifier else { invalidApp = true; continue }
      add(id)
    }
  }
  private func displayName(_ id: String) -> String {
    if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
      return FileManager.default.displayName(atPath: app.path)
    }
    return id
  }
  @ViewBuilder private var addControls: some View {
    HStack {
      Button(PF("添加应用…", "Add apps…"), action: choose).buttonStyle(.borderedProminent)
      Menu(PF("系统组件", "System apps")) {
        ForEach(["com.apple.finder", "com.apple.dock", "com.apple.controlcenter", "com.apple.systemuiserver"], id: \.self) { id in
          Button(displayName(id)) { add(id) }.disabled(app.targetIDs.contains(id))
        }
      }.fixedSize()
      Spacer()
      Button(PF("系统设置…", "System Settings…")) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
          NSWorkspace.shared.open(url)
        }
      }
    }
  }
  @ViewBuilder private func target(_ id: String) -> some View {
    let allowed = app.grantedTargets.contains(id)
    HStack {
      VStack(alignment: .leading) {
        Text(displayName(id)).lineLimit(1).truncationMode(.middle)
        Text(id).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(id)
      }
      Spacer()
      if allowed {
        Label(PF("可用", "Available"), systemImage: "checkmark.circle")
      } else if ScopedAccess.supportsTargets {
        Button(PF("仅请求此应用", "Request this app")) {
          pending = id
          ScopedAccess.request(bundleID: id)
          app.refreshScope()
        }
      } else {
        Text(PF("未允许", "Unavailable")).foregroundStyle(.secondary)
      }
      Button(PF("移除", "Remove")) {
        WindowScope.set(id, enabled: false)
        app.refreshScope()
        if pending == id { pending = nil }
      }
    }
    if pending == id && !allowed {
      Text(PF("如果没有弹窗，请前往「隐私与安全性 → 系统与 App 保护覆盖」，添加 PaneFlow，选择上面这一项并设为「先询问」。若只提供全局访问，请取消。",
              "If no prompt appears, go to Privacy & Security → System & App Protection Override. Add PaneFlow, choose just this app and select Ask First. Cancel if only full access is offered."))
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }
  var body: some View {
    #if LOCAL_ONLY
    Section("PaneFlow Local") {
      Label(PF("沙盒版 · 不控制其他应用", "Sandboxed · No control of other apps"), systemImage: "lock.shield")
      Text(PF("可手动选择文件和导出目录。此版本不注册全局快捷键，不请求录屏或窗口控制，不包含网络权限。",
              "Choose files and export folders manually. This edition has no global shortcut, screen capture, window control or network entitlement."))
        .fixedSize(horizontal: false, vertical: true)
    }
    #else
    Section(PF("窗口控制 · 仅限所选应用", "Window control · Selected apps only")) {
      if ScopedAccess.requiresNewSDK {
        Text(PF("此构建缺少按应用授权的支持。请使用 macOS 27.3 或更新的 SDK 构建。窗口控制已停用。",
                "This build lacks per-app permission support. Build with the macOS 27.3 SDK or later. Window control is disabled."))
      } else {
        if ScopedAccess.supportsTargets {
          Text(PF("先添加应用，再逐项请求。请在系统中选「选择 App」并优先使用「先询问」。不要绕过系统保护。",
                  "Add an app, then request access for it. Choose Apps in macOS and prefer Ask First. Do not bypass system protections."))
        } else {
          Text(PF("此系统只有整机辅助功能授权。若要保留按应用隔离，请保持关闭，仅使用预览或手动编辑。",
                  "This macOS version only offers broad Accessibility access. Leave it off and use previews or manual edits for isolation."))
        }
        addControls
        if app.targetIDs.isEmpty {
          Text(PF("列表为空，不控制任何窗口。", "Empty list. No windows can be controlled.")).foregroundStyle(.secondary)
        }
        ForEach(app.targetIDs, id: \.self) { id in target(id) }
        Text(PF("分屏只需目标应用。访达投放另选 Finder，程序坞切换另选 Dock。敏感应用请留在列表外。移除后浮光停止控制，要撤销系统授权请打开系统设置。",
                "Splits need only the target apps. Add Finder for file drops or Dock for its switcher. Keep sensitive apps out. Removing an entry stops PaneFlow access. Revoke OS permission in System Settings."))
          .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }.alert(PF("无法添加此应用", "Cannot add this app"), isPresented: $invalidApp) {
      Button(PF("好", "OK")) {}
    }
    #endif
  }
}
