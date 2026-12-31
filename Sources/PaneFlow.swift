import AppKit
import ServiceManagement
import SwiftUI

@main struct PaneFlow {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = FlowApp()
    app.delegate = delegate
    if CommandLine.arguments.contains("--self-test") {
      delegate.localCheck()
      return
    }
    if let other = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? "org.paneflow.Mac"
    ).first(where: { $0.processIdentifier != getpid() }) {
      other.activate(options: [])
      return
    }
    withExtendedLifetime(delegate) { app.run() }
  }
}

final class FlowAction: NSMenuItem {
  var handler: () -> Void
  init(_ title: String, _ symbol: String, _ action: @escaping () -> Void) {
    handler = action
    super.init(title: title, action: #selector(performItem), keyEquivalent: "")
    target = self
    image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
  }
  required init(coder: NSCoder) { fatalError() }
  @objc func performItem() { handler() }
}

@MainActor final class FlowApp: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject {
  let engine = WindowEngine()
  let shelf = Landing()
  let drop = DropNavigator()
  lazy var dock = DockShelf(engine: engine)
  lazy var arrange = Arrange(engine)
  lazy var tray = TrayShelf()
  let layoutSync = LayoutSync()
  let displayProfiles = DisplayProfiles()
  let sceneDirector = SceneDirector()
  private var lastAutomationCheck: TimeInterval = 0
  @objc private func screensChanged(_ note: Notification) {
    displayProfiles.changed()
    lastAutomationCheck = 0
  }
  private var icon: NSStatusItem?
  private var settings: NSWindow?
  private var timer: Timer?
  private var monitors: [Any] = []
  private var down = false, dragging = false
  private var held = false, pressedAt = 0.0, tappedAt = 0.0
  private var lastPermission = 0.0
  private var resumeAt: Date?
  private var d: UserDefaults { .standard }
  @Published var paused = false
  @Published var trusted = false
  @Published var recording = false
  @Published var pane = 0
  @Published var login = false
  override init() {
    super.init()
    d.register(defaults: [
      "language": Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh-Hans" : "en",
      "tilesOn": true, "dockOn": true, "dropOn": true, "editOn": true,
      "edgeOn": true, "trayOn": true,
      "gap": 8.0, "magnet": 44.0, "linkedMinimize": true, "dropDelay": 0.5, "dockDelay": 0.5,
      "edgeDelay": 0.50,
      "edgePeek": false, "edgeOCR": false, "dropRemember": false, "dropNewFolder": true,
      "dropMatch": true,
      "dockHover": true, "dockDrop": true, "dockRestore": true, "dockMinimized": true,
    ])
  }
  func applicationDidFinishLaunching(_ note: Notification) {
    EditSignature.removeLegacy()
    DropNavigator.clearUnusedHistory()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    icon = item
    item.button?.toolTip = "PaneFlow"
    let menu = NSMenu()
    menu.delegate = self
    menu.autoenablesItems = false
    item.menu = menu
    updateIcon()
    localizeMenu()
    configureRuntime()
  }
  func localizeMenu() {
    let root = NSMenu()
    let appMenu = NSMenuItem()
    let edit = NSMenuItem()
    root.addItem(appMenu)
    root.addItem(edit)
    appMenu.submenu = NSMenu(title: "PaneFlow")
    edit.submenu = NSMenu(title: PF("编辑", "Edit"))
    appMenu.submenu?.addItem(
      withTitle: PF("关闭窗口", "Close Window"), action: #selector(NSWindow.performClose(_:)),
      keyEquivalent: "w")
    appMenu.submenu?.addItem(
      withTitle: PF("退出浮光", "Quit PaneFlow"), action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    for (title, selector, key) in [
      (PF("撤销", "Undo"), "undo:", "z"), (PF("剪切", "Cut"), "cut:", "x"),
      (PF("复制", "Copy"), "copy:", "c"), (PF("粘贴", "Paste"), "paste:", "v"),
      (PF("全选", "Select All"), "selectAll:", "a"),
    ] {
      edit.submenu?.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
    }
    NSApp.mainMenu = root
  }
  private func configureRuntime() {
    arrange.notice = { [weak self] message in self?.notice(message) }
    login = SMAppService.mainApp.status == .enabled
    NotificationCenter.default.addObserver(
      self, selector: #selector(screensChanged(_:)),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    layoutSync.start()
    syncPermission()
    reload()
    let t = Timer(timeInterval: 0.115, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    t.tolerance = 0.02
    RunLoop.main.add(t, forMode: .common)
    timer = t
    if !d.bool(forKey: "welcomed") {
      showSettings(0)
      d.set(true, forKey: "welcomed")
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showSettings(0)
    return true
  }
  func applicationDidBecomeActive(_ notification: Notification) {
    // Return from System Settings with fresh state, including login-item
    // approval that can only be confirmed outside PaneFlow.
    guard timer != nil else { return }
    let enabled = SMAppService.mainApp.status == .enabled
    if enabled != login { login = enabled }
    syncPermission()
    lastPermission = ProcessInfo.processInfo.systemUptime
  }
  func applicationWillTerminate(_ notification: Notification) {
    FileEditor.shared.forgetSignature()
    timer?.invalidate()
    layoutSync.stop()
    NotificationCenter.default.removeObserver(
      self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
    removeMonitors()
    shelf.restart(true)
    tray.pause(true)
    dock.dismiss()
    arrange.cancel()
    drop.dismiss()
  }
  func application(_ sender: NSApplication, open urls: [URL]) {
    let files = urls.filter(\.isFileURL)
    if let first = files.first, DropFiles.folder(first) {
      drop.open(first, at: NSEvent.mouseLocation)
    } else if !files.isEmpty {
      FileEditor.shared.open(files)
    }
  }
  func pick(_ folders: Bool = false) {
    let p = NSOpenPanel()
    p.canChooseDirectories = folders
    p.canChooseFiles = !folders
    p.allowsMultipleSelection = !folders
    p.prompt = folders ? PF("浏览", "Browse") : PF("编辑副本", "Edit a copy")
    NSApp.activate(ignoringOtherApps: true)
    if p.runModal() == .OK, let u = p.url {
      if folders { drop.open(u, at: NSEvent.mouseLocation) } else { FileEditor.shared.open(p.urls) }
    }
  }
  func notice(_ text: String) {
    let alert = NSAlert()
    alert.messageText = "PaneFlow"
    alert.informativeText = text
    alert.addButton(withTitle: PF("好", "OK"))
    alert.runModal()
  }
  private func updateIcon() {
    if !paused, let u = Bundle.main.url(forResource: "Mark", withExtension: "svg"),
      let mark = NSImage(contentsOf: u)
    {
      mark.size = NSSize(width: 17.3, height: 16)
      mark.isTemplate = true
      icon?.button?.image = mark
    } else {
      icon?.button?.image = NSImage(
        systemSymbolName: paused ? "pause.circle" : "rectangle.split.2x1",
        accessibilityDescription: "PaneFlow")
    }
  }
  func reload() {
    updateIcon()
    tray.pause(paused || !d.bool(forKey: "trayOn"))
    shelf.restart(paused)
    if paused || !d.bool(forKey: "tilesOn") { arrange.cancel() }
    if paused || !d.bool(forKey: "dropOn") { drop.dismiss() }
    if paused || !d.bool(forKey: "dockOn") { dock.dismiss() }
  }
  func pause() {
    resumeAt = nil
    paused.toggle()
    displayProfiles.reset()
    sceneDirector.tick(arrange: arrange, allowed: false)
    if paused {
      removeMonitors()
      layoutSync.stop()
    } else {
      syncPermission()
      addMonitors()
      layoutSync.start()
    }
    tappedAt = 0
    held = false
    dragging = false
    down = false
    reload()
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func row(
      _ name: String, _ sym: String, _ enabled: Bool = true, _ callback: @escaping () -> Void
    ) {
      let item = FlowAction(name, sym, callback)
      item.isEnabled = enabled
      menu.addItem(item)
    }
    row(PF("浮光 · 设置…", "PaneFlow Settings…"), "slider.horizontal.3") { self.showSettings(0) }
    row(PF("智能布局…", "Smart layouts…"), "display.2") { self.showSettings(8) }
    if !trusted { row(PF("允许辅助功能…", "Allow Accessibility…"), "key") { self.request() } }
    menu.addItem(.separator())
    row(PF("编辑文件…", "Edit files…"), "wand.and.stars") { self.pick() }
    row(PF("浏览文件夹…", "Browse a folder…"), "folder") { self.pick(true) }
    row(PF("打开侧边架", "Open shelf"), "square.stack.3d.up") { self.shelf.show() }
    row(PF("把剪贴板图片存到侧边架", "Save clipboard image to shelf"), "clipboard") {
      let board = NSPasteboard.general
      guard let bytes = board.data(forType: .png) ?? board.data(forType: .tiff) else {
        self.notice(
          PF(
            "请先复制一张图片，或按住 Control 截图。",
            "Copy an image first or hold Control when taking a screenshot."))
        return
      }
      Task {
        do {
          _ = try await Task.detached(priority: .userInitiated) {
            try LandingLibrary.saveClipboardImage(bytes)
          }.value
          self.shelf.query = ""
          self.shelf.show()
        } catch { self.notice(error.localizedDescription) }
      }
    }
    if drop.canUndo {
      row(PF("撤销文件投放", "Undo file drop"), "arrow.uturn.backward") { self.drop.undoLast() }
    }
    if !paused {
      menu.addItem(.separator())
      row(PF("智能排列窗口", "Arrange by activity"), "wand.and.stars") {
        self.sceneDirector.run(arrange: self.arrange)
      }
      if let rule = displayProfiles.matching {
        row(PF("套用显示器方案 · ", "Apply display setup · ") + rule.workspace, "display") {
          self.displayProfiles.apply(rule, arrange: self.arrange, quiet: false)
        }
      }
      row(PF("左右并排", "Side by side"), "rectangle.split.2x1") { self.arrange.quick(2) }
      row(PF("上下排列", "Stack vertically"), "rectangle.split.1x2") {
        self.arrange.quick(2, vertical: false)
      }
      row(PF("左一右二", "Large left, two right"), "rectangle.split.2x1") { self.arrange.quick(3) }
      row(PF("四宫格", "Four panes"), "square.grid.2x2") { self.arrange.quick(4) }
      row(PF("保存最近一组…", "Save last group…"), "square.and.arrow.down", !arrange.groups.isEmpty) {
        self.arrange.saveWorkspace()
      }
      for name in arrange.workspaces {
        row(name, "rectangle.3.group") { self.arrange.restoreWorkspace(name) }
      }
      row(
        PF("最小化或恢复最近一组", "Minimize or restore last group"), "minus.square", !arrange.groups.isEmpty
      ) { self.arrange.foldLast() }
      row(PF("撤销布局", "Undo layout"), "arrow.uturn.backward", arrange.canUndo) {
        self.arrange.undo()
      }
      row(PF("解除所有组合", "Ungroup all"), "square.slash", !arrange.groups.isEmpty) {
        self.arrange.dissolve()
      }
    }
    menu.addItem(.separator())
    if !paused {
      row(PF("专注 30 分钟后自动恢复", "Pause for 30 minutes"), "moon") {
        self.pause()
        self.resumeAt = Date().addingTimeInterval(1800)
      }
    } else if let end = resumeAt {
      let time = end.formatted(date: .omitted, time: .shortened)
      row(PF("计划恢复时间 ", "Resuming at ") + time, "clock", false) {}
    }
    row(paused ? PF("继续运行", "Resume") : PF("暂停自动操作", "Pause automation"), paused ? "play" : "pause")
    { self.pause() }
    row(PF("退出浮光", "Quit PaneFlow"), "power") { NSApp.terminate(nil) }
  }
  func showSettings(_ page: Int) {
    pane = page
    if settings == nil {
      let w = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 814, height: 594),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered, defer: false)
      w.titlebarAppearsTransparent = true
      w.titleVisibility = .hidden
      w.title = "PaneFlow"
      w.isReleasedWhenClosed = false
      w.contentMinSize = NSSize(width: 750, height: 520)
      w.center()
      w.contentView = NSHostingView(rootView: Preferences(app: self))
      settings = w
    }
    NSApp.activate(ignoringOtherApps: true)
    if settings?.isMiniaturized == true { settings?.deminiaturize(nil) }
    settings?.makeKeyAndOrderFront(nil)
  }
  func request() {
    engine.requestAccess()
    if !engine.trusted { openPrivacy("Accessibility") }
  }
  func openPrivacy(_ kind: String) {
    if let u = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + kind)
    {
      NSWorkspace.shared.open(u)
    }
  }
  func startup(_ flag: Bool) {
    do {
      if flag { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
      if SMAppService.mainApp.status == .requiresApproval {
        SMAppService.openSystemSettingsLoginItems()
      }
    } catch { notice(error.localizedDescription) }
    login = SMAppService.mainApp.status == .enabled
  }
  private func syncPermission() {
    let access = engine.trusted
    if trusted != access {
      trusted = access
      removeMonitors()
      if access {
        addMonitors()
      } else {
        arrange.cancel()
        dock.dismiss()
        drop.dismiss()
      }
    }
    let screen = CGPreflightScreenCaptureAccess()
    if recording != screen {
      recording = screen
      if !screen {
        dock.dismiss()
        tray.dismiss()
      }
    }
  }
  private func removeMonitors() {
    monitors.forEach { NSEvent.removeMonitor($0) }
    monitors.removeAll()
  }
  private func addMonitors() {
    guard !paused && trusted && monitors.isEmpty else { return }
    let mask: NSEvent.EventTypeMask = [
      .leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown,
    ]
    if let token = NSEvent.addGlobalMonitorForEvents(
      matching: mask, handler: { [weak self] e in self?.handle(e) })
    {
      monitors.append(token)
    }
    if let token = NSEvent.addLocalMonitorForEvents(
      matching: [.flagsChanged, .keyDown],
      handler: { [weak self] e in
        self?.keys(e)
        return e
      })
    {
      monitors.append(token)
    }
  }
  private func handle(_ e: NSEvent) {
    guard !paused else { return }
    let tile = d.bool(forKey: "tilesOn")
    let bypass = e.modifierFlags.contains(.option)
    switch e.type {
    case .leftMouseDown:
      down = true
      dragging = false
      if tile { arrange.mouseDown(NSEvent.mouseLocation) }
    case .leftMouseDragged:
      dragging = true
      if tile {
        arrange.moved(bypass: bypass)
      } else if sceneDirector.automatic || displayProfiles.enabled {
        arrange.markInteraction()
      }
    case .leftMouseUp:
      down = false
      dragging = false
      if tile { arrange.mouseUp(bypass: bypass) }
    default: keys(e)
    }
  }
  private func keys(_ e: NSEvent) {
    guard !paused else { return }
    let shortcut = d.integer(forKey: "shortcut")
    let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
    let key: NSEvent.ModifierFlags = shortcut == 1 ? .control : shortcut == 2 ? .command : .option
    if e.type == .keyDown {
      tappedAt = 0
      held = false
      if shortcut == 3 && !e.isARepeat && e.keyCode == 49 && flags == [.control, .option] {
        invoke()
      }
      return
    }
    if shortcut == 3 { return }
    if flags == key {
      held = true
      pressedAt = e.timestamp
      return
    }
    if held && flags.isEmpty && e.timestamp - pressedAt < 0.38 {
      if tappedAt > 0 && e.timestamp - tappedAt < 0.42 {
        tappedAt = 0
        invoke()
      } else {
        tappedAt = e.timestamp
      }
    } else {
      tappedAt = 0
    }
    held = false
  }
  private func invoke() {
    let p = NSEvent.mouseLocation
    if d.bool(forKey: "edgeOn") && shelf.shortcuts(p) { return }
    if d.bool(forKey: "edgeOn") && shelf.tick(p, force: true) { return }
    if let s = NSScreen.screens.first(where: { $0.frame.contains(p) }) {
      if p.y > s.visibleFrame.maxY && d.bool(forKey: "trayOn") {
        tray.tick(at: p, force: true)
        return
      }
      if !s.visibleFrame.contains(p) && d.bool(forKey: "dockOn") {
        dock.tick(at: p, dragging: false, force: true)
        return
      }
    }
    let files = drop.finderSelection(at: p)
    if let first = files.first {
      if DropFiles.folder(first) {
        if d.bool(forKey: "dropOn") { drop.open(first, at: p) }
      } else if d.bool(forKey: "editOn") {
        FileEditor.shared.open(files)
      }
    } else if d.bool(forKey: "dockOn") {
      dock.tick(at: p, dragging: false, force: true)
    }
  }
  private func tick() {
    let time = ProcessInfo.processInfo.systemUptime
    if paused, let end = resumeAt, Date() >= end { pause() }
    if time - lastPermission > 2.4 {
      lastPermission = time
      syncPermission()
    }
    guard !paused else { return }
    let p = NSEvent.mouseLocation
    let pressed = NSEvent.pressedMouseButtons & 1 == 1
    if (down || dragging) && !pressed {
      down = false
      dragging = false
      arrange.mouseUp(bypass: NSEvent.modifierFlags.contains(.option))
    }
    if time - lastAutomationCheck >= 0.9 {
      lastAutomationCheck = time
      if trusted && !arrange.isInteracting { engine.retireClosedWindows(time) }
      let allowed =
        trusted && NSApp.modalWindow == nil && NSWorkspace.shared.frontmostApplication != nil
      displayProfiles.tick(arrange: arrange, time: time, allowed: allowed)
      sceneDirector.tick(
        arrange: arrange,
        allowed: allowed && !displayProfiles.pending && time >= displayProfiles.blockedUntil)
    }
    if d.bool(forKey: "edgeOn") { _ = shelf.tick(p) }
    if d.bool(forKey: "trayOn") { tray.tick(at: p) }
    if trusted {
      arrange.refresh(at: p)
      if d.bool(forKey: "dropOn") { drop.tick(at: p, dragging: dragging) }
      if d.bool(forKey: "dockOn") { dock.tick(at: p, dragging: dragging) }
    }
  }
}
