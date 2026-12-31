import AppKit
import ApplicationServices
import SwiftUI

@MainActor
private final class TrayPanel: NSPanel {
  weak var owner: TrayShelf?
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown {
      guard isKeyWindow, event.window === self else { return }
      if event.keyCode == 53, (firstResponder as? NSTextView)?.hasMarkedText() != true {
        owner?.dismiss()
        return
      }
    }
    super.sendEvent(event)
  }
}

@MainActor
final class TrayShelf: NSObject, ObservableObject {
  let info = TrayInfo()
  @Published private(set) var entries: [TrayEntry] = []
  @Published private(set) var images = [String: NSImage]()
  @Published private(set) var loading = false
  @Published private(set) var pinned = false
  @Published private(set) var feature: TrayFeature?
  @Published private(set) var notice = ""
  @Published var search = ""
  private var arrow: NSStatusItem?
  private var spacer: NSStatusItem?
  private var panel: TrayPanel?
  private var outside: Any?
  private var local: Any?
  private var scan: Task<Void, Never>?
  private var paused = true
  private var edge = 0
  private var dragStart: (point: CGPoint, origin: CGPoint)?
  private var trigger = ""
  private var blocked = ""
  private var entered: TimeInterval = 0
  private var left: TimeInterval = 0
  private var lastRead: TimeInterval = 0
  private var temporarilyOpenUntil: TimeInterval = 0
  private var mainArea = CGRect.zero
  private let prefs = UserDefaults.standard
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
  private var hideRequested: Bool {
    prefs.bool(forKey: "trayDivider") && prefs.bool(forKey: "trayCollapsed")
  }
  private var arrowFrame: CGRect? {
    guard let button = arrow?.button, let window = button.window else { return nil }
    return window.convertToScreen(button.convert(button.bounds, to: nil))
  }

  override init() {
    super.init()
    if prefs.object(forKey: "trayOn") as? Bool != false { pause(false) }
  }

  func pause(_ paused: Bool) {
    #if LOCAL_ONLY
    self.paused = true
    #else
    self.paused = paused
    if paused {
      dismiss()
      temporarilyOpenUntil = 0
      if let spacer {
        spacer.length = 12
        NSStatusBar.system.removeStatusItem(spacer)
      }
      if let arrow { NSStatusBar.system.removeStatusItem(arrow) }
      spacer = nil
      arrow = nil
      return
    }
    if arrow == nil {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      item.autosaveName = "PaneFlow.TrayShelf"
      item.button?.target = self
      item.button?.action = #selector(pressedArrow)
      item.button?.toolTip = PF("菜单栏应用", "Menu bar apps")
      arrow = item
    }
    configure()
    #endif
  }

  /// A reversible spacer only affects icons manually placed to its left.
  /// Never change another application's saved position or system preferences.
  func configure() {
    guard !paused else { return }
    arrow?.button?.toolTip = PF("菜单栏应用", "Menu bar apps")
    let drawDivider = prefs.bool(forKey: "trayDivider")
    if drawDivider, spacer == nil {
      let item = NSStatusBar.system.statusItem(withLength: 12)
      item.autosaveName = "PaneFlow.TrayBoundary"
      item.button?.target = self
      item.button?.action = #selector(pressedDivider)
      item.button?.title = "│"
      item.button?.toolTip = PF(
        "按住 ⌘ 把要收纳的图标移到此线左边，点此切换", "Command-drag icons to the left of this line. Click to toggle.")
      spacer = item
    }
    if !drawDivider, let spacer {
      spacer.length = 12
      NSStatusBar.system.removeStatusItem(spacer)
      self.spacer = nil
    }
    let collapse = hideRequested && temporarilyOpenUntil <= now
    if let spacer {
      // If the divider was dragged to the right of our arrow, hiding
      // would remove the only simple way to bring everything back.
      if collapse, spacer.length <= 20, let arrowFrame, let split = spacer.button?.window?.frame,
        arrowFrame.intersects(CGRect(x: split.minX, y: split.minY, width: 1, height: 1))
          || (abs(arrowFrame.midY - split.midY) < 15 && split.midX > arrowFrame.midX)
      {
        prefs.set(false, forKey: "trayCollapsed")
        notice = PF("请把分隔线放到箭头左边", "Place the divider to the left of the arrow")
        spacer.length = 12
        return
      }
      spacer.length = collapse ? 10_000 : 12
      spacer.button?.title = collapse ? "" : "│"
    }
    let symbol = collapse ? "chevron.down.circle.fill" : "chevron.down.circle"
    arrow?.button?.image = NSImage(
      systemSymbolName: symbol, accessibilityDescription: PF("菜单栏应用", "Menu bar apps"))
    if collapse {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
        guard let self, !self.paused, self.hideRequested else { return }
        if let rect = self.arrowFrame,
          NSScreen.screens.contains(where: { $0.frame.intersects(rect) })
        {
          return
        }
        self.setCollapsed(false)
        self.notice = PF("箭头不可见，已自动恢复图标", "Icons restored because the arrow was hidden")
      }
    }
  }

  func setCollapsed(_ value: Bool) {
    temporarilyOpenUntil = 0
    notice = ""
    if value { prefs.set(true, forKey: "trayDivider") }
    prefs.set(value, forKey: "trayCollapsed")
    configure()
  }

  @objc private func pressedDivider() { setCollapsed(!hideRequested) }
  @objc private func pressedArrow() { toggle() }

  func toggle() {
    guard !paused else { return }
    if panel != nil && feature == nil {
      if pinned { dismiss() } else { pin() }
      return
    }
    let rect = arrowFrame ?? CGRect(origin: NSEvent.mouseLocation, size: .zero)
    open(at: rect, pinned: true)
  }

  func pin() {
    pinned = true
    panel?.makeKeyAndOrderFront(nil)
  }

  private func nearEdge(_ point: CGPoint, _ screen: NSScreen) -> Int {
    let side = prefs.integer(forKey: "trayEdge")
    let bounds = screen.frame
    guard side == 1 && point.x <= bounds.minX + 3 || side == 2 && point.x >= bounds.maxX - 3,
      !Self.dockIsOn(side)
    else { return 0 }
    let shares =
      (prefs.object(forKey: "edgeOn") as? Bool != false)
      && (prefs.bool(forKey: "edgeRight") ? 2 : 1) == side
    if shares && point.y >= bounds.midY { return 0 }
    if point.y < bounds.minY + 12 || point.y > bounds.maxY - 38 { return 0 }
    return side
  }

  static func dockIsOn(_ side: Int) -> Bool {
    let dock = UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation")
    return (side == 1 && dock == "left") || (side == 2 && dock == "right")
  }

  func tick(at point: CGPoint, force: Bool = false) {
    guard !paused, dragStart == nil else { return }
    let t = now
    if temporarilyOpenUntil > 0 && t > temporarilyOpenUntil && NSEvent.pressedMouseButtons == 0 {
      temporarilyOpenUntil = 0
      configure()
    }
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
    if panel != nil, t - lastRead >= 5 {
      lastRead = t
      info.read(feature)
    }
    if panel?.frame.contains(point) == true || pinned && !force {
      left = 0
      return
    }
    if panel != nil && feature != nil && mainArea.contains(point) && !force {
      left = 0
      return
    }
    let side = nearEdge(point, screen)
    let onBar = point.y >= screen.frame.maxY - max(25, screen.frame.maxY - screen.visibleFrame.maxY)
    let anchor = arrowFrame
    var kind = ""
    var rect = CGRect(origin: point, size: .zero)
    var card: TrayFeature?
    if anchor?.contains(point) == true {
      kind = "arrow"
      rect = anchor ?? rect
    } else if side != 0 {
      kind = "side\(side)"
    } else if onBar && (force || prefs.object(forKey: "trayHover") as? Bool != false) {
      if let hit = TraySource.hovered(at: point) {
        kind = hit.0.rawValue
        rect = hit.1
        card = hit.0
      } else if force {
        kind = "bar"
      }
    }
    if !force
      && (prefs.object(forKey: "trayHover") as? Bool == false || NSEvent.pressedMouseButtons != 0)
    {
      kind = ""
    }
    if kind.isEmpty {
      blocked = ""
      trigger = ""
      if panel != nil && !mainArea.contains(point) {
        if left == 0 { left = t }
        if t - left > 0.35 { dismiss() }
      }
      return
    }
    left = 0
    if trigger != kind {
      trigger = kind
      entered = t
      blocked = ""
    }
    if !force && (kind == blocked || t - entered < 0.41) { return }
    if panel != nil && feature == card && edge == side && !force { return }
    open(at: rect, card: card, side: side, pinned: force)
  }

  private func open(at anchor: CGRect, card: TrayFeature? = nil, side: Int = 0, pinned hold: Bool) {
    #if !LOCAL_ONLY
    guard !paused else { return }
    dismiss()
    blocked = ""
    let screen =
      NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) })
      ?? NSScreen.main ?? NSScreen.screens.first
    guard let screen else { return }
    let area = screen.visibleFrame.insetBy(dx: 9, dy: 9)
    edge = side
    feature = card
    pinned = hold
    lastRead = now
    info.read(card)
    let width = min(area.width, card == nil ? 362 : 346)
    let height = min(area.height, card == nil ? (side == 0 ? 365 : 450) : 108)
    let x =
      side == 1
      ? area.minX
      : side == 2
        ? area.maxX - width : min(max(area.minX, anchor.midX - width / 2), area.maxX - width)
    let y =
      side == 0
      ? area.maxY - height : min(max(area.minY, anchor.midY - height / 2), area.maxY - height)
    mainArea = anchor.insetBy(dx: -4, dy: -5)
    let frame = CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    let p = TrayPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    p.owner = self
    p.level = .popUpMenu
    p.isFloatingPanel = true
    p.backgroundColor = .clear
    p.isOpaque = false
    p.hasShadow = false
    p.hidesOnDeactivate = false
    p.isReleasedWhenClosed = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    let look = prefs.integer(forKey: "look")
    p.appearance =
      look == 3 ? NSAppearance(named: .darkAqua) : look == 4 ? NSAppearance(named: .aqua) : nil
    let body = NSHostingView(rootView: TraySurface(tray: self, info: info, side: side))
    body.sizingOptions = []
    body.frame = CGRect(origin: .zero, size: frame.size)
    p.contentView = body
    panel = p
    if hold { p.makeKeyAndOrderFront(nil) } else { p.orderFrontRegardless() }
    if card == nil { refresh() }
    let mouseDownMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    outside = NSEvent.addGlobalMonitorForEvents(matching: mouseDownMask) { [weak self] _ in
      Task { @MainActor in self?.dismiss() }
    }
    local = NSEvent.addLocalMonitorForEvents(matching: mouseDownMask) { [weak self] event in
      guard let self else { return event }
      if event.window === self.panel {
        self.pin()
      } else if event.window !== self.arrow?.button?.window
        && event.window !== self.spacer?.button?.window
      {
        self.dismiss()
      }
      return event
    }
    #endif
  }

  func refresh() {
    guard panel != nil, feature == nil else { return }
    scan?.cancel()
    loading = true
    images = [:]
    scan = Task { [weak self] in
      let items = await TraySource.entries()
      guard !Task.isCancelled, let self, self.panel != nil else { return }
      self.entries = items
      self.loading = false
      if self.prefs.bool(forKey: "trayOriginals") {
        await TraySource.iconImages(items) { [weak self] key, image in self?.images[key] = image }
      }
    }
  }

  func activate(_ entry: TrayEntry) {
    #if !LOCAL_ONLY
    guard !paused else { return }
    guard ScopedAccess.trusted else {
      notice = PF("请先在「权限与隐私」选择应用。", "Choose apps in Privacy first.")
      return
    }
    guard ScopedAccess.allows(pid: entry.pid) else {
      notice = PF("未允许控制此应用。", "Control of this app is not allowed.")
      return
    }
    dismiss()
    let wait = hideRequested
    if wait {
      temporarilyOpenUntil = now + 20
      configure()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + (wait ? 0.32 : 0)) { [weak self] in
      guard let self, !self.paused, ScopedAccess.trusted, ScopedAccess.allows(pid: entry.pid)
      else { return }
      var pid: pid_t = 0
      guard AXUIElementGetPid(entry.element, &pid) == .success, pid == entry.pid else {
        self.toggle()
        self.notice = PF("图标已变更，菜单列表已刷新。", "The item changed. The list has been refreshed.")
        return
      }
      AXUIElementSetMessagingTimeout(entry.element, 0.32)
      var result = AXUIElementPerformAction(entry.element, kAXPressAction as CFString)
      if result == .actionUnsupported, ScopedAccess.allows(pid: pid) {
        result = AXUIElementPerformAction(entry.element, kAXShowMenuAction as CFString)
      }
      if result != .success && result != .cannotComplete {
        self.toggle()
        self.notice = PF(
          "此图标不支持通过辅助功能打开，请在菜单栏点按。",
          "This item does not expose a menu. Click its icon in the menu bar.")
      }
    }
    #endif
  }

  func dragHandle(end: Bool) {
    guard let panel else { return }
    let point = NSEvent.mouseLocation
    let origin = dragStart ?? (point: point, origin: panel.frame.origin)
    dragStart = origin
    let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? panel.screen
    guard let screen else {
      dragStart = nil
      return
    }
    let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
    let x = min(
      max(area.minX, origin.origin.x + point.x - origin.point.x), area.maxX - panel.frame.width)
    let y = min(
      max(area.minY, origin.origin.y + point.y - origin.point.y), area.maxY - panel.frame.height)
    panel.setFrameOrigin(CGPoint(x: x, y: y))
    if end {
      dragStart = nil
      let side = point.x <= screen.frame.minX + 58 ? 1 : point.x >= screen.frame.maxX - 58 ? 2 : 0
      guard side != 0 else { return }
      guard !Self.dockIsOn(side) else {
        notice = PF("这一侧有程序坞，请换另一侧。", "The Dock occupies this edge. Try the other side.")
        return
      }
      prefs.set(side, forKey: "trayEdge")
      open(at: CGRect(origin: point, size: .zero), side: side, pinned: true)
    }
  }

  func dismiss() {
    if let outside { NSEvent.removeMonitor(outside) }
    if let local { NSEvent.removeMonitor(local) }
    outside = nil
    local = nil
    scan?.cancel()
    scan = nil
    panel?.orderOut(nil)
    panel?.contentView = nil
    panel = nil
    if !trigger.isEmpty { blocked = trigger }
    feature = nil
    pinned = false
    search = ""
    left = 0
    entries = []
    images = [:]
    loading = false
    notice = ""
    dragStart = nil
    info.erase()
  }
}
