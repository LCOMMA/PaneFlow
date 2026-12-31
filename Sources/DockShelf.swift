import AppKit
import ApplicationServices
#if LOCAL_ONLY
@MainActor final class DockShelf {
  init(engine: WindowEngine) {}
  func tick(at point: CGPoint, dragging: Bool, force: Bool = false) {}
  func dismiss() {}
}
#else
import ScreenCaptureKit
import SwiftUI

/// A nonactivating panel keeps the user's source application active during a drag.
@MainActor
private final class DockShelfPanel: NSPanel {
  weak var shelf: DockShelf?
  override var canBecomeKey: Bool { shelf?.isDropping == false }
  override var canBecomeMain: Bool { false }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, let shelf, shelf.handle(event) { return }
    super.sendEvent(event)
  }
}

@MainActor
final class DockShelf: ObservableObject {
  private let engine: WindowEngine
  private var panel: DockShelfPanel?
  private struct Icon {
    let app: NSRunningApplication
    let frame: CGRect
    let screen: NSScreen
    var pid: pid_t { app.processIdentifier }
  }
  private struct ReturnPlan {
    let target: ManagedWindow
    let previous: ManagedWindow?
    let started: TimeInterval
    var ended: TimeInterval?
    var releasePoint: CGPoint?
  }
  private var candidate: Icon?
  private var suspended: pid_t?
  private var arrived = 0.0, left = 0.0, hoverTime = 0.0
  private var hoverTarget: String?
  private var lastPoint = CGPoint(x: -1, y: -1)
  private var idleMiss: (point: CGPoint, time: TimeInterval)?
  private var returnPlan: ReturnPlan?
  private var captureTask: Task<Void, Never>?
  private var active: Icon?
  private var epoch = 0
  private var defaults: UserDefaults { .standard }
  private func enabled(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }

  @Published fileprivate var items = [ManagedWindow]()
  @Published fileprivate var preview = [String: NSImage]()
  @Published fileprivate var query = "" {
    didSet {
      guard query != oldValue else { return }
      selected = 0
      refreshImages()
    }
  }
  @Published fileprivate var selected = 0
  fileprivate var columns = 1, rows = 1
  fileprivate var isDropping = false
  fileprivate var cardSize = CGSize(width: 213, height: 161)
  fileprivate let gap: CGFloat = 10
  fileprivate var barHeight: CGFloat { isDropping && pages == 1 ? 0 : 43 }
  fileprivate var pages: Int { max(1, (filtered.count + capacity - 1) / capacity) }
  fileprivate var page: Int { selected / capacity }
  fileprivate var capacity: Int { columns * rows }
  fileprivate var filtered: [ManagedWindow] {
    let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return key.isEmpty ? items : items.filter { $0.title.localizedStandardContains(key) }
  }
  fileprivate var visible: [ManagedWindow] {
    Array(filtered.dropFirst(page * capacity).prefix(capacity))
  }
  fileprivate var look: Int { defaults.integer(forKey: "look") }

  init(engine: WindowEngine) {
    self.engine = engine
  }

  private func icon(at point: CGPoint, openIfNeeded: Bool) -> Icon? {
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
      return nil
    }
    let f = screen.frame
    guard min(point.x - f.minX, point.y - f.minY, f.maxX - point.x) < 220 else { return nil }
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    guard let elm = ScopedAccess.hit(point, among: ["com.apple.dock"]) else { return nil }
    func attr(_ key: String) -> AnyObject? {
      var value: CFTypeRef?
      guard ScopedAccess.allows(elm),
        AXUIElementCopyAttributeValue(elm, key as CFString, &value) == .success else {
        return nil
      }
      return value
    }
    guard attr(kAXSubroleAttribute) as? String == kAXApplicationDockItemSubrole else { return nil }
    let apps = NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular && !$0.isTerminated
    }
    let title = attr(kAXTitleAttribute) as? String
    let url = (attr(kAXURLAttribute) as? URL)?.standardizedFileURL
    let target = url.flatMap { u in apps.first { $0.bundleURL?.standardizedFileURL == u } }
    let sameName = apps.filter { $0.localizedName == title }
    guard let app = target ?? (sameName.count == 1 ? sameName.first : nil) else {
      // Open a pinned, non-running app only on an explicit shortcut.
      if openIfNeeded, let url, url.isFileURL, url.pathExtension.lowercased() == "app",
        let id = Bundle(url: url)?.bundleIdentifier, ScopedAccess.allows(bundleID: id) {
        NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil)
      }
      return nil
    }
    guard ScopedAccess.allows(pid: app.processIdentifier) else { return nil }
    var p = CGPoint.zero
    var size = CGSize.zero
    var frame = CGRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48)
    if let a = attr(kAXPositionAttribute), let b = attr(kAXSizeAttribute),
      CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID(),
      AXValueGetValue(a as! AXValue, .cgPoint, &p), AXValueGetValue(b as! AXValue, .cgSize, &size),
      size.width > 0, size.height > 0
    {
      frame = CGRect(x: p.x, y: top - p.y - size.height, width: size.width, height: size.height)
    }
    return Icon(app: app, frame: frame, screen: screen)
  }

  func tick(at point: CGPoint, dragging: Bool, force: Bool = false) {
    let now = ProcessInfo.processInfo.systemUptime
    // Do not repeatedly hit-test an unrelated stationary app through AX.
    // Retry periodically for an auto-hidden Dock and immediately on movement,
    // an explicit shortcut, a live drag or a pending hover.
    if !force && !dragging && panel == nil && candidate == nil && returnPlan == nil,
      let miss = idleMiss, miss.point == point, now - miss.time < 0.45
    {
      return
    }
    idleMiss = nil
    if returnPlan != nil {
      finishDrop(at: point, dragging: dragging, now: now)
      if returnPlan != nil { return }
    }
    guard engine.trusted, ScopedAccess.allows(bundleID: "com.apple.dock"),
      active.map({ ScopedAccess.allows(pid: $0.pid) }) ?? true else {
      if panel != nil || candidate != nil { dismiss() }
      return
    }
    let hasFile = dragging && NSPasteboard(name: .drag).types?.contains(.fileURL) == true
    if !force
      && ((!enabled("dockHover") && panel == nil && !hasFile)
        || (hasFile && !enabled("dockDrop")) || (dragging && !hasFile && panel == nil))
    {
      if active != nil || candidate != nil { dismiss() }
      return
    }
    if let panel, panel.frame.contains(point) {
      left = 0
      if isDropping && !dragging {
        dismiss()
        return
      }
      if hasFile && !isDropping, let icon = active {
        show(icon, dragging: true, force: false, now: now)
        return
      }
      let local = CGPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y)
      if hasFile && pages > 1 && local.y >= panel.frame.height - barHeight {
        let delta = local.x - panel.frame.width / 2
        let step = abs(delta) > 112 || abs(delta) < 20 ? 0 : (delta < 0 ? -1 : 1)
        let tag = "page-\(step)"
        if hoverTarget != tag {
          hoverTarget = tag
          hoverTime = now
        }
        if step != 0 && now - hoverTime > 0.44 && (0..<pages).contains(page + step) {
          move(step * capacity)
        }
        return
      }
      let idx = visible.indices.first { tileRect($0).contains(local) }
      if let idx {
        let window = visible[idx]
        if hoverTarget != window.id {
          hoverTime = now
          hoverTarget = window.id
        }
        if point != lastPoint { selected = page * capacity + idx }
        if hasFile && now - hoverTime > 0.28 { reveal(window, now: now) }
      } else {
        hoverTarget = nil
      }
      lastPoint = point
      return
    }
    hoverTarget = nil
    if let hit = icon(at: point, openIfNeeded: force && !dragging) {
      left = 0
      if !force && suspended == hit.pid { return }
      suspended = nil
      if active?.pid == hit.pid && !force && isDropping == hasFile { return }
      if active != nil { hide() }
      if candidate?.pid != hit.pid {
        candidate = hit
        arrived = now
      }
      let delay = min(1.5, max(0.08, defaults.object(forKey: "dockDelay") as? Double ?? 0.5))
      guard force || now - arrived >= delay else { return }
      show(hit, dragging: hasFile, force: force, now: now)
    } else {
      candidate = nil
      suspended = nil
      if !force && !dragging && panel == nil { idleMiss = (point, now) }
      guard panel != nil else { return }
      if left == 0 { left = now }
      if now - left > 0.36 { hide() }
    }
  }

  private func show(_ icon: Icon, dragging: Bool, force: Bool, now: TimeInterval) {
    hide()
    guard ScopedAccess.allows(pid: icon.pid) else { return }
    let windows = engine.dockWindows(
      of: icon.app, includeMinimized: enabled("dockMinimized"), dragging: dragging)
    guard !windows.isEmpty else {
      suspended = icon.pid
      if force && !dragging && ScopedAccess.allows(pid: icon.pid) { icon.app.activate(options: []) }
      return
    }
    active = icon
    if dragging && windows.count == 1 {
      reveal(windows[0], now: now)
      return
    }
    items = windows
    isDropping = dragging
    let panel = DockShelfPanel(
      contentRect: layout(icon), styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.shelf = self
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.isFloatingPanel = true
    panel.level = .popUpMenu
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.acceptsMouseMovedEvents = true
    panel.animationBehavior = .none
    panel.appearance =
      look == 3 ? NSAppearance(named: .darkAqua) : (look == 4 ? NSAppearance(named: .aqua) : nil)
    let hosting = NSHostingView(rootView: DockShelfView(shelf: self))
    hosting.sizingOptions = []
    hosting.frame = CGRect(origin: .zero, size: panel.frame.size)
    panel.contentView = hosting
    self.panel = panel
    if dragging { panel.orderFrontRegardless() } else { panel.makeKeyAndOrderFront(nil) }
    refreshImages()
  }

  private func layout(_ anchor: Icon) -> CGRect {
    let bounds = anchor.screen.visibleFrame.insetBy(dx: 9, dy: 9)
    let display = anchor.screen.frame
    let icon = anchor.frame
    let side = min(icon.midX - display.minX, display.maxX - icon.midX) < icon.midY - display.minY
    let onLeft = icon.midX < display.midX
    var area = bounds
    if side && onLeft {
      area.origin.x = max(bounds.minX, icon.maxX + 8)
      area.size.width = bounds.maxX - area.minX
    } else if side {
      area.size.width = min(bounds.maxX, icon.minX - 8) - bounds.minX
    } else {
      area.origin.y = max(bounds.minY, icon.maxY + 10)
      area.size.height = bounds.maxY - area.minY
    }
    if area.width < 155 || area.height < 188 { area = bounds }
    let ideal = items.count == 3 && !isDropping ? 2 : min(4, items.count)
    columns = max(1, min(ideal, Int((area.width - gap) / 186)))
    rows = max(
      1, min(3, Int((area.height - gap - 43) / 146), (items.count + columns - 1) / columns))
    let width = min(237, floor((area.width - gap) / CGFloat(columns)) - gap)
    let height = min(
      floor(width * 0.68) + 29, floor((area.height - gap - barHeight) / CGFloat(rows)) - gap)
    cardSize = CGSize(width: width, height: height)
    let w = (width + gap) * CGFloat(columns) + gap
    let h = (height + gap) * CGFloat(rows) + gap + barHeight
    let x =
      side
      ? (onLeft ? area.minX : area.maxX - w) : min(max(icon.midX - w / 2, area.minX), area.maxX - w)
    let y = side ? min(max(icon.midY - h / 2, area.minY), area.maxY - h) : area.minY
    return CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h)
  }

  /// Local, top-origin coordinates shared by drawing, hit testing and file drags.
  fileprivate func tileRect(_ idx: Int) -> CGRect {
    let count = visible.count
    let shortage = (columns - (count % columns)) % columns
    let row = (idx + shortage) / columns
    let col = row == 0 ? CGFloat(idx) + CGFloat(shortage) / 2 : CGFloat((idx + shortage) % columns)
    let offset = max(0, rows - (count + columns - 1) / columns)
    return CGRect(
      x: gap + col * (cardSize.width + gap),
      y: gap + CGFloat(row + offset) * (cardSize.height + gap),
      width: cardSize.width, height: cardSize.height)
  }

  private func refreshImages() {
    captureTask?.cancel()
    // Off-screen/minimized windows have no authoritative WindowServer ID.
    // Use an app icon instead of guessing from private titles or geometry.
    let tasks = visible.filter { item in
      guard item.number != nil, preview[item.id] == nil,
        ScopedAccess.allows(item.element, expectedPID: item.pid) else { return false }
      // Two coincident windows cannot be distinguished safely by bounds alone.
      return !items.contains { other in
        other.id != item.id && other.number != nil && other.pid == item.pid
          && abs(other.frame.minX - item.frame.minX) <= 4
          && abs(other.frame.minY - item.frame.minY) <= 4
          && abs(other.frame.width - item.frame.width) <= 4
          && abs(other.frame.height - item.frame.height) <= 4
      }
    }
    guard panel != nil, !tasks.isEmpty, WindowScope.previewsEnabled && CGPreflightScreenCaptureAccess() else { return }
    captureTask = Task { [weak self] in
      guard
        let content = try? await SCShareableContent.excludingDesktopWindows(
          true, onScreenWindowsOnly: true)
      else { return }
      for item in tasks {
        guard !Task.isCancelled, self?.panel != nil else { return }
        guard let number = item.number, ScopedAccess.allows(item.element, expectedPID: item.pid)
        else { continue }
        let matches = content.windows.filter {
          $0.owningApplication?.processID == item.pid && $0.windowID == number && $0.windowLayer == 0
        }
        guard matches.count == 1, let source = matches.first, source.frame.width > 1,
          source.frame.height > 1
        else { continue }
        let filter = SCContentFilter(desktopIndependentWindow: source)
        let config = SCStreamConfiguration()
        let scale = min(492 / source.frame.width, 336 / source.frame.height, 1.5)
        config.width = max(2, Int(source.frame.width * scale))
        config.height = max(2, Int(source.frame.height * scale))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        guard WindowScope.previewsEnabled && CGPreflightScreenCaptureAccess(), ScopedAccess.allows(item.element, expectedPID: item.pid),
          let image = try? await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: config),
          !Task.isCancelled, ScopedAccess.allows(item.element, expectedPID: item.pid),
          WindowScope.previewsEnabled && CGPreflightScreenCaptureAccess()
        else { continue }
        self?.preview[item.id] = NSImage(cgImage: image, size: .zero)
      }
    }
  }

  fileprivate func move(_ amount: Int) {
    guard !filtered.isEmpty else { return }
    let oldPage = page
    selected = max(0, min(filtered.count - 1, selected + amount))
    hoverTarget = nil
    if oldPage != page { refreshImages() }
  }

  fileprivate func handle(_ event: NSEvent) -> Bool {
    if let editor = panel?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
    switch event.keyCode {
    case 53: dismiss()
    case 36, 76: if filtered.indices.contains(selected) { choose(filtered[selected]) }
    case 123: move(-1)
    case 124: move(1)
    case 125: move(columns)
    case 126: move(-columns)
    case 13 where event.modifierFlags.contains(.command):
      if filtered.indices.contains(selected) { close(filtered[selected]) }
    default: return false
    }
    return true
  }

  fileprivate func choose(_ w: ManagedWindow) {
    dismiss()
    engine.focus(w)
  }

  fileprivate func close(_ w: ManagedWindow) {
    // Press the app's native close button so save dialogs remain under its control.
    guard engine.closeWindow(w) else {
      NSSound.beep()
      return
    }
    let token = epoch
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
      guard let self, self.epoch == token, let icon = self.active else { return }
      let fresh = self.engine.dockWindows(
        of: icon.app, includeMinimized: self.enabled("dockMinimized"), dragging: false)
      guard !fresh.isEmpty, !fresh.contains(where: { $0.id == w.id }) else {
        self.dismiss()
        return
      }
      self.items = fresh
      self.selected = max(0, min(self.selected, self.filtered.count - 1))
      self.refreshImages()
    }
  }

  private func reveal(_ w: ManagedWindow, now: TimeInterval) {
    let prior = engine.focused()
    dismiss()
    engine.focus(w)
    guard enabled("dockRestore"), prior?.id != w.id else { return }
    returnPlan = ReturnPlan(target: w, previous: prior, started: now, ended: nil)
  }

  /// A real drag passes straight to the destination app. PaneFlow never
  /// accepts the payload or reads, copies or rewrites any of its files.
  private func finishDrop(at point: CGPoint, dragging: Bool, now: TimeInterval) {
    guard var plan = returnPlan else { return }
    guard engine.trusted, ScopedAccess.allows(plan.target.element, expectedPID: plan.target.pid),
      ScopedAccess.allows(bundleID: "com.apple.dock"), now - plan.started < 90 else {
      returnPlan = nil
      return
    }
    if dragging && plan.ended == nil { return }
    if plan.ended == nil {
      plan.ended = now
      plan.releasePoint = point
      returnPlan = plan
      return
    }
    let elapsed = now - (plan.ended ?? now)
    guard let origin = plan.releasePoint, !dragging, NSEvent.pressedMouseButtons == 0,
      hypot(point.x - origin.x, point.y - origin.y) < 16 else {
      returnPlan = nil
      return
    }
    guard elapsed >= 0.42 else { return }
    if let rect = engine.currentFrame(plan.target), rect.contains(point), elapsed < 1.6 { return }
    returnPlan = nil
    guard engine.focused()?.id == plan.target.id else { return }
    if plan.target.minimized { engine.setMinimized(plan.target, true) }
    if let prior = plan.previous { engine.focus(prior) }
  }

  private func hide() {
    epoch += 1
    captureTask?.cancel()
    captureTask = nil
    panel?.orderOut(nil)
    panel?.contentView = nil
    panel = nil
    items = []
    selected = 0
    query = ""
    preview = [:]
    active = nil
    candidate = nil
    hoverTarget = nil
    left = 0
  }

  func dismiss() {
    idleMiss = nil
    suspended = active?.pid ?? candidate?.pid
    returnPlan = nil
    hide()
  }
}

private struct DockSurface: ViewModifier {
  let look: Int
  let radius: CGFloat
  @ViewBuilder func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    Group {
      if #available(macOS 26.0, *), look == 0 || look == 1 || look == 3 {
        content.glassEffect(look == 1 ? .clear : .regular, in: shape)
      } else if look == 4 {
        content.background(Color(red: 0.985, green: 0.961, blue: 0.903), in: shape)
      } else if look == 5 {
        content.background(Color(nsColor: .windowBackgroundColor), in: shape)
      } else {
        content.background(.regularMaterial, in: shape)
      }
    }
    .overlay(shape.strokeBorder(Color.white.opacity(look == 5 ? 0.06 : 0.31), lineWidth: 0.75))
    .shadow(color: .black.opacity(0.19), radius: 5, y: 2)
  }
}

private struct DockShelfView: View {
  @ObservedObject var shelf: DockShelf
  @FocusState private var typing: Bool
  @State private var presented = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { geo in
      ZStack(alignment: .topLeading) {
        if shelf.filtered.isEmpty {
          Text(PF("没有匹配的窗口", "No matching windows"))
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 18).padding(.vertical, 10)
            .modifier(DockSurface(look: shelf.look, radius: 18))
            .position(x: geo.size.width / 2, y: (geo.size.height - shelf.barHeight) / 2)
        }
        ForEach(Array(shelf.visible.enumerated()), id: \.element.id) { idx, item in
          let rect = shelf.tileRect(idx)
          let selected = shelf.selected == shelf.page * shelf.capacity + idx
          tile(item, active: selected)
            .scaleEffect(presented ? (selected && shelf.isDropping ? 1.035 : 1) : 0.88)
            .opacity(presented ? 1 : 0)
            .position(x: rect.midX, y: rect.midY + (presented ? 0 : 14))
            .animation(
              reduceMotion
                ? nil
                : .spring(duration: 0.26, bounce: 0.22)
                  .delay(Double(min(5, idx)) * 0.018), value: presented
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: selected)
        }
        if !shelf.isDropping {
          toolbar.frame(width: min(380, geo.size.width - 20), height: 34)
            .position(x: geo.size.width / 2, y: geo.size.height - 26)
        } else if shelf.pages > 1 {
          HStack(spacing: 15) {
            Image(systemName: "chevron.left").opacity(shelf.page == 0 ? 0.25 : 1)
            Text("\(shelf.page + 1) / \(shelf.pages)").monospacedDigit()
            Image(systemName: "chevron.right").opacity(shelf.page + 1 == shelf.pages ? 0.25 : 1)
          }
          .padding(.horizontal, 20).frame(height: 32)
          .modifier(DockSurface(look: shelf.look, radius: 16))
          .position(x: geo.size.width / 2, y: geo.size.height - 26)
        }
      }
      .frame(width: geo.size.width, height: geo.size.height)
      .onAppear {
        presented = true
        if !shelf.isDropping { typing = true }
      }
    }
  }

  private var toolbar: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField(PF("应用名或序号", "App or number"), text: $shelf.query)
        .textFieldStyle(.plain)
        .focused($typing)
        .font(.system(size: 12, weight: .medium))
        .onSubmit {
          if shelf.filtered.indices.contains(shelf.selected) {
            shelf.choose(shelf.filtered[shelf.selected])
          }
        }
      if !shelf.query.isEmpty {
        Button {
          shelf.query = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .accessibilityLabel(PF("清除搜索", "Clear search"))
      }
      if shelf.pages > 1 {
        Button {
          shelf.move(-shelf.capacity)
        } label: {
          Image(systemName: "chevron.left")
        }
        .disabled(shelf.page == 0).accessibilityLabel(PF("上一页", "Previous page"))
        Text("\(shelf.page + 1)/\(shelf.pages)").monospacedDigit()
        Button {
          shelf.move(shelf.capacity)
        } label: {
          Image(systemName: "chevron.right")
        }
        .disabled(shelf.page + 1 >= shelf.pages).accessibilityLabel(PF("下一页", "Next page"))
      } else {
        Text("\(shelf.filtered.count)").foregroundStyle(.secondary).monospacedDigit()
      }
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 12).frame(height: 34)
    .modifier(DockSurface(look: shelf.look, radius: 17))
  }

  private func tile(_ item: ManagedWindow, active: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
    let width = shelf.cardSize.width
    let height = max(48, shelf.cardSize.height - 33)
    return VStack(spacing: 5) {
      ZStack(alignment: .topTrailing) {
        Group {
          if let shot = shelf.preview[item.id] {
            Image(nsImage: shot).resizable().scaledToFit()
              .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
          } else {
            Image(nsImage: item.icon).resizable().scaledToFit()
              .frame(width: min(width / 3, height * 0.62))
              .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
          }
        }
        .frame(width: width - 8, height: height - 8)
        .padding(4)
        .modifier(DockSurface(look: shelf.look, radius: 15))
        .overlay(shape.strokeBorder(active ? Color.accentColor : .clear, lineWidth: 2.4))
        if active && !shelf.isDropping {
          Button {
            shelf.close(item)
          } label: {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
              .foregroundStyle(.white).frame(width: 22, height: 22)
              .background(Color.black.opacity(0.68), in: Circle())
          }
          .buttonStyle(.plain).padding(7)
          .accessibilityLabel(PF("关闭窗口", "Close window")).help(PF("关闭窗口  ⌘W", "Close window  ⌘W"))
        }
      }
      HStack(spacing: 5) {
        Image(nsImage: item.icon).resizable().scaledToFit().frame(width: 15, height: 15)
        Text(item.title).font(
          .system(
            size: 12, weight: .semibold,
            design: shelf.look == 4 ? .serif : .default)
        )
        .lineLimit(1).truncationMode(.middle)
        if item.minimized {
          Text(PF("已最小化", "Minimized")).font(.system(size: 10, weight: .medium)).foregroundStyle(
            .secondary
          )
          .fixedSize()
        }
      }
      .padding(.horizontal, 9).frame(height: 26)
      .modifier(DockSurface(look: shelf.look, radius: 10))
    }
    .frame(width: width, height: shelf.cardSize.height)
    .contentShape(Rectangle())
    .onTapGesture { if !shelf.isDropping { shelf.choose(item) } }
    .accessibilityElement(children: .contain)
    .accessibilityAction { shelf.choose(item) }
  }
}

#endif
