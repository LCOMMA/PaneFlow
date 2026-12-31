import AppKit

@MainActor
final class DropPanel: NSPanel {
  weak var column: DropColumn?
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown {
      guard isKeyWindow, event.window === self else { return }
      column?.owner?.usedKeyboard()
      if column?.key(event) == true { return }
    }
    super.sendEvent(event)
  }

  init(_ rect: CGRect) {
    super.init(
      contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered,
      defer: false)
    isOpaque = false
    backgroundColor = .clear
    isReleasedWhenClosed = false
    hasShadow = true
    hidesOnDeactivate = false
    level = .popUpMenu
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    animationBehavior = .utilityWindow
    let effect = NSVisualEffectView(frame: CGRect(origin: .zero, size: rect.size))
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.wantsLayer = true
    effect.layer?.cornerRadius = 18
    effect.layer?.cornerCurve = .continuous
    effect.layer?.masksToBounds = true
    effect.layer?.borderWidth = 1
    effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.3).cgColor
    let look = UserDefaults.standard.integer(forKey: "look")
    effect.material =
      [.popover, .underWindowBackground, .menu, .hudWindow, .windowBackground, .windowBackground][
        min(5, max(0, look))]
    if look == 3 { appearance = NSAppearance(named: .darkAqua) }
    if look == 4 { appearance = NSAppearance(named: .aqua) }
    if look == 4 || look == 5 {
      let backing = NSView(frame: effect.bounds)
      backing.wantsLayer = true
      backing.layer?.backgroundColor =
        (look == 4
        ? NSColor(srgbRed: 0.986, green: 0.963, blue: 0.914, alpha: 1)
        : NSColor.windowBackgroundColor).cgColor
      effect.addSubview(backing)
    }
    contentView = effect
  }
}

@MainActor
private final class DropHeader: NSView {
  weak var column: DropColumn?
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    draggingUpdated(sender)
  }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard let column else { return [] }
    let op = column.owner?.operation(sender, into: column.url) ?? []
    layer?.backgroundColor =
      op.isEmpty ? nil : NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
    return op
  }
  override func draggingExited(_ sender: NSDraggingInfo?) { layer?.backgroundColor = nil }
  override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
    !draggingUpdated(sender).isEmpty
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    layer?.backgroundColor = nil
    guard let column else { return false }
    return column.owner?.accept(sender, into: column.url) ?? false
  }
}

@MainActor
final class DropColumn: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate
{
  weak var owner: DropNavigator?
  let panel: DropPanel
  let url: URL
  private let table = NSTableView()
  private let search = NSSearchField()
  private let mkdir = NSButton()
  private let status = NSTextField(labelWithString: "")
  private let input = NSTextField()
  private let scroll = NSScrollView()
  private var entries = [DropFiles.Item]()
  private var work: Task<Void, Never>?
  private var hoverRow = -2
  private var since: TimeInterval = 0
  private var inFolderCreation: Bool { !input.isHidden }
  private var recent = [String]()
  private var row: DropFiles.Item? {
    let index = table.selectedRow
    return entries.indices.contains(index) ? entries[index] : nil
  }

  init(owner: DropNavigator, url: URL, rect: CGRect) {
    self.owner = owner
    self.url = url
    self.panel = DropPanel(rect)
    super.init()
    panel.column = self
    guard let body = panel.contentView else { return }
    let w = rect.width
    let h = rect.height

    let header = DropHeader(frame: CGRect(x: 36, y: h - 42, width: w - 72, height: 34))
    header.wantsLayer = true
    header.layer?.cornerRadius = 9
    header.column = self
    header.registerForDraggedTypes([.fileURL])
    let icon = NSImageView(frame: CGRect(x: 4, y: 5, width: 24, height: 24))
    icon.image = NSWorkspace.shared.icon(forFile: url.path)
    header.addSubview(icon)
    let title = NSTextField(labelWithString: FileManager.default.displayName(atPath: url.path))
    title.font = .systemFont(ofSize: 14, weight: .semibold)
    title.lineBreakMode = .byTruncatingMiddle
    title.frame = CGRect(x: 32, y: 7, width: header.frame.width - 33, height: 21)
    header.addSubview(title)
    header.toolTip = url.path + PF(" · 拖到此处放入本文件夹", " · Drop here to place items in this folder")
    body.addSubview(header)
    for (x, name, tip, action) in [
      (CGFloat(8), "chevron.left", PF("返回上级", "Back"), #selector(back)),
      (w - 34, "xmark.circle.fill", PF("关闭", "Close"), #selector(close)),
    ] {
      let control = NSButton(frame: CGRect(x: x, y: h - 38, width: 26, height: 26))
      control.image = NSImage(systemSymbolName: name, accessibilityDescription: tip)
      control.imagePosition = .imageOnly
      control.toolTip = tip
      control.isBordered = false
      control.target = self
      control.action = action
      body.addSubview(control)
    }
    search.frame = CGRect(x: 12, y: h - 75, width: w - 24, height: 26)
    search.placeholderString = PF("搜索所有子文件夹", "Search subfolders")
    search.delegate = self
    search.sendsSearchStringImmediately = true
    body.addSubview(search)
    input.frame = search.frame
    input.placeholderString = PF("文件夹名称，按回车创建", "Folder name, return to create")
    input.bezelStyle = .roundedBezel
    input.delegate = self
    input.isHidden = true
    input.target = self
    input.action = #selector(create)
    body.addSubview(input)

    scroll.frame = CGRect(x: 8, y: 50, width: w - 16, height: h - 134)
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    table.frame = scroll.bounds
    let col = NSTableColumn(identifier: .init("folder"))
    col.width = scroll.bounds.width
    col.resizingMask = .autoresizingMask
    table.addTableColumn(col)
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    table.headerView = nil
    table.backgroundColor = .clear
    table.intercellSpacing = NSSize(width: 0, height: 1)
    table.style = .plain
    table.rowHeight = 34
    table.allowsMultipleSelection = false
    table.delegate = self
    table.dataSource = self
    table.target = self
    table.action = #selector(selected)
    table.doubleAction = #selector(enterSelected)
    table.registerForDraggedTypes([.fileURL])
    table.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: false)
    table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
    scroll.documentView = table
    body.addSubview(scroll)
    mkdir.frame = CGRect(x: 12, y: 10, width: 107, height: 30)
    mkdir.title = PF(" 新建文件夹", " New Folder")
    mkdir.font = .systemFont(ofSize: 12, weight: .medium)
    mkdir.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: nil)
    mkdir.imagePosition = .imageLeading
    mkdir.bezelStyle = .rounded
    mkdir.target = self
    mkdir.action = #selector(newFolder)
    mkdir.isHidden = !owner.enabled("dropNewFolder")
    body.addSubview(mkdir)
    status.frame = CGRect(x: 123, y: 15, width: w - 135, height: 18)
    status.font = .systemFont(ofSize: 11, weight: .medium)
    status.textColor = .secondaryLabelColor
    status.alignment = .right
    status.lineBreakMode = .byTruncatingTail
    body.addSubview(status)
    reload()
  }

  func show() {
    panel.orderFrontRegardless()
    if owner?.draggingFiles != true {
      panel.makeKey()
      panel.makeFirstResponder(table)
    }
  }

  func hide() {
    work?.cancel()
    panel.orderOut(nil)
  }

  private func reload() {
    work?.cancel()
    hoverRow = -2
    status.stringValue = PF("正在读取…", "Loading…")
    entries = []
    table.reloadData()
    let query = search.stringValue
    let folder = url
    let showFiles = owner?.draggingFiles != true
    let ext = owner?.kind ?? ""
    let preferred = owner?.recentPaths ?? []
    recent = preferred
    let match = owner?.enabled("dropMatch") == true ? ext : ""
    let scan = Task.detached(priority: .userInitiated) {
      try DropFiles.entries(
        folder, files: showFiles, query: query, recent: preferred,
        match: match, cancelled: { Task.isCancelled })
    }
    work = Task { [weak self] in
      let result = await withTaskCancellationHandler(
        operation: { await scan.result }, onCancel: { scan.cancel() })
      guard !Task.isCancelled, let self else { return }
      switch result {
      case .success(let items):
        entries = items
        table.rowHeight = query.isEmpty ? 34 : 48
        table.reloadData()
        status.stringValue =
          items.isEmpty
          ? (query.isEmpty ? PF("这里没有子项", "Empty folder") : PF("没有匹配结果", "No matches"))
          : owner?.draggingFiles == true
            ? PF("松手投放 · ⌥ 复制", "Drop · ⌥ to copy")
            : PF("\(items.count) 项 · 空格预览", "\(items.count) · Space to preview")
        if !items.isEmpty {
          table.scrollRowToVisible(0)
          if !query.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
          }
        }
      case .failure(let error):
        status.stringValue = PF("无法读取此目录", "Folder unavailable")
        status.toolTip = error.localizedDescription
      }
    }
  }

  func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

  func tableView(_ tableView: NSTableView, viewFor t: NSTableColumn?, row i: Int) -> NSView? {
    guard entries.indices.contains(i) else { return nil }
    let e = entries[i]
    let width = t?.width ?? 230
    let h = table.rowHeight
    let cell = NSTableCellView(frame: CGRect(x: 0, y: 0, width: width, height: h))
    let image = NSImageView(frame: CGRect(x: 8, y: (h - 23) / 2, width: 23, height: 23))
    image.image = NSWorkspace.shared.icon(forFile: e.url.path)
    cell.addSubview(image)
    cell.imageView = image
    let label = NSTextField(labelWithString: e.name)
    label.lineBreakMode = .byTruncatingMiddle
    label.font = .systemFont(ofSize: 13, weight: .medium)
    label.frame = CGRect(x: 38, y: h > 40 ? 22 : 7, width: width - 73, height: 20)
    cell.addSubview(label)
    cell.textField = label
    if h > 40 {
      let detail = NSTextField(
        labelWithString: e.url.deletingLastPathComponent().path.replacingOccurrences(
          of: url.path, with: "…"))
      detail.frame = CGRect(x: 38, y: 4, width: width - 73, height: 16)
      detail.lineBreakMode = .byTruncatingHead
      detail.font = .systemFont(ofSize: 10)
      detail.textColor = .secondaryLabelColor
      cell.addSubview(detail)
    }
    if e.directory {
      let last =
        recent.first.map { ($0 + "/").hasPrefix(e.url.standardizedFileURL.path + "/") } ?? false
      let indic = NSImageView(frame: CGRect(x: width - 27, y: (h - 15) / 2, width: 15, height: 15))
      indic.image = NSImage(
        systemSymbolName: last ? "clock.arrow.circlepath" : "chevron.right",
        accessibilityDescription: last ? PF("最近投放", "Recent destination") : PF("打开", "Open"))
      indic.contentTintColor = last ? .controlAccentColor : .secondaryLabelColor
      cell.addSubview(indic)
    }
    cell.toolTip = e.url.path
    return cell
  }

  func tableView(_ tableView: NSTableView, pasteboardWriterForRow i: Int) -> NSPasteboardWriting? {
    guard entries.indices.contains(i), owner?.draggingFiles == false else { return nil }
    return entries[i].url as NSURL
  }

  private func destination(_ info: NSDraggingInfo) -> URL? {
    let point = table.convert(info.draggingLocation, from: nil)
    let i = table.row(at: point)
    if !entries.indices.contains(i) { return url }
    return entries[i].directory ? entries[i].url : nil
  }

  func tableView(
    _ tableView: NSTableView, validateDrop info: NSDraggingInfo,
    proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation
  ) -> NSDragOperation {
    guard let target = destination(info) else { return [] }
    let index = table.row(at: table.convert(info.draggingLocation, from: nil))
    table.setDropRow(index, dropOperation: .on)
    return owner?.operation(info, into: target) ?? []
  }

  func tableView(
    _ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
    row: Int, dropOperation: NSTableView.DropOperation
  ) -> Bool {
    guard let target = destination(info) else { return false }
    return owner?.accept(info, into: target) ?? false
  }

  func hover(_ p: CGPoint, now: TimeInterval) {
    let local = panel.convertPoint(fromScreen: p)
    let i =
      mkdir.frame.contains(local) && !mkdir.isHidden && owner?.draggingFiles == true
      ? -3
      : scroll.frame.contains(local) ? table.row(at: table.convert(local, from: nil)) : -1
    if i != hoverRow {
      hoverRow = i
      since = now
      return
    }
    guard now - since > (owner?.delay ?? 0.5), !inFolderCreation else { return }
    since = .infinity
    if i == -3 {
      newFolder()
    } else if entries.indices.contains(i), entries[i].directory {
      table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
      owner?.enter(entries[i].url, from: self)
    }
  }

  @objc private func selected() {
    guard let item = row, item.directory else { return }
    owner?.enter(item.url, from: self)
  }
  @objc private func enterSelected() {
    let selected = row ?? entries.first
    guard let item = selected else { return }
    if item.directory {
      owner?.enter(item.url, from: self)
    } else if owner?.draggingFiles == false {
      owner?.dismiss()
      #if LOCAL_ONLY
      FileEditor.shared.open([item.url])
      #else
      NSWorkspace.shared.open(item.url)
      #endif
    }
  }
  @objc private func back() { owner?.back(from: self) }
  @objc private func close() { owner?.dismiss() }
  @objc private func newFolder() {
    guard !mkdir.isHidden else { return }
    owner?.trim(after: self)
    input.stringValue = ""
    input.isHidden = false
    search.isHidden = true
    panel.makeKey()
    panel.makeFirstResponder(input)
    status.stringValue = PF("回车创建 · Esc 取消", "Return to create · Esc to cancel")
  }
  @objc private func create() {
    guard panel.isKeyWindow, inFolderCreation else { return }
    do {
      let folder = try DropFiles.makeDirectory(input.stringValue, under: url)
      input.isHidden = true
      search.isHidden = false
      search.stringValue = ""
      reload()
      owner?.enter(folder, from: self)
    } catch {
      status.stringValue = PF("无法创建，请检查名称", "Check the folder name")
      status.toolTip = error.localizedDescription
    }
  }

  func controlTextDidChange(_ obj: Notification) {
    if obj.object as? NSSearchField === search {
      owner?.trim(after: self)
      reload()
    }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    guard panel.isKeyWindow, textView.window === panel, panel.firstResponder === textView else {
      return false
    }
    switch command {
    case #selector(NSResponder.cancelOperation(_:)):
      escape()
      return true
    case #selector(NSResponder.insertNewline(_:)):
      if inFolderCreation { create() } else { enterSelected() }
      return true
    case #selector(NSResponder.moveDown(_:)):
      move(1)
      return true
    case #selector(NSResponder.moveUp(_:)):
      move(-1)
      return true
    default: return false
    }
  }

  private func escape() {
    if inFolderCreation {
      input.isHidden = true
      search.isHidden = false
      panel.makeFirstResponder(table)
      reload()
    } else if !search.stringValue.isEmpty {
      search.stringValue = ""
      reload()
    } else {
      close()
    }
  }

  private func move(_ step: Int) {
    guard !entries.isEmpty else { return }
    let next = min(entries.count - 1, max(0, table.selectedRow + step))
    table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
    table.scrollRowToVisible(next)
  }

  fileprivate func key(_ event: NSEvent) -> Bool {
    guard panel.isKeyWindow, event.window === panel, event.type == .keyDown,
      event.modifierFlags.intersection([.command, .control]).isEmpty,
      !(panel.firstResponder is NSTextView)
    else { return false }
    let field = inFolderCreation ? input : search
    switch event.keyCode {
    case 53: escape()
    case 36, 76: if inFolderCreation { create() } else { enterSelected() }
    case 125: move(1)
    case 126: move(-1)
    case 123: back()
    case 124: enterSelected()
    case 49 where !inFolderCreation && search.stringValue.isEmpty:
      if let url = row?.url { owner?.preview(url) }
    case 51:
      if !field.stringValue.isEmpty {
        field.stringValue.removeLast()
        if !inFolderCreation { reload() }
      }
    default:
      // Let the local field editor handle input methods and composed text.
      // Never copy characters out of events from another app or window.
      guard panel.firstResponder === table, event.specialKey == nil, event.keyCode != 48,
        panel.makeFirstResponder(field), let editor = field.currentEditor(),
        panel.firstResponder === editor
      else { return false }
      editor.interpretKeyEvents([event])
    }
    return true
  }
}
