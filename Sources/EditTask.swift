import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum EditKind: String {
  case photo, pdf, video, audio, other
  init(_ url: URL) {
    let type =
      (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? UTType(
        filenameExtension: url.pathExtension) ?? .data
    if type.conforms(to: .pdf) {
      self = .pdf
    } else if type.conforms(to: .image) {
      self = .photo
    } else if type.conforms(to: .movie) || type.conforms(to: .video) {
      self = .video
    } else if type.conforms(to: .audio) {
      self = .audio
    } else {
      self = .other
    }
  }
  func operations(_ files: [URL]) -> [EditOp] {
    #if LOCAL_ONLY
    let shared: [EditOp] = files.count > 1 ? [.copyPath] : [.duplicate, .copyPath]
    #else
    let shared: [EditOp] =
      files.count > 1
      ? [.zip, .copyPath]
      : [
        .duplicate, .rename, files.first?.pathExtension.lowercased() == "zip" ? .expand : .zip,
        .copyPath,
      ]
    #endif
    if files.count > 1 && files.contains(where: { EditKind($0) != self }) { return shared }
    switch self {
    case .photo:
      return
        (files.count > 1
        ? [.collage, .toPDF]
        : [.smaller, .convert, .cutout, .backdrop, .faces, .resize, .crop, .toPDF, .text]) + shared
    case .video:
      return
        (files.count > 1
        ? [.join]
        : [.trim, .smaller, .gif, .sound, .mute, .convert, .speed, .crop, .split, .frames]) + shared
    case .audio:
      return (files.count > 1 ? [.join] : [.trim, .convert, .smaller, .speed, .split]) + shared
    case .pdf:
      return
        (files.count > 1
        ? [.join]
        : [
          .smaller, .pages, .text, .redact, .sign, .password, .split, .numbers, .frames,
          .searchable,
        ]) + shared
    case .other:
      return files.count == 1 && EditOffice.installed(for: files[0]) != nil
        ? [.toPDF] + shared : shared
    }
  }
}

enum EditOp: String, CaseIterable {
  case smaller = "压缩文件"
  case convert = "转换格式"
  case cutout = "移除背景"
  case backdrop = "添加背景"
  case faces = "模糊人脸"
  case resize = "调整尺寸"
  case crop = "裁剪"
  case collage = "拼图"
  case toPDF = "生成 PDF"
  case text = "复制文字"
  case trim = "截取片段"
  case gif = "制作 GIF"
  case sound = "提取音频"
  case mute = "移除声音"
  case speed = "调整速度"
  case split = "拆分"
  case frames = "导出图片"
  case join = "合并"
  case pages = "提取页面"
  case redact = "遮盖信息"
  case sign = "签名"
  case password = "设置密码"
  case numbers = "添加页码"
  case searchable = "识别扫描件"
  case duplicate = "创建副本"
  case rename = "重命名"
  case zip = "压缩为 ZIP"
  case expand = "解压 ZIP"
  case copyPath = "复制路径"
  var icon: String {
    switch self {
    case .smaller: return "arrow.down.right.and.arrow.up.left"
    case .convert: return "arrow.triangle.2.circlepath"
    case .cutout: return "person.crop.rectangle"
    case .backdrop: return "photo.on.rectangle.angled"
    case .faces: return "face.dashed"
    case .resize: return "arrow.up.left.and.arrow.down.right"
    case .crop: return "crop"
    case .collage: return "square.grid.2x2"
    case .toPDF: return "doc.richtext"
    case .text: return "text.viewfinder"
    case .trim: return "scissors"
    case .gif: return "photo.stack"
    case .sound: return "waveform"
    case .mute: return "speaker.slash"
    case .speed: return "speedometer"
    case .split: return "rectangle.split.2x1"
    case .frames: return "photo"
    case .join: return "square.stack.3d.up"
    case .pages: return "doc.on.doc"
    case .redact: return "eye.slash"
    case .sign: return "signature"
    case .password: return "lock"
    case .numbers: return "number"
    case .searchable: return "doc.text.magnifyingglass"
    case .duplicate: return "plus.square.on.square"
    case .rename: return "pencil"
    case .zip: return "doc.zipper"
    case .expand: return "archivebox"
    case .copyPath: return "link"
    }
  }
  var options: Bool {
    [
      .convert, .backdrop, .resize, .crop, .collage, .trim, .gif, .speed, .split, .frames, .pages,
      .redact, .sign, .password, .rename, .join, .toPDF, .smaller,
    ].contains(self)
  }
}

struct EditConfig {
  var selection = 0
  var background = CIColor(red: 0.18, green: 0.42, blue: 1)
  var width = "2048"
  var start = 0.0, end = 0.0, speed = 1.5
  var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
  var ranges = "", secret = "", name = ""
  var page = 0
  var masks = [Int: [CGRect]]()
  var strokes = [[CGPoint]]()
  var signature = CGRect(x: 0.55, y: 0.7, width: 0.35, height: 0.12)
  var amount = 0.78
  static let photoTypes =
    ["JPEG", "PNG", "HEIC"]
    + ((CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains("public.avif") == true
      ? ["AVIF"] : [])
}

struct EditFailure: LocalizedError {
  var reason: String
  init(_ s: String) { reason = s }
  var errorDescription: String? { reason }
}

struct EditDone {
  let files: [URL]
  var text: String? = nil
  var previous: URL? = nil
  var identities: [Identity?] = []
  var note: String? = nil
  struct Identity: Equatable {
    let volume: UInt64, inode: UInt64, changed: Date, size: UInt64
    init?(_ url: URL) {
      guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
        let dev = info[.systemNumber] as? NSNumber,
        let id = info[.systemFileNumber] as? NSNumber,
        let amount = info[.size] as? NSNumber,
        let date = info[.modificationDate] as? Date
      else { return nil }
      volume = dev.uint64Value
      inode = id.uint64Value
      changed = date
      size = amount.uint64Value
    }
  }
  init(_ urls: [URL], text: String? = nil, previous: URL? = nil, note: String? = nil) {
    files = urls
    self.text = text
    self.previous = previous
    self.note = note
    identities = urls.map(Identity.init)
  }
  func undo() throws {
    let manager = FileManager.default
    for (i, url) in files.enumerated() {
      guard let before = identities[i], before == Identity(url) else {
        throw EditFailure(
          PF("文件已被修改，请在访达中手动检查。", "The file changed. Check it in Finder before undoing."))
      }
    }
    if let old = previous, let file = files.first {
      try manager.moveItem(at: file, to: old)
    } else {
      for url in files { try manager.trashItem(at: url, resultingItemURL: nil) }
    }
  }
}

final class EditTask {
  let files: [URL], kind: EditKind, op: EditOp, c: EditConfig
  private let destination: URL?
  private let manager = FileManager.default
  let work: URL
  var source: URL { files[0] }
  init(
    _ files: [URL], _ kind: EditKind, _ op: EditOp, _ config: EditConfig,
    exportDirectory: URL? = nil
  ) {
    self.files = files
    self.kind = kind
    self.op = op
    c = config
    #if LOCAL_ONLY
    destination = exportDirectory
    #else
    destination = exportDirectory ?? files[0].deletingLastPathComponent()
    #endif
    // Intermediate renders and unredacted copies never belong in a synced
    // source or export directory. Each job creates its own 0700 directory.
    work = FileManager.default.temporaryDirectory.appendingPathComponent(
      "PaneFlow-" + UUID().uuidString, isDirectory: true)
  }
  func output(_ ext: String, _ suffix: String = "") -> URL {
    let stem = String(source.deletingPathExtension().lastPathComponent.prefix(45))
    let name = stem + " - " + op.title + suffix
    let url = work.appendingPathComponent(name)
    return ext.isEmpty ? url : url.appendingPathExtension(ext)
  }
  static func bytes(_ url: URL) -> Int {
    (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
  }
  static func size(_ url: URL) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes(url)), countStyle: .file)
  }
  func run() async throws -> EditDone {
    try Task.checkCancellation()
    if op == .copyPath { return EditDone([], text: files.map(\.path).joined(separator: "\n")) }
    if op == .text { return EditDone([], text: try extract()) }
    #if LOCAL_ONLY
    guard ![.rename, .zip, .expand].contains(op), !(kind == .other && op == .toPDF) else {
      throw EditFailure(PF("本地版不支持此操作。", "This action is unavailable in the local edition."))
    }
    #endif
    guard let directory = destination, directory.isFileURL else {
      throw EditFailure(PF("请先选择导出文件夹。", "Choose an export folder first."))
    }
    #if !LOCAL_ONLY
    if op == .rename {
      let name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty, !name.contains("/"), !name.contains(":"), !name.hasPrefix("."),
        name != source.lastPathComponent
      else { throw EditFailure(PF("请输入新的有效文件名。", "Enter a valid new name.")) }
      let dest = directory.appendingPathComponent(name)
      try manager.moveItem(at: source, to: dest)
      return EditDone([dest], previous: source)
    }
    #endif
    try manager.createDirectory(
      at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? manager.removeItem(at: work) }
    var products = [URL]()
    switch op {
    #if !LOCAL_ONLY
    case .toPDF where kind == .other:
      let out = output("pdf")
      try EditOffice.generate(source, in: work, to: out)
      products = [out]
    #endif
    case .duplicate:
      let out = output(source.pathExtension)
      try manager.copyItem(at: source, to: out)
      products = [out]
    #if !LOCAL_ONLY
    case .zip:
      let out = output("zip")
      guard Set(files.map({ $0.lastPathComponent })).count == files.count,
        files.allSatisfy({
          (try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]))?.isRegularFile
            == true && !$0.hasDirectoryPath
            && $0.resolvingSymlinksInPath().lastPathComponent == $0.lastPathComponent
            && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
        })
      else { throw EditFailure(PF("请只选择名称不重复的普通文件。", "Select regular files with distinct names.")) }
      try process("/usr/bin/zip", ["-q", "-j", out.path, "--"] + files.map(\.path))
      products = [out]
    case .expand:
      // Archive Utility handles path validation and any required user prompts.
      throw EditFailure(PF("请用系统归档实用工具打开。", "Use Archive Utility to open this archive."))
    #endif
    default:
      switch kind {
      case .photo: products = [try photo()]
      case .pdf: products = try document()
      case .audio, .video: products = try await media()
      default: throw EditFailure(PF("暂不支持这个格式。", "Unsupported file format."))
      }
    }
    try Task.checkCancellation()
    guard !products.isEmpty, products.allSatisfy({ Self.bytes($0) > 0 }) else {
      throw EditFailure(PF("没有生成有效文件。", "No valid file was created."))
    }
    var completed = [URL]()
    do {
      for file in products {
        let base = directory.appendingPathComponent(file.lastPathComponent)
        var candidate = base
        var i = 2
        while manager.fileExists(atPath: candidate.path) {
          candidate = base.deletingLastPathComponent().appendingPathComponent(
            base.deletingPathExtension().lastPathComponent + " \(i)")
          if !base.pathExtension.isEmpty { candidate.appendPathExtension(base.pathExtension) }
          i += 1
        }
        try manager.moveItem(at: file, to: candidate)
        completed.append(candidate)
      }
    } catch {
      // Preserve any partially exported items if the destination became unavailable.
      if !completed.isEmpty {
        return EditDone(
          completed, note: PF("已导出部分文件。", "Some files were exported. ") + error.localizedDescription
        )
      }
      throw error
    }
    var note: String? = nil
    if op == .smaller && Self.bytes(completed[0]) >= Self.bytes(source) {
      note = PF(
        "原件压缩率已很高，这个副本没有更小。",
        "The original is already efficiently compressed. This copy is not smaller.")
    }
    if op == .redact || op == .faces {
      note = PF("请逐一检查遮盖效果后再分享。", "Review each mask before sharing.")
    }
    return EditDone(completed, note: note)
  }
  #if !LOCAL_ONLY
  private func process(_ path: String, _ args: [String]) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = args
    task.standardError = FileHandle.nullDevice
    task.standardOutput = FileHandle.nullDevice
    try task.run()
    while task.isRunning {
      if Task.isCancelled {
        task.terminate()
        task.waitUntilExit()
        throw CancellationError()
      }
      Thread.sleep(forTimeInterval: 0.15)
    }
    guard task.terminationStatus == 0 else {
      throw EditFailure(
        PF(
          "归档失败，请检查文件和可用空间。", "Could not create the archive. Check the files and available storage."
        ))
    }
  }
  #endif
}
