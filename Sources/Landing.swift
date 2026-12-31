import AppKit
import CoreServices
import Quartz
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct LandingFile: Hashable, Identifiable {
  let url: URL
  let date: Date
  let size: Int
  var id: URL { url }
  var version: String { url.path + "#" + String(date.timeIntervalSince1970) + "#" + String(size) }
}
/// A failed listing is not an empty directory. After a gap, err on the side
/// of leaving files in place. Newly arriving files must have a stable version
/// over two polls before a copy (or explicit opt-in move) is attempted.
struct ShelfBaseline {
  private var existing: Set<URL>?
  private var previous = Set<String>()
  mutating func changes(_ files: [LandingFile]?) -> [LandingFile] {
    guard let files else {
      existing = nil
      previous.removeAll()
      return []
    }
    let live = Set(files.map(\.url))
    guard var known = existing else {
      existing = live
      return []
    }
    known.formIntersection(live)
    let new = files.filter { !known.contains($0.url) }
    let ready = new.filter { previous.contains($0.version) }
    previous = Set(new.map(\.version))
    existing = known
    return ready
  }
  mutating func acknowledge(_ url: URL) { existing?.insert(url) }
}

enum LandingLibrary {
  static var folder: URL {
    #if LOCAL_ONLY
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("PaneFlow/Shelf", isDirectory: true)
    #else
    return FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("PaneFlow", isDirectory: true)
    #endif
  }
  static func prepare(_ directory: URL) throws {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  }
  static func owns(_ file: URL, in root: URL = folder) -> Bool {
    file.isFileURL && file.standardizedFileURL.deletingLastPathComponent().path == root.standardizedFileURL.path
      && (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
  }
  static func files(_ folder: URL) -> [LandingFile] { listing(folder) ?? [] }
  static func listing(_ folder: URL) -> [LandingFile]? {
    let keys: Set<URLResourceKey> = [
      .isRegularFileKey, .contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey,
    ]
    guard
      let urls = try? FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: Array(keys),
        options: [.skipsHiddenFiles, .skipsPackageDescendants])
    else { return nil }
    return urls.compactMap { url in
      guard let data = try? url.resourceValues(forKeys: keys), data.isRegularFile == true,
        data.isSymbolicLink != true,
        let date = data.contentModificationDate, let size = data.fileSize, size > 0
      else { return nil }
      return LandingFile(url: url, date: date, size: size)
    }
  }
  #if !LOCAL_ONLY
  static func eligible(_ file: LandingFile, air: Bool) -> Bool {
    if air {
      let data = file.url.withUnsafeFileSystemRepresentation { path -> Data? in
        guard let path else { return nil }
        var buf = [UInt8](repeating: 0, count: 2048)
        let n = getxattr(path, "com.apple.quarantine", &buf, 2048, 0, 0)
        return n > 0 ? Data(buf.prefix(n)) : nil
      }
      guard let data, let value = String(data: data, encoding: .utf8) else { return false }
      return value.split(separator: ";", omittingEmptySubsequences: false).dropFirst(2).first?
        .lowercased() == "airdrop"
    }
    if let item = MDItemCreateWithURL(nil, file.url as CFURL),
      MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) as? Bool == true
    {
      return true
    }
    return file.url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      return getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
    }
  }
  #endif
  @discardableResult static func collect(_ url: URL, move: Bool, into root: URL = folder) throws
    -> URL
  {
    let fm = FileManager.default
    #if LOCAL_ONLY
    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isAliasFileKey, .isSymbolicLinkKey])
    guard info.isRegularFile == true, info.isAliasFile != true, info.isSymbolicLink != true else {
      throw EditFailure(PF("请直接选择普通文件。", "Choose regular files directly."))
    }
    #endif
    try prepare(root)
    if url.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path {
      return url
    }
    var candidate = root.appendingPathComponent(url.lastPathComponent)
    var n = 2
    while fm.fileExists(atPath: candidate.path) {
      candidate = root.appendingPathComponent(
        url.deletingPathExtension().lastPathComponent + " \(n)")
      if !url.pathExtension.isEmpty { candidate.appendPathExtension(url.pathExtension) }
      n += 1
    }
    if move {
      try fm.moveItem(at: url, to: candidate)
    } else {
      try fm.copyItem(at: url, to: candidate)
    }
    return candidate
  }
  static func saveClipboardImage(_ source: Data, into directory: URL = folder) throws -> URL {
    guard let image = NSBitmapImageRep(data: source),
      let bytes = image.representation(using: .png, properties: [:])
    else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let name = PF("剪贴板", "Clipboard") + "-" + String(UUID().uuidString.prefix(10)) + ".png"
    try prepare(directory)
    let url = directory.appendingPathComponent(name)
    try bytes.write(to: url, options: .withoutOverwriting)
    return url
  }
  static func words(_ file: LandingFile) -> String {
    guard UTType(filenameExtension: file.url.pathExtension)?.conforms(to: .image) == true,
      let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceThumbnailMaxPixelSize: 2200,
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    else { return "" }
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.recognitionLevel = .accurate
    try? VNImageRequestHandler(cgImage: image).perform([request])
    return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
      ?? ""
  }
}

@MainActor private final class LandingPanel: NSPanel {
  weak var shelf: Landing?
  override var canBecomeKey: Bool { true }
  override func sendEvent(_ e: NSEvent) {
    if e.type == .keyDown, let shelf {
      guard isKeyWindow, e.window === self else { return }
      let hasText = firstResponder is NSTextView
      let cmd = e.modifierFlags.contains(.command)
      switch e.keyCode {
      case 53:
        shelf.dismiss()
        return
      case 49 where !hasText:
        shelf.preview()
        return
      case 36:
        shelf.openSelected()
        return
      case 51 where cmd && !hasText:
        shelf.trash()
        return
      case 8 where cmd && !hasText:
        shelf.copy()
        return
      case 123, 124, 125, 126:
        if !hasText || e.keyCode >= 125 {
          shelf.move(([123: -1, 124: 1, 125: 2, 126: -2] as [UInt16: Int])[e.keyCode] ?? 1)
          makeFirstResponder(nil)
          return
        }
      default: break
      }
    }
    super.sendEvent(e)
  }
}

@MainActor final class Landing: ObservableObject {
  @Published var items: [LandingFile] = []
  @Published var query = "" { didSet { if query != oldValue { selection.removeAll() } } }
  @Published var selection = Set<URL>()
  @Published var pins = Set(UserDefaults.standard.stringArray(forKey: "savedFiles") ?? [])
  @Published var note = ""
  @Published var words = [String: String]()
  private var loading = false
  private var lastScan = 0.0
  private var entered = 0.0, away = 0.0
  private var locked = false, wasThere = false
  private var panel: LandingPanel?
  private var quick: NSWindow?
  private var monitor: Task<Void, Never>?
  private var worker: Task<Void, Never>?
  private var generation = 0
  private var previewTask: Task<Void, Never>?
  private var anchor: URL?
  private var defaults: UserDefaults { .standard }
  private var left: Bool { !defaults.bool(forKey: "edgeRight") }
  var selected: [URL] { visible.filter { selection.contains($0.url) }.map(\.url) }
  var visible: [LandingFile] {
    let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return items.filter {
      key.isEmpty || $0.url.lastPathComponent.localizedCaseInsensitiveContains(key)
        || words[$0.version]?.localizedCaseInsensitiveContains(key) == true
    }.sorted {
      let p = pins.contains($0.url.path)
      let q = pins.contains($1.url.path)
      return p == q ? $0.date > $1.date : p
    }
  }
  func revealFolder() {
    do {
      try LandingLibrary.prepare(LandingLibrary.folder)
      NSWorkspace.shared.open(LandingLibrary.folder)
    } catch { note = error.localizedDescription }
  }
  func importFiles() {
    let p = NSOpenPanel()
    p.allowsMultipleSelection = true
    p.canChooseDirectories = false
    p.prompt = PF("复制到侧边架", "Copy to shelf")
    guard p.runModal() == .OK else { return }
    let urls = p.urls
    Task {
      let err = await Task.detached(priority: .userInitiated) { () -> String in
        var failed = ""
        for u in urls {
          do { try LandingLibrary.collect(u, move: false) } catch {
            failed = error.localizedDescription
          }
        }
        return failed
      }.value
      self.note = err
      self.scan()
      self.show()
    }
  }
  func setWatch(paused: Bool) {
    #if !LOCAL_ONLY
    let p = NSOpenPanel()
    p.canChooseDirectories = true
    p.canChooseFiles = false
    if p.runModal() == .OK, let u = p.url {
      defaults.set(u.path, forKey: "extraPath")
      restart(paused)
    }
    #endif
  }
  func restart(_ paused: Bool) {
    generation += 1
    monitor?.cancel()
    monitor = nil
    worker?.cancel()
    worker = nil
    words.removeAll()
    #if LOCAL_ONLY
    items.removeAll { !LandingLibrary.owns($0.url) }
    #else
    let extra = defaults.string(forKey: "extraPath") ?? ""
    items.removeAll { file in
      let parent = file.url.deletingLastPathComponent().path
      return parent != LandingLibrary.folder.path && parent != extra
    }
    #endif
    selection.formIntersection(items.map(\.url))
    #if LOCAL_ONLY
    if paused { dismiss() }
    #else
    if paused || !defaults.bool(forKey: "edgeOn") {
      dismiss()
      return
    }
    let d = defaults
    let move = d.bool(forKey: "edgeMove")
    var watch = [URL: Set<Bool>]()
    let fm = FileManager.default
    if d.bool(forKey: "edgeShots") {
      let path =
        UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
        ?? "~/Desktop"
      let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
      watch[url.standardizedFileURL, default: []].insert(false)
    }
    if d.bool(forKey: "edgeAir") {
      watch[
        fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0].standardizedFileURL, default: []
      ].insert(true)
    }
    let sources = watch.filter {
      $0.key.standardizedFileURL.path != LandingLibrary.folder.standardizedFileURL.path
    }
    if !sources.isEmpty {
      monitor = Task.detached(priority: .utility) { [weak self] in
        var baselines = [URL: ShelfBaseline]()
        while !Task.isCancelled {
          for (root, kinds) in sources {
            guard !Task.isCancelled else { return }
            let candidates = baselines[root, default: ShelfBaseline()].changes(
              LandingLibrary.listing(root))
            for f in candidates {
              guard kinds.contains(where: { LandingLibrary.eligible(f, air: $0) }),
                !Task.isCancelled
              else { continue }
              do {
                let u = try LandingLibrary.collect(f.url, move: move)
                if !Task.isCancelled { await self?.arrived(u) }
              } catch { if !Task.isCancelled { await self?.failure(error.localizedDescription) } }
              baselines[root]?.acknowledge(f.url)
            }
          }
          try? await Task.sleep(for: .seconds(2))
        }
      }
    }
    #endif
    if panel?.isVisible == true { scan() }
  }
  private func failure(_ msg: String) { note = msg }
  private func arrived(_ u: URL) {
    scan()
    if defaults.bool(forKey: "edgePeek"), panel?.isVisible != true {
      show(peek: true)
    }
  }
  private func scan() {
    guard !loading else { return }
    loading = true
    #if !LOCAL_ONLY
    let extra = defaults.string(forKey: "extraPath") ?? ""
    #endif
    let ticket = generation
    Task {
      let files = await Task.detached(priority: .utility) { () -> [LandingFile] in
        #if LOCAL_ONLY
        let list = LandingLibrary.files(LandingLibrary.folder)
        #else
        var list = LandingLibrary.files(LandingLibrary.folder)
        if !extra.isEmpty && extra != LandingLibrary.folder.path {
          list += LandingLibrary.files(URL(fileURLWithPath: extra)).filter { f in
            guard let type = UTType(filenameExtension: f.url.pathExtension) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .movie)
          }
        }
        #endif
        var used = Set<URL>()
        return list.filter { used.insert($0.url.standardizedFileURL).inserted }.sorted {
          $0.date > $1.date
        }
      }.value
      loading = false
      if generation != ticket {
        if panel?.isVisible == true { scan() }
        return
      }
      if files != items {
        items = files
        let alive = Set(files.map(\.version))
        words = words.filter { alive.contains($0.key) }
      }
      guard defaults.bool(forKey: "edgeOCR"), worker == nil else { return }
      let pending = items.filter { words[$0.version] == nil }
      if pending.isEmpty { return }
      worker = Task { [weak self = self] in
        for f in pending {
          if Task.isCancelled { return }
          let value = await Task.detached(priority: .background) { LandingLibrary.words(f) }.value
          if Task.isCancelled { return }
          self?.words[f.version] = value
        }
        self?.worker = nil
      }
    }
  }
  func tick(_ point: CGPoint, force: Bool = false) -> Bool {
    #if LOCAL_ONLY
    return false
    #else
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
      return false
    }
    let now = ProcessInfo.processInfo.systemUptime
    let hot = left ? point.x <= screen.frame.minX + 3 : point.x >= screen.frame.maxX - 3
    let matches =
      hot && screen.visibleFrame.contains(CGPoint(x: screen.visibleFrame.midX, y: point.y))
      && (force || !TrayShelf.dockIsOn(left ? 1 : 2))
      && (!defaults.bool(forKey: "trayOn")
        || UserDefaults.standard.integer(forKey: "trayEdge") != (left ? 1 : 2)
        || point.y > screen.frame.midY)
    if panel?.isVisible == true {
      if now - lastScan > 3 {
        lastScan = now
        scan()
      }
      if panel!.frame.insetBy(dx: -18, dy: -18).contains(point) || matches
        || NSEvent.pressedMouseButtons != 0
      {
        away = 0
      } else if away == 0 {
        away = now
      } else if !locked && now - away > 0.65 {
        dismiss()
      }
    }
    if !matches {
      entered = 0
      wasThere = false
      return false
    }
    if entered == 0 { entered = now }
    if force
      || (!wasThere && now - entered > defaults.double(forKey: "edgeDelay")
        && NSEvent.pressedMouseButtons == 0)
    {
      wasThere = true
      if panel?.isVisible != true || force { show(locked: force) }
    }
    return true
    #endif
  }
  func show(locked: Bool = true, peek: Bool = false) {
    guard
      let scr = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main
    else { return }
    previewTask?.cancel()
    self.locked = locked && !peek
    away = 0
    scan()
    let s = scr.visibleFrame
    let w = min(s.width - 12, 364)
    let h = min(s.height - 20, peek ? 274 : 658)
    let rect = CGRect(x: left ? s.minX + 7 : s.maxX - w - 7, y: s.midY - h / 2, width: w, height: h)
    let p =
      panel
      ?? LandingPanel(
        contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered,
        defer: false)
    p.shelf = self
    p.level = .popUpMenu
    p.isOpaque = false
    p.isFloatingPanel = true
    p.backgroundColor = .clear
    p.hasShadow = true
    p.hidesOnDeactivate = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    let host = NSHostingView(
      rootView: LandingView(model: self).frame(width: w, height: h).environment(
        \.locale, Locale(identifier: PF("zh-Hans", "en"))))
    p.contentView = host
    p.setFrame(rect, display: true)
    p.alphaValue = 0
    p.setFrameOrigin(CGPoint(x: rect.minX + (left ? -26 : 26), y: rect.minY))
    panel = p
    if peek { p.orderFrontRegardless() } else { p.makeKeyAndOrderFront(nil) }
    NSAnimationContext.runAnimationGroup { c in
      c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
      p.animator().setFrame(rect, display: true)
      p.animator().alphaValue = 1
    }
    if peek {
      previewTask = Task {
        try? await Task.sleep(for: .seconds(3))
        if !Task.isCancelled && !p.frame.contains(NSEvent.mouseLocation) { self.dismiss() }
      }
    }
  }
  func dismiss() {
    panel?.orderOut(nil)
    panel?.contentView = nil
    query = ""
    selection.removeAll()
    anchor = nil
    locked = false
  }
  func choose(_ u: URL) {
    let mods = NSApp.currentEvent?.window === panel ? NSApp.currentEvent?.modifierFlags ?? [] : []
    if mods.contains(.shift), let anchor, let a = visible.firstIndex(where: { $0.id == anchor }),
      let b = visible.firstIndex(where: { $0.id == u })
    {
      selection = Set(visible[min(a, b)...max(a, b)].map(\.url))
      return
    }
    anchor = u
    if mods.contains(.command) {
      if !selection.insert(u).inserted { selection.remove(u) }
    } else {
      selection = [u]
    }
  }
  func move(_ by: Int) {
    let list = visible
    guard !list.isEmpty else { return }
    let idx = anchor.flatMap { url in list.firstIndex { $0.url == url } } ?? -by
    anchor = list[max(0, min(list.count - 1, idx + by))].url
    selection = [anchor!]
  }
  func edit() {
    let urls = selected
    if !urls.isEmpty {
      dismiss()
      FileEditor.shared.open(urls)
    }
  }
  func openSelected() {
    if let u = selected.first {
      #if LOCAL_ONLY
      dismiss()
      FileEditor.shared.open([u])
      #else
      NSWorkspace.shared.open(u)
      dismiss()
      #endif
    }
  }
  func copy() {
    guard !selected.isEmpty else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects(selected as [NSURL])
  }
  func pin(_ url: URL) {
    if !pins.insert(url.path).inserted { pins.remove(url.path) }
    defaults.set(Array(pins), forKey: "savedFiles")
  }
  func preview() {
    guard let u = selected.first else { return }
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 680, height: 480),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.title = u.lastPathComponent
    let q = QLPreviewView(frame: w.contentView!.bounds, style: .normal)
    q?.previewItem = u as NSURL
    w.contentView = q
    w.level = .popUpMenu
    w.center()
    quick = w
    w.makeKeyAndOrderFront(nil)
  }
  func trash() {
    let list = selected
    guard !list.isEmpty else { return }
    guard list.allSatisfy({ LandingLibrary.owns($0) }) else {
      note = PF("额外文件夹中的原件请在访达中管理。", "Manage original files in the extra folder in Finder.")
      return
    }
    let a = NSAlert()
    a.messageText = PF("将 \(list.count) 个文件移到废纸篓？", "Move \(list.count) files to Trash?")
    a.informativeText = list.prefix(4).map(\.path).joined(separator: "\n")
    a.addButton(withTitle: PF("取消", "Cancel"))
    a.addButton(withTitle: PF("移到废纸篓", "Move to Trash"))
    guard a.runModal() == .alertSecondButtonReturn else { return }
    for u in list {
      do { try FileManager.default.trashItem(at: u, resultingItemURL: nil) } catch {
        note = error.localizedDescription
      }
    }
    selection.removeAll()
    scan()
  }
}

private struct LandingTile: View {
  @ObservedObject var shelf: Landing
  let file: LandingFile
  @State private var thumb: NSImage?
  var body: some View {
    let url = file.url
    VStack(alignment: .leading, spacing: 5) {
      ZStack {
        RoundedRectangle(cornerRadius: 11).fill(Color.primary.opacity(0.055))
        Image(nsImage: thumb ?? NSWorkspace.shared.icon(forFile: url.path)).resizable().aspectRatio(
          contentMode: .fit
        ).padding(3)
      }.frame(height: 90).clipShape(RoundedRectangle(cornerRadius: 11))
      Text(url.lastPathComponent).font(.caption).lineLimit(1).truncationMode(.middle)
    }.padding(5).background(
      RoundedRectangle(cornerRadius: 14).fill(
        shelf.selection.contains(url) ? Color.accentColor.opacity(0.25) : Color.clear)
    )
    .contentShape(Rectangle())
    .onTapGesture(count: 2) {
      shelf.selection = [url]
      shelf.openSelected()
    }
    .onTapGesture { shelf.choose(url) }
    .contextMenu {
      Button(PF("打开", "Open")) {
        shelf.selection = [url]
        shelf.openSelected()
      }
      Button(PF("快速查看", "Quick Look")) {
        shelf.selection = [url]
        shelf.preview()
      }
      Button(PF("编辑…", "Edit…")) {
        if !shelf.selection.contains(url) { shelf.selection = [url] }
        shelf.edit()
      }
      Button(PF("复制", "Copy")) {
        if !shelf.selection.contains(url) { shelf.selection = [url] }
        shelf.copy()
      }
      Button(shelf.pins.contains(url.path) ? PF("取消置顶", "Unpin") : PF("置顶", "Pin")) {
        shelf.pin(url)
      }
      Button(PF("在访达中显示", "Show in Finder")) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
      }
      if LandingLibrary.owns(url) {
        Divider()
        Button(PF("移到废纸篓…", "Move to Trash…"), role: .destructive) {
          shelf.selection = [url]
          shelf.trash()
        }
      }
    }
    .onDrag { NSItemProvider(object: url as NSURL) }
    .task(id: file.version) {
      let request = QLThumbnailGenerator.Request(
        fileAt: url, size: CGSize(width: 155, height: 90), scale: 2, representationTypes: .all)
      if let value = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
      {
        thumb = value.nsImage
      }
    }
  }
}

struct LandingView: View {
  @ObservedObject var model: Landing
  @AppStorage("look") var look = 0
  private var importHint: String {
    #if LOCAL_ONLY
    return PF("点右上角 + 将副本导入本地侧边架。", "Use + to copy files to your local shelf.")
    #else
    return PF("点右上角 + 导入，或在设置中打开自动收集。", "Import with + or enable collection in Settings.")
    #endif
  }
  private var sections: [(String, [LandingFile])] {
    let all = model.visible
    var result = [(String, [LandingFile])]()
    for file in all {
      let name =
        model.pins.contains(file.url.path)
        ? PF("置顶", "Pinned")
        : Calendar.current.isDateInToday(file.date)
          ? PF("今天", "Today")
          : Calendar.current.isDateInYesterday(file.date)
            ? PF("昨天", "Yesterday") : file.date.formatted(.iso8601.year().month().day())
      if result.last?.0 != name { result.append((name, [])) }
      result[result.count - 1].1.append(file)
    }
    return result
  }
  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Image(systemName: "square.stack.3d.up.fill").foregroundStyle(.tint)
        Text(PF("侧边架", "Shelf")).font(
          .system(size: 19, weight: .semibold, design: look == 4 ? .serif : .rounded))
        Spacer()
        Button {
          model.importFiles()
        } label: {
          Image(systemName: "plus")
        }.help(PF("导入副本", "Import copies"))
        Button {
          model.revealFolder()
        } label: {
          Image(systemName: "folder")
        }.help(PF("打开文件夹", "Open folder"))
        Button {
          model.dismiss()
        } label: {
          Image(systemName: "xmark.circle.fill")
        }.help(PF("关闭", "Close"))
      }.buttonStyle(.plain)
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(PF("搜索文件名或图片中的文字", "Search files or text in images"), text: $model.query)
          .textFieldStyle(.plain)
      }.padding(9).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
      if !model.note.isEmpty { Text(model.note).font(.caption).foregroundStyle(.orange) }
      if model.visible.isEmpty {
        Spacer()
        ContentUnavailableView(
          model.query.isEmpty ? PF("还没有文件", "No files yet") : PF("没有找到", "No matches"),
          systemImage: "photo.on.rectangle.angled",
          description: Text(importHint))
        Spacer()
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
              ForEach(sections, id: \.0) { group in
                Text(group.0).font(.headline).foregroundStyle(.secondary).padding(.leading, 6)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                  ForEach(group.1) { f in LandingTile(shelf: model, file: f).id(f.id) }
                }
              }
            }
          }.onChange(of: model.selection) { _, v in
            if v.count == 1, let u = v.first { proxy.scrollTo(u) }
          }
        }
        HStack {
          Text("\(model.visible.count) " + PF("项", "items")).font(.caption).foregroundStyle(
            .secondary)
          Spacer()
          Button(PF("复制", "Copy")) { model.copy() }.disabled(model.selected.isEmpty)
          Button(PF("编辑…", "Edit…")) { model.edit() }.disabled(model.selected.isEmpty).buttonStyle(
            .borderedProminent)
        }
      }
    }.padding(16).background {
      if look == 5 {
        Color(nsColor: .windowBackgroundColor)
      } else if look == 4 {
        Color(red: 0.98, green: 0.95, blue: 0.86)
      } else {
        Rectangle().fill(
          look == 1 ? .ultraThinMaterial : look == 2 ? .thickMaterial : .regularMaterial)
      }
    }.clipShape(RoundedRectangle(cornerRadius: 24))
      .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.36), lineWidth: 1))
      .preferredColorScheme(look == 3 ? .dark : look == 4 ? .light : nil)
  }
}
extension Landing {
  func shortcuts(_ p: CGPoint) -> Bool {
    guard let panel, panel.isVisible, panel.frame.contains(p), !selected.isEmpty else {
      return false
    }
    edit()
    return true
  }
}
