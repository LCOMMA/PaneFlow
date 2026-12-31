import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SceneKind {
  var label: String {
    switch self {
    case .coding: return PF("编程", "Coding")
    case .writing: return PF("写作", "Writing")
    case .meeting: return PF("会议", "Meeting")
    case .research: return PF("研究", "Research")
    case .general: return PF("双窗查看", "Two windows")
    }
  }
}

@MainActor final class SceneDirector: ObservableObject {
  private let prefs = UserDefaults.standard
  private var gate = SceneGate()
  private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
  @Published var automatic = UserDefaults.standard.bool(forKey: "sceneAutomation") {
    didSet {
      prefs.set(automatic, forKey: "sceneAutomation")
      pauseUntil = nil
      gate.reset()
    }
  }
  @Published var delay = UserDefaults.standard.integer(forKey: "sceneDelay") {
    didSet {
      prefs.set(delay, forKey: "sceneDelay")
      gate.reset()
    }
  }
  @Published private(set) var bindings =
    UserDefaults.standard.dictionary(forKey: "sceneBindings") as? [String: String] ?? [:]
  @Published private(set) var pauseUntil: Date?
  @Published private(set) var lastScene: SceneKind?
  @Published private(set) var lastLayout: String?
  @Published private(set) var lastCount = 0
  init() {
    if ![3, 5, 10].contains(delay) { delay = 5 }
  }

  func bind(_ bundle: String, to layout: String?) {
    bindings[bundle] = layout
    prefs.set(bindings, forKey: "sceneBindings")
    gate.reset()
  }

  func togglePause() {
    pauseUntil = pauseUntil == nil ? Date().addingTimeInterval(15 * 60) : nil
    gate.reset()
  }

  private var excluded: Set<String> {
    Set(prefs.stringArray(forKey: "layoutExclusions") ?? [])
  }

  // AX enumeration across all processes is reserved for the one settled
  // attempt. Do not poll window content, capture pixels, or request access.
  private func context(_ pid: pid_t) -> String? {
    guard
      let rows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
      ) as? [[String: Any]]
    else { return nil }
    var numbers = [UInt32]()
    var key: UInt32?
    for row in rows {
      guard let owner = row[kCGWindowOwnerPID as String] as? pid_t, owner != getpid(),
        row[kCGWindowLayer as String] as? Int == 0,
        let number = row[kCGWindowNumber as String] as? UInt32,
        let raw = row[kCGWindowBounds as String] as? [String: Any],
        let rect = CGRect(dictionaryRepresentation: raw as CFDictionary),
        rect.width >= 180, rect.height >= 110,
        (row[kCGWindowAlpha as String] as? Double ?? 1) > 0
      else { continue }
      numbers.append(number)
      if owner == pid && key == nil { key = number }
    }
    guard let key else { return nil }
    return "\(pid)/\(key)/" + numbers.sorted().map(String.init).joined(separator: ",")
  }

  func tick(arrange: Arrange, allowed: Bool) {
    if let until = pauseUntil, Date() >= until { pauseUntil = nil }
    guard allowed, automatic, pauseUntil == nil, arrange.engine.trusted,
      let front = NSWorkspace.shared.frontmostApplication, front.activationPolicy == .regular,
      front.processIdentifier != getpid(), let bundle = front.bundleIdentifier,
      !excluded.contains(bundle), let signature = context(front.processIdentifier)
    else {
      gate.reset()
      return
    }
    let busy =
      arrange.isInteracting || NSEvent.pressedMouseButtons != 0
      || !NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    guard
      gate.ready(
        context: signature, now: uptime, delay: Double(delay),
        interaction: arrange.lastInteraction, busy: busy)
    else { return }
    perform(arrange, automatic: true)
  }

  func run(arrange: Arrange) {
    gate.deferChanges(until: uptime + 15)
    perform(arrange, automatic: false)
  }

  private func perform(_ arrange: Arrange, automatic auto: Bool) {
    func report(_ message: String) {
      if !auto { arrange.notice(message) }
    }
    guard arrange.engine.trusted else {
      report(PF("请先在隐私设置中允许辅助功能。", "Allow Accessibility in Privacy settings first."))
      return
    }
    guard !arrange.isInteracting else { return }
    let current = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let focused: ManagedWindow?
    if !auto && current == getpid() {
      // The preferences window can own focus. Choose the highest eligible
      // external window, never the settings panel or an excluded app.
      let blocked = excluded
      focused = arrange.engine.list(includeMinimized: false).first { window in
        guard window.pid != getpid(),
          let id = NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier,
          !blocked.contains(id)
        else { return false }
        return arrange.engine.canArrange(window)
      }
    } else {
      focused = arrange.engine.focused()
    }
    guard let main = focused, main.pid != getpid(), !main.minimized,
      let app = NSRunningApplication(processIdentifier: main.pid),
      let bundle = app.bundleIdentifier, !excluded.contains(bundle),
      let screen = NSScreen.screens.max(by: { area($0, main.frame) < area($1, main.frame) }),
      area(screen, main.frame) > 0
    else {
      report(PF("请聚焦一个可排列的普通窗口。", "Focus a supported, non-full-screen window."))
      return
    }
    let windows = arrange.candidates(on: screen).filter { !$0.minimized }
    let inputs = windows.compactMap { w -> SceneInput? in
      guard let id = NSRunningApplication(processIdentifier: w.pid)?.bundleIdentifier,
        !excluded.contains(id)
      else { return nil }
      return SceneInput(w.id, id)
    }
    guard inputs.contains(where: { $0.id == main.id }) else {
      report(PF("前台窗口不可排列。", "The front window cannot be arranged."))
      return
    }
    if auto {
      guard NSWorkspace.shared.frontmostApplication?.processIdentifier == main.pid,
        arrange.engine.focused()?.id == main.id, NSEvent.pressedMouseButtons == 0,
        uptime - arrange.lastInteraction >= 15
      else { return }
    }
    let protected = Set(arrange.groups.flatMap(\.ids))
    if let name = bindings[bundle] {
      // A missing/invalid binding never silently falls back to a different layout.
      guard arrange.workspaces.contains(name) else {
        report(
          PF(
            "绑定的布局已删除，请在设置中重新选择。",
            "The linked layout was deleted. Choose another in Settings."))
        return
      }
      if auto && protected.contains(main.id) { return }
      if arrange.restoreWorkspace(
        name, on: screen, quiet: true, sceneWindow: main.id, preserving: auto ? protected : [])
      {
        gate.deferChanges(until: uptime + 15)
        lastScene = nil
        lastLayout = name
        report(PF("已套用布局「\(name)」", "Applied layout “\(name)”"))
      } else {
        report(
          PF(
            "请在同一屏幕打开布局所需窗口，并检查窗口大小。",
            "Open the required windows on this display and check that they fit."))
      }
      return
    }
    guard
      let plan = SceneRules.plan(
        front: main.id, windows: inputs,
        display: screen.visibleFrame.size, automatic: auto,
        excluding: excluded, protected: protected)
    else {
      report(
        PF(
          "请在同一屏幕打开至少两个可调整的普通窗口。",
          "Open at least two resizable windows on the same display."))
      return
    }
    let matched = plan.ids.compactMap { id in windows.first { $0.id == id } }
    guard matched.count == plan.ids.count else { return }
    if arrange.tile(matched, on: screen, vertical: plan.vertical, ratio: plan.ratio) {
      gate.deferChanges(until: uptime + 15)
      lastLayout = nil
      lastScene = plan.kind
      lastCount = matched.count
      report(
        PF(
          "\(plan.kind.label) · 已排列 \(matched.count) 个窗口",
          "\(plan.kind.label) · Arranged \(matched.count) windows"))
    } else {
      report(
        PF(
          "窗口无法按此比例排列，请检查最小尺寸。",
          "These windows could not fit. Check their minimum sizes."))
    }
  }

  private func area(_ screen: NSScreen, _ rect: CGRect) -> CGFloat {
    let intersection = screen.frame.intersection(rect)
    return intersection.isNull ? 0 : intersection.width * intersection.height
  }
}

@MainActor struct SceneSettings: View {
  @ObservedObject var director: SceneDirector
  let arrange: Arrange
  @State private var selected: String?
  @State private var chooseLayout = false

  private func name(_ bundle: String) -> String {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)?
      .deletingPathExtension().lastPathComponent ?? bundle
  }

  private func pick() {
    guard !arrange.workspaces.isEmpty else {
      arrange.notice(PF("请先在「我的布局」保存一个组合。", "Save a group in My layouts first."))
      return
    }
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.applicationBundle]
    panel.allowsMultipleSelection = false
    panel.prompt = PF("选择", "Choose")
    guard panel.runModal() == .OK, let url = panel.url else { return }
    guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else {
      arrange.notice(PF("请选择其他应用。", "Choose another application."))
      return
    }
    selected = id
    chooseLayout = true
  }

  var body: some View {
    Section(PF("智能排列", "Smart arrangement")) {
      Button(PF("智能排列一次", "Arrange once")) { director.run(arrange: arrange) }
      Toggle(
        PF("按前台应用自动排列", "Arrange automatically by foreground app"),
        isOn: $director.automatic)
      if director.automatic {
        Picker(PF("切换后等待", "Wait after switching"), selection: $director.delay) {
          ForEach([3, 5, 10], id: \.self) { n in Text("\(n) s").tag(n) }
        }.pickerStyle(.segmented)
        Button(
          director.pauseUntil == nil
            ? PF("暂停智能排列 15 分钟", "Pause smart arrangement for 15 minutes")
            : PF("恢复智能排列", "Resume smart arrangement")
        ) {
          director.togglePause()
        }
      }
      if let kind = director.lastScene {
        LabeledContent(
          PF("最近排列", "Last arrangement"),
          value: PF(
            "\(kind.label) · \(director.lastCount) 个窗口",
            "\(kind.label) · \(director.lastCount) windows"))
      } else if let layout = director.lastLayout {
        LabeledContent(PF("最近布局", "Last layout")) {
          Text(layout).lineLimit(1).truncationMode(.middle)
        }
      }
      Text(
        PF(
          "在本机根据应用组合识别写作、编程、研究和会议。自动模式保留已有组合，跳过排除、最小化和全屏窗口。手动移动后不会立即重新排列。",
          "Recognizes writing, coding, research and meetings locally by app. Automatic mode leaves existing groups alone, skips excluded, minimized and full-screen windows, and waits after manual moves."
        )
      )
      .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    Section(PF("应用与布局", "App layouts")) {
      Button(PF("将应用绑定到布局…", "Link an app to a layout…")) { pick() }
        .confirmationDialog(
          PF("选择布局", "Choose a layout"), isPresented: $chooseLayout,
          titleVisibility: .visible
        ) {
          ForEach(arrange.workspaces, id: \.self) { layout in
            Button(layout) { if let id = selected { director.bind(id, to: layout) } }
          }
          Button(PF("取消", "Cancel"), role: .cancel) {}
        }
      ForEach(director.bindings.keys.sorted(), id: \.self) { id in
        if let layout = director.bindings[id] {
          HStack {
            Text(name(id)).lineLimit(1).truncationMode(.middle).help(id)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Text(layout).lineLimit(1).truncationMode(.middle).help(layout)
            if !arrange.workspaces.contains(layout) {
              Text(PF("已删除", "Missing")).foregroundStyle(.orange)
            }
            Spacer()
            Button(PF("解绑", "Unlink")) { director.bind(id, to: nil) }
          }
        }
      }
      Text(
        PF(
          "前台应用有绑定时优先套用该布局。请先在同一屏幕打开所需窗口。绑定也适用于单次排列。",
          "A linked layout takes priority, including for Arrange once. Open the required windows on the same display first."
        )
      )
      .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }
}
