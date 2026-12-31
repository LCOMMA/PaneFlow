import AppKit
import Quartz

@MainActor
final class DropNavigator {
  private var columns: [DropColumn] = []
  private var candidate: URL?
  private var began = 0.0, outside = 0.0
  #if !LOCAL_ONLY
  private var lastDragCount = NSPasteboard(name: .drag).changeCount
  #endif
  private var source = [URL]()
  private var automatic = false
  private var ignored = false
  private var click: Any?
  private var localClick: Any?
  private var panel: DropPanel?
  private var quickLook: NSPanel?
  private var changes = [DropFiles.Change]()
  private var busy = false
  private var latestTargets = [URL]()
  private var keyboardAnchor: CGPoint?
  private var generation = 0
  private let prefs = UserDefaults.standard

  var canUndo: Bool { !busy && !changes.isEmpty }
  var draggingFiles: Bool { !source.isEmpty }
  var kind: String { source.first?.pathExtension.lowercased() ?? "" }
  var delay: TimeInterval { max(0.15, min(2, prefs.object(forKey: "dropDelay") as? Double ?? 0.5)) }
  func enabled(_ key: String) -> Bool { prefs.object(forKey: key) as? Bool ?? true }
  static func clearUnusedHistory(in defaults: UserDefaults = .standard, force: Bool = false) {
    guard force || !defaults.bool(forKey: "dropRemember") else { return }
    for key in defaults.dictionaryRepresentation().keys
    where key.hasPrefix("dropType.") || key == "dropRecent" {
      defaults.removeObject(forKey: key)
    }
  }
  var recentPaths: [String] {
    guard prefs.bool(forKey: "dropRemember") else { return [] }
    let remembered = prefs.stringArray(forKey: "dropRecent") ?? []
    guard !kind.isEmpty, let typed = prefs.string(forKey: "dropType." + kind) else {
      return remembered
    }
    return [typed] + remembered.filter { $0 != typed }
  }

  private func remember(_ folder: URL, files: [URL]) {
    guard prefs.bool(forKey: "dropRemember") else { return }
    let path = folder.standardizedFileURL.path
    let recent = (prefs.stringArray(forKey: "dropRecent") ?? []).filter { $0 != path }
    prefs.set([path] + recent.prefix(6), forKey: "dropRecent")
    for ext in Set(files.map { $0.pathExtension.lowercased() })
    where !ext.isEmpty && ext.count <= 20 {
      prefs.set(path, forKey: "dropType." + ext)
    }
  }

  private func files(_ board: NSPasteboard) -> [URL] {
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    guard let urls = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
      return []
    }
    return urls.filter(\.isFileURL)
  }

  func finderSelection(at point: CGPoint) -> [URL] {
    #if LOCAL_ONLY
    return []
    #else
    return DropFinder.selection(point)
    #endif
  }

  // Don't let a stationary pointer undo a selection made in the focused panel.
  func usedKeyboard() { keyboardAnchor = NSEvent.mouseLocation }

  func tick(at point: CGPoint, dragging: Bool, force: Bool = false) {
    let now = ProcessInfo.processInfo.systemUptime
    #if LOCAL_ONLY
    // Only explicitly opened panels participate. Never poll the drag clipboard.
    guard !columns.isEmpty, !dragging, !force else { return }
    #else
    let board = NSPasteboard(name: .drag)
    if force {
      if let url = finderSelection(at: point).first, DropFiles.folder(url) { open(url, at: point) }
      return
    }
    if !dragging {
      lastDragCount = board.changeCount
      ignored = false
      candidate = nil
      if automatic {
        // Only a registered NSDraggingDestination may make the transfer.
        // Give AppKit the remainder of the release event to dispatch it.
        let stamp = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
          if let self, self.automatic && stamp == self.generation { self.dismiss() }
        }
        return
      }
      source.removeAll()
    } else if !ignored && board.changeCount != lastDragCount {
      lastDragCount = board.changeCount
      source = files(board)
    }
    #endif
    if !columns.isEmpty {
      if let column = columns.last(where: { $0.panel.frame.contains(point) }) {
        outside = 0
        if point != keyboardAnchor {
          keyboardAnchor = nil
          column.hover(point, now: now)
        }
        return
      }
      keyboardAnchor = nil
      if automatic {
        if outside == 0 { outside = now }
        if now - outside > 1.05 { dismiss() }
      }
      return
    }
    #if !LOCAL_ONLY
    guard dragging, draggingFiles, !ignored else { return }
    guard let folder = DropFinder.under(point), DropFiles.folder(folder),
      DropFiles.canPlace(source, in: folder, copy: true)
    else {
      candidate = nil
      return
    }
    if folder != candidate {
      candidate = folder
      began = now
      return
    }
    if now - began >= delay {
      candidate = nil
      start(folder, at: point, duringDrag: true)
    }
    #endif
  }

  func open(_ folder: URL, at point: CGPoint) {
    dismiss()
    guard DropFiles.folder(folder) else { return }
    start(folder, at: point, duringDrag: false)
  }

  private func start(_ folder: URL, at point: CGPoint, duringDrag: Bool) {
    generation += 1
    outside = 0
    keyboardAnchor = nil
    automatic = duringDrag
    add(folder, beside: nil, at: point)
    // Input belongs to the key panel. A drag over our UI never authorizes
    // forwarding keystrokes from the application that started the drag.
    #if !LOCAL_ONLY
    click = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [weak self] _ in
      self?.dismiss()
    }
    #endif
    localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [weak self] event in
      if let self, !self.columns.contains(where: { $0.panel === event.window }),
        self.quickLook !== event.window
      {
        self.dismiss()
      }
      return event
    }
  }

  private func add(_ url: URL, beside parent: DropColumn?, at point: CGPoint) {
    guard
      let visible = (NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main)?
        .visibleFrame
    else { return }
    let screen = visible.insetBy(dx: 7, dy: 7)
    let width = min(304, screen.width)
    let height = min(404, screen.height)
    let pad: CGFloat = 5
    var x = point.x + 12
    var y = point.y - height + 90
    if let previous = parent?.panel.frame {
      x = previous.maxX + pad
      y = previous.minY
      let free = { [self] (left: CGFloat) in
        let proposal = CGRect(x: left, y: y, width: width, height: height)
        return screen.contains(proposal)
          && !columns.contains { $0.panel.isVisible && $0.panel.frame.intersects(proposal) }
      }
      if !free(x) {
        let left = previous.minX - width - pad
        if free(left) {
          x = left
        } else {
          // At the display edge keep the parent under the pointer.
          // Reuse the grandparent's slot; the back button can return.
          x = left >= screen.minX ? left : previous.maxX + pad
          if x + width > screen.maxX { x = previous.minX }
        }
      }
    } else if x + width > screen.maxX {
      x = point.x - width - 12
    }
    x = max(screen.minX, min(screen.maxX - width, x))
    y = max(screen.minY, min(screen.maxY - height, y))
    let rect = CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    for c in columns where c.panel.frame.intersects(rect) { c.panel.orderOut(nil) }
    let item = DropColumn(owner: self, url: url, rect: rect)
    columns.append(item)
    item.show()
  }

  func enter(_ url: URL, from parent: DropColumn) {
    guard let index = columns.firstIndex(where: { $0 === parent }), DropFiles.folder(url) else {
      return
    }
    if index + 1 < columns.count, columns[index + 1].url == url {
      if !draggingFiles { columns[index + 1].panel.makeKey() }
      return
    }
    trim(after: parent)
    let r = parent.panel.frame
    add(url, beside: parent, at: CGPoint(x: r.midX, y: r.midY))
  }

  func trim(after column: DropColumn) {
    guard let index = columns.firstIndex(where: { $0 === column }) else { return }
    for old in columns.dropFirst(index + 1) { old.hide() }
    columns.removeSubrange((index + 1)..<columns.count)
  }

  func back(from column: DropColumn) {
    guard let index = columns.firstIndex(where: { $0 === column }) else { return }
    if index > 0 {
      let parent = columns[index - 1]
      trim(after: parent)
      parent.show()
      if index > 1, !columns[index - 2].panel.frame.intersects(parent.panel.frame) {
        columns[index - 2].panel.orderFrontRegardless()
      }
    } else {
      #if LOCAL_ONLY
      // The picker authorized this subtree, not the parent of the first column.
      dismiss()
      #else
      let r = column.panel.frame
      let directory = column.url.deletingLastPathComponent()
      guard directory.path != column.url.path else { return }
      columns.forEach { $0.hide() }
      columns.removeAll()
      add(directory, beside: nil, at: CGPoint(x: r.minX - 12, y: r.maxY - 90))
      #endif
    }
  }

  func preview(_ url: URL) {
    if let current = quickLook {
      current.orderOut(nil)
      quickLook = nil
      return
    }
    guard let screen = columns.last?.panel.screen?.visibleFrame else { return }
    let size = CGSize(width: min(650, screen.width - 48), height: min(520, screen.height - 48))
    let rect = CGRect(
      x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
      width: size.width, height: size.height)
    let window = NSPanel(
      contentRect: rect, styleMask: [.nonactivatingPanel, .titled, .closable, .resizable],
      backing: .buffered, defer: false)
    window.title = url.lastPathComponent
    window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
    window.isReleasedWhenClosed = false
    guard let view = QLPreviewView(frame: CGRect(origin: .zero, size: size), style: .normal) else {
      return
    }
    view.previewItem = url as NSURL
    window.contentView = view
    window.orderFrontRegardless()
    quickLook = window
  }

  func dismiss() {
    generation += 1
    if automatic { ignored = true }
    automatic = false
    candidate = nil
    source = []
    quickLook?.orderOut(nil)
    quickLook = nil
    for monitor in [click, localClick].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
    keyboardAnchor = nil
    click = nil
    localClick = nil
    columns.forEach { $0.hide() }
    columns.removeAll()
  }

  func operation(_ info: NSDraggingInfo, into folder: URL) -> NSDragOperation {
    guard !busy else { return [] }
    let urls = files(info.draggingPasteboard)
    let allowed = info.draggingSourceOperationMask
    #if LOCAL_ONLY
    // A manual drop into the sandboxed browser may only create a copy.
    guard allowed.contains(.copy) else { return [] }
    let preferCopy = true
    #else
    // Respect the drag source's operation mask and the current local drag event.
    let preferCopy = NSApp.currentEvent?.modifierFlags.contains(.option) == true || !allowed.contains(.move)
    #endif
    let copy = preferCopy && allowed.contains(.copy)
    guard copy || allowed.contains(.move), DropFiles.canPlace(urls, in: folder, copy: copy) else {
      return []
    }
    return copy ? .copy : .move
  }

  func accept(_ info: NSDraggingInfo, into folder: URL) -> Bool {
    let op = operation(info, into: folder)
    guard !op.isEmpty else { return false }
    let urls = files(info.draggingPasteboard)
    let copy = op == .copy
    busy = true
    dismiss()
    let transfer = Task.detached(priority: .userInitiated) {
      DropFiles.transfer(urls, to: folder, copy: copy)
    }
    Task {
      let result = await transfer.value
      busy = false
      if !result.completed.isEmpty {
        changes = result.completed
        latestTargets = changes.map(\.destination)
        remember(folder, files: latestTargets)
      }
      let action = copy ? PF("已复制", "Copied") : PF("已移动", "Moved")
      let summary = action + " \(result.completed.count) → " + folder.lastPathComponent
      showNote(result.errors.first ?? summary, undo: !result.completed.isEmpty)
    }
    return true
  }

  @objc func undoLast() {
    guard canUndo else { return }
    busy = true
    let batch = changes
    let folders = batch.filter(DropFiles.needsConfirmation)
    if !folders.isEmpty {
      let dialog = NSAlert()
      dialog.alertStyle = .warning
      dialog.messageText = PF(
        "撤销整批投放并把文件夹副本移到废纸篓？", "Undo this batch and move copied folders to Trash?")
      dialog.informativeText =
        PF("子文件可能已被编辑。请先确认这些目录：", "Files inside may have changed. Check these folders:") + "\n"
        + folders.prefix(5).map { $0.destination.path }.joined(separator: "\n")
        + (folders.count > 5 ? "\n… (\(folders.count))" : "")
      dialog.addButton(withTitle: PF("取消", "Cancel"))
      dialog.addButton(withTitle: PF("撤销投放", "Undo drop"))
      guard dialog.runModal() == .alertSecondButtonReturn else {
        busy = false
        return
      }
    }
    let transfer = Task.detached(priority: .userInitiated) {
      DropFiles.undo(batch, confirmedFolders: !folders.isEmpty)
    }
    Task {
      let result = await transfer.value
      busy = false
      changes = batch.filter { previous in
        !result.completed.contains { $0.destination == previous.destination }
      }
      showNote(result.errors.first ?? PF("已撤销上一次投放", "Last transfer undone"), undo: false)
    }
  }

  @objc private func reveal() {
    NSWorkspace.shared.activateFileViewerSelecting(latestTargets)
    panel?.orderOut(nil)
  }

  private func showNote(_ text: String, undo: Bool) {
    panel?.orderOut(nil)
    guard
      let v =
        (NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main)?.visibleFrame
    else { return }
    let w = min(430, v.width - 24)
    let p = DropPanel(CGRect(x: v.midX - w / 2, y: v.minY + 25, width: w, height: 64))
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: 13, weight: .medium)
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 2
    label.toolTip = text
    label.frame = CGRect(x: 16, y: 12, width: w - (undo ? 196 : 32), height: 39)
    p.contentView?.addSubview(label)
    if undo {
      for (x, width, title, action) in [
        (w - 178, CGFloat(72), PF("撤销", "Undo"), #selector(undoLast)),
        (w - 106, CGFloat(96), PF("访达显示", "Reveal"), #selector(reveal)),
      ] {
        let button = NSButton(title: title, target: self, action: action)
        button.frame = CGRect(x: x, y: 16, width: width, height: 32)
        p.contentView?.addSubview(button)
      }
    }
    p.orderFrontRegardless()
    panel = p
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self, weak p] in
      if self?.panel === p {
        self?.panel?.orderOut(nil)
        self?.panel = nil
      }
    }
  }
}
