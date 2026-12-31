import AppKit
import Combine

@MainActor final class Arrange: ObservableObject {
  let engine: WindowEngine
  var notice: (String) -> Void = { _ in }
  private let glass = GlassOverlay()
  private let workspaceStore = WorkspaceStore()
  private var sessionIDs = [String: (workspace: SavedWorkspace, ids: [String])]()
  private var windows = [String: ManagedWindow]()
  private(set) var groups = [LayoutGroup]()
  private var folds = [String: GroupMinimization]()
  private var dividers = [GlassDivider]()
  private var showing: [String] = []
  private struct Snapshot {
    var frames: [String: CGRect]
    var groups: [LayoutGroup]
  }
  private var history = [Snapshot]() {
    didSet {
      let available = !history.isEmpty
      if available != canUndo { canUndo = available }
    }
  }
  @Published private(set) var canUndo = false
  private struct Drag {
    let window: ManagedWindow
    var others: [(String, CGRect)]?
    var sampledAt: TimeInterval = 0
    var original: LayoutGroup?
    var result: LayoutGroup?
    var detached = false
    var moved = false
  }
  private var drag: Drag?
  private var scaling = false
  private(set) var lastInteraction: TimeInterval = 0
  var isInteracting: Bool { scaling || drag != nil || NSEvent.pressedMouseButtons != 0 }
  func markInteraction() { lastInteraction = ProcessInfo.processInfo.systemUptime }
  private var lastMove: TimeInterval = 0
  private var lastCheck: TimeInterval = 0
  private var prefs: UserDefaults { .standard }
  private var gap: CGFloat { CGFloat(max(4, prefs.double(forKey: "gap"))) }
  init(_ engine: WindowEngine) { self.engine = engine }
  private func screen(_ rect: CGRect) -> CGRect {
    func area(_ s: NSScreen) -> CGFloat {
      let i = s.frame.intersection(rect)
      return i.isNull ? 0 : i.width * i.height
    }
    return NSScreen.screens.max { area($0) < area($1) }?.visibleFrame ?? rect
  }
  private func index(_ id: String) -> Int? { groups.firstIndex { $0.ids.contains(id) } }
  private func remember(_ ws: [ManagedWindow]) { for w in ws { windows[w.id] = w } }
  private func prune() {
    let groupKeys = Set(groups.map { $0.ids[0] })
    folds = folds.filter { groupKeys.contains($0.key) }
    var live = Set(groups.flatMap(\.ids))
    for state in history {
      live.formUnion(state.frames.keys)
      live.formUnion(state.groups.flatMap(\.ids))
    }
    windows = windows.filter { live.contains($0.key) }
  }

  // AX lists only manageable windows. Include other on-screen surfaces as
  // occluders without requesting screen pixels or collecting window titles.
  private func stack() -> [(CGWindowID, CGRect)] {
    guard engine.trusted else { return [] }
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let rows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]],
      let top = NSScreen.screens.first?.frame.maxY
    else { return [] }
    return rows.compactMap { row in
      guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
        let level = row[kCGWindowLayer as String] as? Int, level >= 0,
        level <= NSWindow.Level.floating.rawValue,
        let number = row[kCGWindowNumber as String] as? CGWindowID,
        (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
        let value = row[kCGWindowBounds as String] as? [String: Any],
        let r = CGRect(dictionaryRepresentation: value as CFDictionary),
        r.width > 1, r.height > 1
      else { return nil }
      return (number, CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height))
    }
  }

  private func targets(for d: Drag) -> [(String, CGRect)] {
    let ids = Set(d.original?.ids ?? [d.window.id])
    var known = [CGWindowID: String]()
    let available = Set((d.others ?? []).map { $0.0 })
    for id in ids.union(available) {
      if let number = windows[id]?.number { known[number] = id }
    }
    return stack().compactMap { number, rect in
      let id = known[number] ?? ""
      if ids.contains(id) { return nil }
      return (available.contains(id) ? id : "", rect)
    }
  }

  private func capture(_ ids: [String], original: ManagedWindow? = nil) {
    var frames = [String: CGRect]()
    for id in ids {
      if id == original?.id {
        frames[id] = original?.frame
      } else if let w = windows[id] {
        frames[id] = engine.currentFrame(w)
      }
    }
    history.append(Snapshot(frames: frames, groups: groups))
    if history.count > 16 { history.removeFirst() }
  }
  func undo() {
    guard engine.trusted else { return }
    markInteraction()
    guard let state = history.popLast() else { return }
    clearSeams()
    for (id, r) in state.frames { if let w = windows[id] { engine.place(w, in: r) } }
    groups = state.groups
    folds.removeAll()
    prune()
    glass.show(Array(state.frames.values))
    glass.hide(true)
  }
  func dissolve() {
    markInteraction()
    cancel()
    groups.removeAll()
    folds.removeAll()
    prune()
  }
  func cancel() {
    drag = nil
    scaling = false
    glass.hide()
    clearSeams()
    prune()
  }
  private func clearSeams() {
    dividers.forEach { $0.close() }
    dividers.removeAll()
    showing.removeAll()
  }
  private func participates(_ window: ManagedWindow) -> Bool {
    guard ScopedAccess.allows(window.element, expectedPID: window.pid) else { return false }
    let excluded = prefs.stringArray(forKey: "layoutExclusions") ?? []
    guard !excluded.isEmpty,
      let id = NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier
    else { return true }
    return !excluded.contains(id)
  }
  // Keep excluded windows in the physical stack for occlusion, and leave
  // their Dock previews untouched. Older undo entries must also respect this rule.
  func updateExclusions(_ bundleIDs: [String]) {
    prefs.set(Array(Set(bundleIDs)).sorted(), forKey: "layoutExclusions")
    cancel()
    let excluded = Set(windows.values.filter { !participates($0) }.map(\.id))
    guard !excluded.isEmpty else { return }
    groups.removeAll { !excluded.isDisjoint(with: $0.ids) }
    history = history.compactMap { state in
      let frames = state.frames.filter { !excluded.contains($0.key) }
      guard !frames.isEmpty else { return nil }
      return Snapshot(
        frames: frames, groups: state.groups.filter { excluded.isDisjoint(with: $0.ids) })
    }
    prune()
  }
  func mouseDown(_ p: CGPoint) {
    guard !scaling else { return }
    if drag != nil { cancel() }
    guard let w = engine.at(p, titleBarHeight: 85), participates(w) else { return }
    drag = Drag(window: w, original: index(w.id).map { groups[$0] })
  }
  func moved(bypass: Bool, final: Bool = false) {
    let now = ProcessInfo.processInfo.systemUptime
    guard var d = drag, final || now - lastMove > 0.014, !scaling else { return }
    lastMove = now
    let w = d.window
    guard let box = engine.currentFrame(w) else {
      cancel()
      return
    }
    if abs(box.width - w.frame.width) > 4 || abs(box.height - w.frame.height) > 4 {
      markInteraction()
      if let i = index(w.id) {
        groups.remove(at: i)
        clearSeams()
      }
      cancel()
      return
    }
    let delta = CGPoint(x: box.minX - w.frame.minX, y: box.minY - w.frame.minY)
    guard d.moved || hypot(delta.x, delta.y) > 4 else { return }
    markInteraction()
    if !d.moved {
      clearSeams()
      d.moved = true
      d.detached = bypass
      remember([w])
      if !bypass {
        let list = engine.list(includeMinimized: false).filter(participates)
        remember(list)
        let current = Set(list.map(\.id)).union([w.id])
        // A partially minimized or off-Space group must not be
        // unminimized by a drag. Keep hidden members out of the layout.
        if let old = d.original, !Set(old.ids).isSubset(of: current) {
          groups.removeAll { $0.ids.contains(w.id) }
          d.original = nil
        }
        let blocked = Set(groups.filter { !Set($0.ids).isSubset(of: current) }.flatMap(\.ids))
        d.others = list.filter { !blocked.contains($0.id) }.map { ($0.id, $0.frame) }
      }
    }
    d.result = nil
    let visible = screen(box)
    if bypass || d.detached {
      d.detached = true
      glass.hide()
      drag = d
      return
    }
    var moving = LayoutGroup(tree: .leaf(w.id), frame: box, gap: gap)
    if let g = d.original {
      moving = g.translated(by: delta, within: visible)
      for (id, r) in moving.frames where id != w.id {
        if let member = windows[id] { engine.place(member, in: r) }
      }
    }
    if final || d.sampledAt == 0 || now - d.sampledAt > 0.25 {
      d.others = targets(for: d)
      d.sampledAt = now
    }
    let targets = (d.others ?? []).filter { visible.intersects($0.1) }
    if let hit = Attraction.best(
      moving.frame, among: targets, radius: CGFloat(prefs.double(forKey: "magnet")), within: visible
    ),
      let dest = targets.first(where: { $0.0 == hit.target })?.1
    {
      var target =
        index(hit.target).map { groups[$0] }
        ?? LayoutGroup(tree: .leaf(hit.target), frame: dest, gap: gap)
      target.gap = gap
      if Set(target.ids).isSubset(of: Set(targets.map { $0.0 })),
        let candidate = target.joined(moving, to: hit.target, edge: hit.edge, within: visible)
      {
        d.result = candidate
        glass.show(
          Array(moving.frames.values) + Array(target.frames.values),
          pair: (dest, moving.frame, hit.edge))
      } else {
        glass.hide()
      }
    } else {
      glass.hide()
    }
    drag = d
  }
  func mouseUp(bypass: Bool) {
    guard let start = drag else { return }
    if start.moved { moved(bypass: bypass, final: true) }
    guard let d = drag else { return }
    defer { if d.moved { prune() } }
    drag = nil
    glass.hide()
    guard d.moved else { return }
    markInteraction()
    if let next = d.result, !bypass {
      capture(next.ids, original: d.window)
      if let old = d.original {
        for (id, r) in old.frames { history[history.count - 1].frames[id] = r }
      }
      commit(next)
    } else if let i = index(d.window.id), let old = d.original,
      let current = engine.currentFrame(d.window)
    {
      if d.detached || bypass {
        groups.remove(at: i)
        return
      }
      let shift = CGPoint(
        x: current.minX - d.window.frame.minX, y: current.minY - d.window.frame.minY)
      let next = old.translated(by: shift, within: screen(current))
      if apply(next) { groups[i] = next } else { groups.remove(at: i) }
    }
  }
  private func apply(_ g: LayoutGroup) -> Bool {
    var ok = true
    for (id, rect) in g.frames {
      guard let w = windows[id], engine.place(w, in: rect) else {
        ok = false
        continue
      }
    }
    return ok
  }
  @discardableResult private func commit(_ initial: LayoutGroup, quiet: Bool = false) -> Bool {
    markInteraction()
    var g = initial
    var success = apply(g)
    if !success {
      // A first placement discovers the minimum size enforced by each app.
      for (id, r) in g.frames {
        guard let w = windows[id], let a = engine.currentFrame(w) else { continue }
        g.minimumSizes[id] = CGSize(
          width: a.width > r.width + 2 ? a.width : 180,
          height: a.height > r.height + 2 ? a.height : 110)
      }
      let s = screen(g.frame)
      let minimum = g.minimumSize
      if minimum.width <= s.width, minimum.height <= s.height {
        g.frame.size.width = max(g.frame.width, minimum.width)
        g.frame.size.height = max(g.frame.height, minimum.height)
        g = g.translated(by: .zero, within: s)
        success = apply(g)
      }
    }
    guard success else {
      undo()
      if !quiet {
        notice(
          PF("窗口受应用最小尺寸限制，已尝试还原。", "A window refused the layout. Tried restoring its position."))
      }
      return false
    }
    let set = Set(g.ids)
    groups.removeAll { !set.isDisjoint(with: $0.ids) }
    groups.append(g)
    folds[g.ids[0]] = GroupMinimization()
    prune()
    for id in g.ids.reversed() where !quiet {
      if let w = windows[id] { engine.raise(w) }
    }
    glass.show(Array(g.frames.values))
    glass.hide(true)
    clearSeams()
    return true
  }
  func candidates(on screen: NSScreen) -> [ManagedWindow] {
    let visible = screen.visibleFrame
    return engine.list(includeMinimized: false).filter { w in
      participates(w) && self.screen(w.frame) == visible && engine.canArrange(w)
    }
  }
  @discardableResult
  func tile(
    _ windows: [ManagedWindow], on screen: NSScreen, vertical: Bool = true, ratio: CGFloat = 0.5
  ) -> Bool {
    guard !isInteracting, engine.trusted, ratio.isFinite, (2...4).contains(windows.count),
      Set(windows.map(\.id)).count == windows.count,
      windows.allSatisfy({
        participates($0) && engine.canArrange($0) && self.screen($0.frame) == screen.visibleFrame
      })
    else { return false }
    return makeTiles(
      windows, within: screen.visibleFrame, vertical: vertical, ratio: min(0.77, max(0.23, ratio)),
      quiet: true)
  }
  @discardableResult func quick(_ count: Int, vertical: Bool = true, ratio: CGFloat? = nil) -> Bool
  {
    guard (2...4).contains(count) else { return false }
    guard engine.trusted else {
      engine.requestAccess()
      return false
    }
    // canArrange queries the owning process. Stop as soon as the
    // requested number of eligible windows is known.
    var ws: [ManagedWindow] = []
    for w in engine.list(includeMinimized: false) where participates(w) && engine.canArrange(w) {
      ws.append(w)
      if ws.count == count { break }
    }
    guard ws.count == count else {
      notice(
        PF(
          "请在已允许的应用中打开 \(count) 个可调整大小的窗口。请先退出全屏或恢复最小化的窗口。",
          "Open \(count) resizable windows in allowed apps on this desktop. Exit full screen or restore minimized windows first."))
      return false
    }
    return makeTiles(
      ws, within: screen(ws[0].frame), vertical: vertical,
      ratio: ratio ?? (count == 3 ? 0.61 : 0.5),
      quiet: false)
  }
  private func makeTiles(
    _ ws: [ManagedWindow], within frame: CGRect, vertical: Bool, ratio: CGFloat, quiet: Bool
  ) -> Bool {
    let count = ws.count
    remember(ws)
    let ids = ws.map(\.id)
    let one = TileTree.leaf(ids[0])
    let two = TileTree.leaf(ids[1])
    var tree = TileTree.split(
      vertical: count == 4 ? true : vertical, ratio: count == 4 ? 0.5 : ratio, first: one,
      second: two)
    if count == 3 {
      tree = .split(
        vertical: true, ratio: ratio, first: one,
        second: .split(vertical: false, ratio: 0.5, first: two, second: .leaf(ids[2])))
    }
    if count == 4 {
      tree = .split(
        vertical: false, ratio: 0.5, first: tree,
        second: .split(vertical: true, ratio: 0.5, first: .leaf(ids[2]), second: .leaf(ids[3])))
    }
    let layout = LayoutGroup(tree: tree, frame: frame.insetBy(dx: gap, dy: gap), gap: gap)
    guard layout.minimumSize.width <= layout.frame.width,
      layout.minimumSize.height <= layout.frame.height
    else {
      prune()
      if !quiet { notice(PF("显示器可用空间不足。", "Not enough space on this display.")) }
      return false
    }
    capture(ids)
    guard history.last?.frames.count == ids.count else {
      _ = history.popLast()
      prune()
      if !quiet {
        notice(PF("窗口已发生变化，请重新套用布局。", "Windows changed. Please reapply this layout."))
      }
      return false
    }
    return commit(layout, quiet: quiet)
  }
  func foldLast() {
    markInteraction()
    guard let group = groups.last else { return }
    let flags = group.ids.compactMap { id in windows[id].flatMap { engine.isMinimized($0) } }
    guard flags.count == group.ids.count else { return }
    fold(group, !flags.contains(true))
  }
  private func fold(_ g: LayoutGroup, _ flag: Bool) {
    clearSeams()
    for id in g.ids { if let w = windows[id] { engine.setMinimized(w, flag) } }
    folds[g.ids[0], default: GroupMinimization()].requested(
      flag, at: ProcessInfo.processInfo.systemUptime)
  }
  private func showDividers(_ group: LayoutGroup) {
    if showing == group.ids && !dividers.isEmpty { return }
    clearSeams()
    showing = group.ids
    for (idx, seam) in group.seams.enumerated() {
      var down: CGPoint?
      var anchor = CGPoint.zero
      var changed = false
      let handle = GlassDivider(seam) { [weak self] kind, point in
        guard let self, let i = self.index(group.ids[0]) else { return }
        if kind == .leftMouseDown {
          let current = self.groups[i].seams
          guard current.indices.contains(idx) else { return }
          down = point
          changed = false
          anchor = CGPoint(x: current[idx].frame.midX, y: current[idx].frame.midY)
          self.scaling = true
          return
        }
        guard self.scaling, let origin = down else { return }
        let delta = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        if !changed {
          guard abs(seam.vertical ? delta.x : delta.y) >= 1 else {
            if kind == .leftMouseUp { self.scaling = false }
            return
          }
          changed = true
          self.markInteraction()
          self.capture(group.ids)
        }
        let pointer = CGPoint(x: anchor.x + delta.x, y: anchor.y + delta.y)
        let now = ProcessInfo.processInfo.systemUptime
        if kind == .leftMouseDragged && now - self.lastMove < 0.023 { return }
        self.markInteraction()
        self.lastMove = now
        let old = self.groups[i]
        guard old.seams.indices.contains(idx) else {
          self.cancel()
          return
        }
        var next = old.resized(old.seams[idx], to: pointer)
        if next == old {
          if kind == .leftMouseUp {
            self.scaling = false
            self.glass.hide(true)
          }
          return
        }
        if !self.apply(next) {
          for (id, r) in next.frames {
            guard let w = self.windows[id], let a = self.engine.currentFrame(w) else { continue }
            var limit = next.minimumSizes[id] ?? CGSize(width: 180, height: 110)
            if a.width > r.width + 2 { limit.width = a.width }
            if a.height > r.height + 2 { limit.height = a.height }
            next.minimumSizes[id] = limit
          }
          next = next.resized(seam, to: pointer)
          if !self.apply(next) {
            next = old
            _ = self.apply(old)
          }
        }
        self.groups[i] = next
        for (v, item) in zip(self.dividers, next.seams) { v.move(item) }
        self.glass.show(Array(next.frames.values))
        if kind == .leftMouseUp {
          self.scaling = false
          self.glass.hide(true)
        }
      }
      dividers.append(handle)
    }
  }
  func refresh(at point: CGPoint) {
    if scaling && NSEvent.pressedMouseButtons & 1 == 0 {
      scaling = false
      glass.hide(true)
    }
    guard !scaling, drag == nil, !groups.isEmpty else { return }
    let now = ProcessInfo.processInfo.systemUptime
    guard now - lastCheck > 0.22 else { return }
    lastCheck = now
    let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
    var active: LayoutGroup?
    var stale = Set<String>()
    for group in groups {
      let items = group.ids.compactMap { windows[$0] }
      let flags = items.compactMap { engine.isMinimized($0) }
      guard flags.count == group.ids.count else {
        stale.insert(group.ids[0])
        continue
      }
      if let flag = folds[group.ids[0], default: GroupMinimization()].observe(
        flags, linked: prefs.bool(forKey: "linkedMinimize"), at: now
      ) {
        fold(group, flag)
        continue
      }
      guard !flags.contains(true), items.contains(where: { $0.pid == pid }) else { continue }
      let valid = group.frames.allSatisfy { id, goal in
        guard let w = windows[id], let f = engine.currentFrame(w) else { return false }
        return abs(f.minX - goal.minX) < 4 && abs(f.minY - goal.minY) < 4
          && abs(f.width - goal.width) < 4 && abs(f.height - goal.height) < 4
      }
      if !valid {
        stale.insert(group.ids[0])
        continue
      }
      if group.frame.contains(point),
        group.seams.contains(where: { $0.frame.insetBy(dx: -105, dy: -105).contains(point) })
      {
        active = group
      }
    }
    if !stale.isEmpty {
      groups.removeAll { stale.contains($0.ids[0]) }
      prune()
    }
    guard let g = active, engine.hasFocus(in: g.ids.compactMap { windows[$0] }) else {
      clearSeams()
      return
    }
    var remaining = Set(g.ids.compactMap { windows[$0]?.number })
    guard remaining.count == g.ids.count else {
      clearSeams()
      return
    }
    let gutters = g.seams.map(\.frame)
    for (number, r) in stack() {
      if remaining.remove(number) == nil && gutters.contains(where: { !$0.intersection(r).isEmpty })
      {
        clearSeams()
        return
      }
      if remaining.isEmpty { break }
    }
    if remaining.isEmpty { showDividers(g) } else { clearSeams() }
  }
}

extension Arrange {
  var workspaces: [String] { workspaceStore.names }

  private func workspaceWindows(_ list: [ManagedWindow]) -> [WorkspaceWindow] {
    list.compactMap { item in
      guard let bundle = NSRunningApplication(processIdentifier: item.pid)?.bundleIdentifier else {
        return nil
      }
      return WorkspaceWindow(id: item.id, bundle: bundle)
    }
  }

  private func confirmWorkspace(_ name: String, deleting: Bool) -> Bool {
    let dialog = NSAlert()
    dialog.messageText =
      deleting
      ? PF("删除布局“\(name)”？", "Delete “\(name)”?")
      : PF("替换已有布局“\(name)”？", "Replace “\(name)”?")
    dialog.informativeText = PF("当前窗口保持原样。", "Open windows will stay in place.")
    let action = dialog.addButton(withTitle: deleting ? PF("删除", "Delete") : PF("替换", "Replace"))
    action.hasDestructiveAction = true
    dialog.addButton(withTitle: PF("取消", "Cancel"))
    NSApp.activate()
    return dialog.runModal() == .alertFirstButtonReturn
  }

  func saveWorkspace() {
    guard engine.trusted else {
      engine.requestAccess()
      return
    }
    guard !scaling, drag == nil else { return }
    let focused = engine.focused()?.id
    guard let group = groups.last(where: { $0.ids.contains(focused ?? "") }) ?? groups.last else {
      notice(PF("请先吸附至少两个窗口，或使用快速排列。", "Snap two windows together or use a quick layout first."))
      return
    }
    let order = workspaceWindows(engine.list(includeMinimized: false).filter(participates))
    guard
      let layout = try? SavedWorkspace(group: group, screen: screen(group.frame), ordered: order)
    else {
      notice(PF("请将组内窗口全部恢复到当前桌面后再保存。", "Restore all group windows on this desktop before saving."))
      return
    }
    let dialog = NSAlert()
    dialog.messageText = PF("保存窗口布局", "Save window layout")
    dialog.informativeText = PF(
      "共 \(group.ids.count) 个窗口。仅保存应用标识、顺序和布局，不保存标题。",
      "\(group.ids.count) windows. Only app identifiers, order and layout are saved. Titles stay private."
    )
    let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 300, height: 26))
    field.placeholderString = PF("布局名称", "Layout name")
    var n = 1
    while workspaces.contains(PF("布局 \(n)", "Layout \(n)")) { n += 1 }
    field.stringValue = PF("布局 \(n)", "Layout \(n)")
    dialog.accessoryView = field
    dialog.window.initialFirstResponder = field
    dialog.addButton(withTitle: PF("保存", "Save"))
    dialog.addButton(withTitle: PF("取消", "Cancel"))
    NSApp.activate()
    guard dialog.runModal() == .alertFirstButtonReturn else { return }
    let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    if workspaces.contains(name), !confirmWorkspace(name, deleting: false) { return }
    do {
      try workspaceStore.save(layout, named: name)
      sessionIDs[name] = (layout, group.ids)
      notice(PF("已保存布局“\(name)”。", "Saved “\(name)”."))
    } catch {
      notice(PF("请使用 1 至 64 个字符的布局名称。", "Use a layout name of 1 to 64 characters."))
    }
  }

  func restoreWorkspace(_ name: String) {
    guard engine.trusted else {
      engine.requestAccess()
      return
    }
    guard
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main
    else { return }
    _ = restoreWorkspace(name, on: screen, quiet: false)
  }
  @discardableResult
  func restoreWorkspace(
    _ name: String, on screen: NSScreen, quiet: Bool, acrossDisplays: Bool = false,
    sceneWindow: String? = nil, preserving: Set<String> = []
  ) -> Bool {
    guard engine.trusted, !scaling, drag == nil else { return false }
    func report(_ text: String) { if !quiet { notice(text) } }
    // A scene rule stays on its own display. A saved cabling arrangement can
    // explicitly bring windows over from another display on this desktop.
    let list =
      quiet && !acrossDisplays
      ? candidates(on: screen)
      : engine.list(includeMinimized: false).filter(participates).filter(engine.canArrange)
    do {
      let saved = try workspaceStore.load(name)
      let order = workspaceWindows(list)
      let matching =
        sceneWindow.map { WorkspaceWindow.forScene(order, activeID: $0, protected: preserving) }
        ?? order
      let cached = sessionIDs[name]
      let preferred = sceneWindow == nil && cached?.workspace == saved ? (cached?.ids ?? []) : []
      let layout = try saved.resolve(
        on: screen.visibleFrame, ordered: matching, preferredIDs: preferred)
      let ids = Set(layout.ids)
      let chosen = list.filter { ids.contains($0.id) }
      guard chosen.allSatisfy(engine.canArrange) else {
        report(PF("组内有不可移动或调整大小的窗口。", "One or more windows cannot move or resize."))
        return false
      }
      remember(chosen)
      capture(layout.ids)
      guard history.last?.frames.count == ids.count else {
        _ = history.popLast()
        prune()
        report(PF("窗口已发生变化，请重新套用布局。", "Windows changed. Please reapply this layout."))
        return false
      }
      guard commit(layout, quiet: quiet) else { return false }
      if sceneWindow == nil { sessionIDs[name] = (saved, layout.ids) }
      return true
    } catch WorkspaceError.unavailable(let bundle, let missing) {
      let app =
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)?.deletingPathExtension()
        .lastPathComponent ?? bundle
      report(
        PF(
          "请在当前桌面再打开或恢复 \(missing) 个 \(app) 窗口。",
          "Open or restore \(missing) more \(app) window(s) on this desktop."))
    } catch WorkspaceError.tooSmall {
      report(PF("这块屏幕放不下该布局，请换一块更大的屏幕。", "This layout needs a larger display."))
    } catch {
      report(PF("无法读取布局，请重新保存。", "Cannot read this layout. Please save it again."))
    }
    return false
  }

  func deleteWorkspace(_ name: String) {
    guard workspaces.contains(name), confirmWorkspace(name, deleting: true) else { return }
    workspaceStore.delete(name)
    sessionIDs.removeValue(forKey: name)
  }
}
