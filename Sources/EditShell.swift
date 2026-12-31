import AVKit
import PDFKit
import SwiftUI

private final class EditPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
  func fit(_ size: CGSize) {
    guard size.width > 0, size.height > 0 else { return }
    let screen = (screen ?? NSScreen.main)?.visibleFrame.insetBy(dx: 8, dy: 8) ?? frame
    var r = CGRect(
      x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
    r.origin.x = max(screen.minX, min(r.minX, screen.maxX - r.width))
    r.origin.y = max(screen.minY, min(r.minY, screen.maxY - r.height))
    if !frame.equalTo(r.integral) { setFrame(r.integral, display: true) }
  }
}
@MainActor final class FileEditor {
  static let shared = FileEditor()
  private var panel: EditPanel?
  private var session: EditSession?
  func forgetSignature() {
    EditSignature.shared.forget()
    if session?.op == .sign { session?.clearSignature() }
  }
  func open(_ urls: [URL]) {
    let files = urls.filter { url in
      guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return false }
      #if LOCAL_ONLY
      guard let resource = try? url.resourceValues(forKeys: [
        .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey,
      ]) else { return false }
      return resource.isRegularFile == true && resource.isSymbolicLink != true
        && resource.isAliasFile != true
      #else
      return true
      #endif
    }
    #if LOCAL_ONLY
    guard files.count == urls.count else {
      let warning = NSAlert()
      warning.messageText = PF("请选择普通文件。", "Select regular files only.")
      warning.informativeText = PF(
        "请直接选择原文件，避免使用替身、链接或文件夹。",
        "Choose the files directly, without aliases, symbolic links or folders.")
      warning.runModal()
      return
    }
    #endif
    guard !files.isEmpty else {
      NSSound.beep()
      return
    }
    if session?.busy == true {
      panel?.makeKeyAndOrderFront(nil)
      return
    }
    session?.finishEditing()
    panel?.close()
    let mouse = NSEvent.mouseLocation
    let area =
      (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame.insetBy(
        dx: 10, dy: 10) ?? CGRect(x: 0, y: 0, width: 800, height: 600)
    let model = EditSession(files)
    let origin = CGPoint(
      x: mouse.x + 368 < area.maxX ? mouse.x + 18 : mouse.x - 370, y: mouse.y - 285)
    let p = EditPanel(
      contentRect: CGRect(origin: origin, size: CGSize(width: 352, height: 308)),
      styleMask: [.borderless], backing: .buffered, defer: false)
    p.isReleasedWhenClosed = false
    p.level = .floating
    p.isFloatingPanel = true
    p.hidesOnDeactivate = false
    p.backgroundColor = .clear
    p.isOpaque = false
    p.hasShadow = true
    p.isMovableByWindowBackground = true
    p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
    p.animationBehavior = .utilityWindow
    model.dismiss = { [weak self, weak p] in
      guard let self, let p, p === self.panel else { return }
      self.session?.finishEditing()
      self.session = nil
      p.close()
      p.contentView = nil
      self.panel = nil
    }
    model.layout = { [weak p] size in DispatchQueue.main.async { p?.fit(size) } }
    let host = NSHostingView(
      rootView: EditShell(model: model, maxHeight: area.height).environment(
        \.locale, Locale(identifier: PF("zh-Hans", "en"))))
    host.sizingOptions = [.intrinsicContentSize]
    panel = p
    session = model
    p.contentView = host
    p.fit(host.fittingSize)
    NSApp.activate(ignoringOtherApps: true)
    p.makeKeyAndOrderFront(nil)
  }
}

@MainActor final class EditSession: ObservableObject {
  @Published var files: [URL]
  let kind: EditKind
  var source: URL { files[0] }
  var key: String { "editor.last." + kind.rawValue + (files.count > 1 ? ".multi" : "") }
  var operations: [EditOp] {
    var choices = kind.operations(files)
    if let raw = UserDefaults.standard.string(forKey: key), let last = EditOp(rawValue: raw),
      let i = choices.firstIndex(of: last)
    {
      choices.remove(at: i)
      choices.insert(last, at: 0)
    }
    if !query.isEmpty {
      return choices.filter {
        $0.title.localizedCaseInsensitiveContains(query)
          || $0.rawValue.localizedCaseInsensitiveContains(query)
          || String(describing: $0).localizedCaseInsensitiveContains(query)
      }
    }
    return more ? choices : Array(choices.prefix(5))
  }
  @Published var query = ""
  @Published var highlight = 0
  @Published var more = false
  @Published var op: EditOp?
  @Published var config = EditConfig()
  @Published var result: EditDone?
  @Published var error: String?
  @Published var busy = false
  @Published var preparing = false
  @Published var preview: NSImage?
  @Published var thumbnails = [NSImage]()
  @Published var player: AVPlayer?
  @Published var duration = 0.0
  @Published var pages = 0
  @Published var keepSign = false
  @Published var estimate: String?
  private var exporting: Task<EditDone, Error>?
  private var preparingTask: Task<Void, Never>?
  #if LOCAL_ONLY
  // Scoped to this selection only. No saved paths, bookmarks or silent fallback.
  @Published private(set) var exportFolder: URL?
  @discardableResult func chooseExportFolder() -> Bool {
    guard !busy else { return false }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = exportFolder
    panel.prompt = PF("选择导出文件夹", "Choose export folder")
    panel.message = PF(
      "本次编辑的副本将保存到这里，原件不变。选择云盘目录时，副本可能被同步。",
      "Copies from this edit go here. Originals stay unchanged. Cloud folders may sync your copies.")
    guard panel.runModal() == .OK, let folder = panel.url, folder.isFileURL else { return false }
    exportFolder = folder
    return true
  }
  #endif
  var layout: (CGSize) -> Void = { _ in }
  var dismiss: () -> Void = {}
  init(_ files: [URL]) {
    self.files = files
    kind = EditKind(files[0])
    if kind == .photo && files.count == 1 {
      let file = files[0]
      Task { [weak self] in
        let estimate = await Task.detached(priority: .utility) { EditTask.estimatedJPEG(file) }
          .value
        self?.estimate = estimate
      }
    }
  }
  func stop() {
    player?.pause()
    player = nil
    preparingTask?.cancel()
    preparingTask = nil
  }
  func setRemember(_ enabled: Bool) {
    keepSign = enabled
    if !enabled { EditSignature.shared.forget() }
  }
  func clearSignature() {
    setRemember(false)
    config.strokes = []
  }
  func finishEditing() {
    stop()
    if op == .sign && result == nil { clearSignature() }
    config.secret = ""
  }
  func back() {
    if busy { return }
    finishEditing()
    let renamed = result?.previous != nil
    if renamed {
      dismiss()
      return
    }
    error = nil
    op = nil
    result = nil
    config = EditConfig()
    highlight = 0
    query = ""
    more = false
    preview = nil
    thumbnails = []
    duration = 0
    pages = 0
    preparing = false
  }
  func cancel() {
    if busy {
      if op == .sign { clearSignature() }
      exporting?.cancel()
    } else if op != nil || result != nil {
      back()
    } else if more || !query.isEmpty {
      query = ""
      more = false
      highlight = 0
    } else {
      dismiss()
    }
  }
  func choose(_ action: EditOp) {
    guard !busy else { return }
    #if LOCAL_ONLY
    guard kind.operations(files).contains(action) else { return }
    #else
    if action == .expand {
      if let app = NSWorkspace.shared.urlForApplication(
        withBundleIdentifier: "com.apple.archiveutility")
      {
        NSWorkspace.shared.open([source], withApplicationAt: app, configuration: .init()) {
          [weak self] _, problem in
          Task { @MainActor in
            if let problem { self?.error = problem.localizedDescription } else { self?.dismiss() }
          }
        }
      } else {
        error = PF("未找到系统归档实用工具。", "Archive Utility is unavailable.")
      }
      return
    }
    #endif
    stop()
    error = nil
    op = action
    config = EditConfig()
    config.name = source.lastPathComponent
    keepSign = false
    if action == .sign {
      config.strokes = EditSignature.shared.strokes
      keepSign = !config.strokes.isEmpty
    }
    if !action.options || action == .smaller && kind == .pdf || action == .frames && kind == .pdf
      || action == .toPDF && files.count == 1 && kind == .photo
    {
      run()
      return
    }
    if kind == .pdf {
      pages = PDFDocument(url: source)?.pageCount ?? 0
      config.ranges = action == .split ? "1" : "1-\(pages)"
      if [.sign, .redact].contains(action) { loadPage() }
    }
    if action == .crop
      || [.video, .audio].contains(kind) && [.trim, .split, .gif, .frames].contains(action)
    {
      preparing = true
      let file = source
      preparingTask = Task {
        defer { if !Task.isCancelled { preparing = false } }
        do {
          if kind == .photo {
            let pic = try await Task.detached { try EditTask.image(file, maxSize: 1152) }.value
            try Task.checkCancellation()
            preview = NSImage(cgImage: pic, size: .zero)
          } else {
            let span = try await EditTask.seconds(file)
            try Task.checkCancellation()
            duration = span
            config.end = action == .gif ? min(5, span) : span
            if action == .split { config.start = span / 2 }
            let asset = AVURLAsset(url: file)
            if action != .crop { player = AVPlayer(url: file) }
            if kind == .video {
              let generator = AVAssetImageGenerator(asset: asset)
              generator.appliesPreferredTrackTransform = true
              generator.maximumSize = CGSize(width: 1056, height: 1056)
              let img = try await generator.image(at: .zero).image
              try Task.checkCancellation()
              preview = NSImage(cgImage: img, size: .zero)
              generator.maximumSize = CGSize(width: 170, height: 110)
              if action != .crop {
                preparing = false
                for i in 0..<10 {
                  let thumb = try await generator.image(at: EditTask.clock(span * Double(i) / 10))
                    .image
                  try Task.checkCancellation()
                  thumbnails.append(NSImage(cgImage: thumb, size: .zero))
                }
              }
            }
          }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
      }
    }
  }
  func loadPage() {
    guard let doc = PDFDocument(url: source), let page = doc.page(at: config.page),
      let bitmap = try? withExtendedLifetime(doc, { try EditTask.graphic(page, limit: 1260) })
    else {
      error = PF("未能预览本页。", "Could not preview this page.")
      preview = nil
      return
    }
    preview = NSImage(cgImage: bitmap, size: .zero)
    config.signature.size.height = min(
      0.4, config.signature.width * preview!.size.width / preview!.size.height / 3.2)
    config.signature.origin.y = min(config.signature.minY, 1 - config.signature.height)
  }
  func detect() {
    preparing = true
    error = nil
    let file = source
    preparingTask = Task {
      let worker = Task.detached { try EditTask.autoMask(file) }
      defer { if !Task.isCancelled { preparing = false } }
      do {
        let masks = try await withTaskCancellationHandler(
          operation: { try await worker.value }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        for (page, boxes) in masks {
          for box in boxes where !(config.masks[page] ?? []).contains(box) {
            config.masks[page, default: []].append(box)
          }
        }
        if masks.isEmpty { error = PF("未检测到内容。请手动框选。", "No matches. Mark the page manually.") }
      } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
  }
  func undo() {
    guard let done = result else { return }
    do {
      try done.undo()
      result = nil
      back()
    } catch { self.error = error.localizedDescription }
  }
  func run() {
    guard !busy, !preparing, let op else { return }
    #if LOCAL_ONLY
    let writesFile = op != .text && op != .copyPath
    if writesFile && exportFolder == nil && !chooseExportFolder() {
      if !op.options { back() }
      return
    }
    let job = EditTask(files, kind, op, config, exportDirectory: exportFolder)
    #else
    let job = EditTask(files, kind, op, config)
    #endif
    stop()
    busy = true
    error = nil
    let clipboardVersion = (op == .text || op == .copyPath)
      ? NSPasteboard.general.changeCount : nil
    let task = Task.detached(priority: .userInitiated) { try await job.run() }
    exporting = task
    Task {
      defer {
        busy = false
        exporting = nil
        config.secret = ""
      }
      do {
        var done = try await task.value
        if let text = done.text {
          guard !task.isCancelled else { throw CancellationError() }
          let board = NSPasteboard.general
          guard clipboardVersion == board.changeCount else {
            throw EditFailure(
              PF("剪贴板已有新内容，未覆盖。请重试。", "Clipboard changed. Nothing was replaced. Try again."))
          }
          board.clearContents()
          guard board.setString(text, forType: .string) else {
            throw EditFailure(PF("无法写入剪贴板，请重试。", "Could not copy to the clipboard. Try again."))
          }
          // Keep only a confirmation in the panel, never a copy of a PDF's
          // contents or a full path visible during screen sharing.
          done.text = PF("按 ⌘V 粘贴。", "Press ⌘V to paste.")
        }
        if op == .sign {
          EditSignature.shared.completed(config.strokes, remember: keepSign && !task.isCancelled)
          config.strokes = []
        }
        if op != .rename { UserDefaults.standard.set(op.rawValue, forKey: key) }
        result = done
      } catch is CancellationError { self.error = PF("操作已取消。", "Cancelled.") } catch {
        self.error = error.localizedDescription
      }
    }
  }
}

extension EditOp {
  var title: String {
    PF(
      rawValue,
      [
        EditOp.smaller: "Smaller", .convert: "Convert", .cutout: "Remove background",
        .backdrop: "Add a background", .faces: "Blur faces", .resize: "Resize", .crop: "Crop",
        .collage: "Make a collage", .toPDF: "Make a PDF", .text: "Copy text", .trim: "Trim",
        .gif: "Make a GIF", .sound: "Just the sound", .mute: "Remove sound", .speed: "Speed",
        .split: "Split", .frames: "Save frames", .join: "Combine", .pages: "Pick pages",
        .redact: "Redact", .sign: "Sign", .password: "Add a password", .numbers: "Page numbers",
        .searchable: "Make searchable", .duplicate: "Duplicate", .rename: "Rename", .zip: "Zip",
        .expand: "Expand ZIP", .copyPath: "Copy path",
      ][self] ?? rawValue)
  }
}

struct EditShell: View {
  @ObservedObject var model: EditSession
  let maxHeight: CGFloat
  @AppStorage("look") var look = 0
  @FocusState var menuFocus: Bool
  var choices: [EditOp] { model.operations }
  var extra: Bool {
    !model.more && model.query.isEmpty && model.kind.operations(model.files).count > 5
  }
  var width: CGFloat { model.op == nil || model.busy || model.result != nil ? 342 : 442 }
  var name: String {
    model.files.count == 1
      ? model.source.lastPathComponent
      : PF("\(model.files.count) 个文件", "\(model.files.count) files")
  }
  @ViewBuilder var surface: some View {
    if look == 4 {
      Color(red: 0.98, green: 0.95, blue: 0.89)
    } else if look == 5 {
      Color(nsColor: .windowBackgroundColor)
    } else {
      Rectangle().fill(.ultraThinMaterial)
        .overlay(
          look == 3
            ? Color.black.opacity(0.42)
            : Color.black.opacity([0.16, 0.07, 0.25][min(2, max(0, look))]))
    }
  }
  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 9) {
        if model.op != nil && !model.busy && model.result == nil {
          Button(action: model.back) {
            Image(systemName: "chevron.left").frame(width: 22, height: 22)
          }.buttonStyle(.plain)
        } else {
          Image(nsImage: NSWorkspace.shared.icon(forFile: model.source.path)).resizable().frame(
            width: 19, height: 19)
        }
        Text(model.result == nil ? model.op?.title ?? name : PF("完成", "Done")).lineLimit(1)
          .truncationMode(.middle).fontWeight(.semibold)
        Spacer()
        Text(
          model.op == nil && model.files.count == 1
            ? EditTask.size(model.source) : (model.op != nil ? name : "")
        ).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(
          maxWidth: 176, alignment: .trailing)
        if !model.busy {
          Button(action: model.dismiss) {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).font(
              .system(size: 15))
          }.buttonStyle(.plain)
        }
      }.padding(.horizontal, 7).frame(height: 26)
      Divider()
      #if LOCAL_ONLY
      if let folder = model.exportFolder, !model.busy, model.result == nil {
        HStack {
          Text(PF("导出到", "Export to")).foregroundStyle(.secondary)
          Text(folder.lastPathComponent).lineLimit(1).truncationMode(.middle).help(folder.path)
          Spacer()
          Button(PF("更改…", "Change…")) { model.chooseExportFolder() }
        }.font(.caption).padding(.horizontal, 5)
      }
      #endif
      if model.busy {
        VStack(spacing: 12) {
          ProgressView().controlSize(.regular)
          Text(PF("正在本机处理…", "Processing on this Mac…"))
          Button(PF("取消", "Cancel")) { model.cancel() }
        }.padding(.vertical, 18)
      } else if let result = model.result {
        done(result)
      } else if let op = model.op {
        ViewThatFits(in: .vertical) {
          EditControls(model: model, op: op).fixedSize(horizontal: false, vertical: true)
          ScrollView { EditControls(model: model, op: op) }.frame(height: max(145, maxHeight - 202))
        }
        Divider()
        HStack {
          Button(PF("返回", "Back"), action: model.back).buttonStyle(.bordered)
          Spacer()
          Button(
            model.error != nil && !op.options ? PF("重试", "Try again") : op.title, action: model.run
          )
          .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(
            model.preparing)
        }.padding(.horizontal, 5)
      } else {
        menu
      }
      if let e = model.error {
        Text(e).foregroundStyle(Color.orange).font(.callout).lineLimit(3).help(e).padding(
          .horizontal, 5)
      }
    }
    .padding(11).frame(width: width).frame(maxHeight: maxHeight).fixedSize(
      horizontal: true, vertical: true
    )
    .background(surface).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(
        .white.opacity(0.48), lineWidth: 1)
    )
    .environment(
      \.colorScheme,
      look == 4
        ? .light
        : look == 5
          ? (NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
            ? .light : .dark) : .dark
    )
    .background(
      GeometryReader { geo in
        Color.clear.onAppear { model.layout(geo.size) }.onChange(of: geo.size) { _, size in
          model.layout(size)
        }
      }
    )
    .onExitCommand { model.cancel() }
  }
  @ViewBuilder func done(_ result: EditDone) -> some View {
    VStack(spacing: 12) {
      Image(systemName: "checkmark.circle.fill").font(.system(size: 30)).foregroundStyle(.green)
      if let text = result.text {
        Text(PF("已复制到剪贴板", "Copied to clipboard")).font(.headline)
        Text(text).lineLimit(3).font(.callout).foregroundStyle(.secondary)
      } else if let file = result.files.first {
        Text(
          result.files.count == 1
            ? file.lastPathComponent
            : PF("已导出 \(result.files.count) 个文件", "Exported \(result.files.count) files")
        ).lineLimit(2).truncationMode(.middle).font(.headline)
        if result.files.count == 1 {
          Text(EditTask.size(file)).font(.callout).foregroundStyle(.secondary)
        }
        if let note = result.note { Text(note).font(.callout).foregroundStyle(.secondary) }
      }
      HStack {
        if result.text == nil {
          Button(PF("撤销", "Undo")) { model.undo() }
          Button(PF("在访达中显示", "Show in Finder")) {
            NSWorkspace.shared.activateFileViewerSelecting(result.files)
          }
        }
        Spacer()
        Button(PF("完成", "Done"), action: model.dismiss).buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
      }
    }.padding(6)
  }
  var menu: some View {
    VStack(spacing: 6) {
      if model.more || !model.query.isEmpty {
        HStack {
          Image(systemName: "magnifyingglass")
          Text(model.query.isEmpty ? PF("输入以查找操作", "Type to find an action") : model.query)
            .lineLimit(1)
          Spacer()
        }.foregroundStyle(.secondary).font(.callout).padding(.horizontal, 10)
      }
      ScrollViewReader { scroll in
        ScrollView {
          VStack(spacing: 1) {
            ForEach(Array(choices.enumerated()), id: \.element) { i, action in
              row(i, action.title, action.icon, action.options ? "chevron.right" : "") {
                model.choose(action)
              }
            }
            if extra {
              row(choices.count, PF("更多", "More"), "ellipsis", "chevron.right") {
                model.more = true
                model.highlight = 0
              }
            }
            if choices.isEmpty {
              Text(PF("没有匹配的操作", "No matching actions")).foregroundStyle(.secondary).padding(8)
            }
          }
        }.frame(
          height: min(
            max(38, CGFloat(choices.count + (extra ? 1 : 0)) * 35), min(maxHeight - 135, 412))
        )
        .onChange(of: model.highlight) { _, i in scroll.scrollTo(i) }
      }
      Text(
        PF("↑↓ 选择     ↩ 确定     输入查找     esc 关闭", "↑↓ Pick    ↩ Apply    Type to find    esc Close")
      ).foregroundStyle(.secondary).font(.caption).frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 6)
    }
    .focusable().focusEffectDisabled().focused($menuFocus).onAppear {
      DispatchQueue.main.async { menuFocus = true }
    }
    .onKeyPress { press in
      let count = choices.count + (extra ? 1 : 0)
      switch press.key {
      case .upArrow, .downArrow:
        if count > 0 {
          model.highlight = (model.highlight + (press.key == .upArrow ? -1 : 1) + count) % count
        }
      case .return:
        if choices.indices.contains(model.highlight) {
          model.choose(choices[model.highlight])
        } else if extra {
          model.more = true
          model.highlight = 0
        }
      case .delete:
        if !model.query.isEmpty {
          model.query.removeLast()
          model.highlight = 0
        }
      case .escape: model.cancel()
      default:
        guard press.modifiers.intersection([.command, .control, .option]).isEmpty,
          !press.characters.isEmpty,
          press.characters.allSatisfy({ $0.isLetter || $0.isNumber || $0.isWhitespace })
        else { return .ignored }
        model.query += press.characters
        model.highlight = 0
      }
      return .handled
    }
  }
  func row(
    _ n: Int, _ title: String, _ icon: String, _ tail: String, _ perform: @escaping () -> Void
  ) -> some View {
    Button(action: perform) {
      HStack(spacing: 11) {
        Image(systemName: icon).frame(width: 20)
        Text(title).font(.system(size: 14, weight: .medium))
        Spacer()
        if title == EditOp.smaller.title, let estimate = model.estimate {
          Text(EditTask.size(model.source) + " → " + estimate).font(.callout).lineLimit(1)
            .minimumScaleFactor(0.8).opacity(0.86)
        }
        if title == EditOp.cutout.title { Text("PNG").font(.callout).opacity(0.75) }
        if !tail.isEmpty { Image(systemName: tail).font(.caption).opacity(0.7) }
      }.padding(.horizontal, 11).frame(height: 34).contentShape(Rectangle())
    }.id(n).buttonStyle(.plain).foregroundStyle(model.highlight == n ? Color.white : Color.primary)
      .background(
        RoundedRectangle(cornerRadius: 9).fill(model.highlight == n ? Color.blue : Color.clear)
      )
      .onHover { inside in if inside { model.highlight = n } }
  }
}
