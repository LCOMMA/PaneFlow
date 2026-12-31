import Foundation

/// Transfers are initiated only by the receiving view's performDragOperation.
/// Hover and preview always use read-only operations.
enum DropFiles {
  private static let fm = FileManager.default
  struct Item {
    let url: URL
    let directory: Bool
    var name: String { url.lastPathComponent }
  }

  struct Change {
    let source: URL
    let destination: URL
    let copy: Bool
    let token: Token?
  }

  struct Token: Equatable {
    let volume: UInt64
    let inode: UInt64
    let modified: Date
    init?(_ url: URL) {
      guard let a = try? fm.attributesOfItem(atPath: url.path),
        let vol = a[.systemNumber] as? NSNumber,
        let ino = a[.systemFileNumber] as? NSNumber,
        let stamp = a[.modificationDate] as? Date
      else { return nil }
      volume = vol.uint64Value
      inode = ino.uint64Value
      modified = stamp
    }
  }

  struct Outcome { var completed = [Change](), errors = [String]() }

  static func folder(_ url: URL) -> Bool {
    guard url.isFileURL,
      let res = try? url.resourceValues(forKeys: [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
      ])
    else { return false }
    return res.isDirectory == true && res.isPackage != true && res.isSymbolicLink != true
  }

  static func canPlace(_ files: [URL], in folder: URL, copy: Bool) -> Bool {
    guard !files.isEmpty, folder.isFileURL,
      !files.contains(where: { !$0.isFileURL || $0.path == "/" })
    else { return false }
    let dest = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    return files.allSatisfy { url in
      let path = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
      return !dest.starts(with: path) && (copy || Array(path.dropLast()) != dest)
    }
  }

  private static func exists(_ url: URL) -> Bool {
    fm.fileExists(atPath: url.path) || (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil
  }

  private static func availableName(_ url: URL, in dest: URL) -> URL {
    let path = dest.appendingPathComponent(url.lastPathComponent)
    if !exists(path) { return path }
    let ext = folder(url) ? "" : url.pathExtension
    let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
    var serial = 2
    var next: URL
    repeat {
      let name = stem + " " + String(serial) + (ext.isEmpty ? "" : "." + ext)
      next = dest.appendingPathComponent(name)
      serial += 1
    } while exists(next)
    return next
  }

  static func transfer(_ files: [URL], to destination: URL, copy: Bool) -> Outcome {
    var report = Outcome()
    guard folder(destination), canPlace(files, in: destination, copy: copy) else {
      report.errors = [
        PF("无法投放到原位置、文件夹自身或其子目录。", "Choose a different destination outside the source folder.")
      ]
      return report
    }
    var seen = Set<String>()
    for source in files where seen.insert(source.standardizedFileURL.path).inserted {
      let target = availableName(source, in: destination)
      do {
        if copy {
          try fm.copyItem(at: source, to: target)
        } else {
          try fm.moveItem(at: source, to: target)
        }
        report.completed.append(
          Change(source: source, destination: target, copy: copy, token: Token(target)))
      } catch {
        report.errors.append(source.lastPathComponent + " · " + error.localizedDescription)
      }
    }
    return report
  }

  static func needsConfirmation(_ change: Change) -> Bool {
    guard change.copy else { return false }
    return (try? change.destination.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != false
  }
  static func undo(_ changes: [Change], confirmedFolders: Bool = false) -> Outcome {
    var report = Outcome()
    for change in changes.reversed() {
      guard let token = change.token, token == Token(change.destination) else {
        report.errors.append(
          change.destination.lastPathComponent + PF(" 已变动，保留原样。", " changed and was left in place.")
        )
        continue
      }
      do {
        if !confirmedFolders && needsConfirmation(change) {
          report.errors.append(PF("已保留文件夹副本。", "Kept the folder copy."))
          continue
        }
        if change.copy {
          // Keep a recoverable copy even after undo.
          try fm.trashItem(at: change.destination, resultingItemURL: nil)
        } else {
          guard !exists(change.source) else {
            report.errors.append(
              change.source.lastPathComponent
                + PF(" 原位置已有同名项目。", " already exists in the original folder."))
            continue
          }
          try fm.moveItem(at: change.destination, to: change.source)
        }
        report.completed.append(change)
      } catch {
        report.errors.append(
          change.destination.lastPathComponent + " · " + error.localizedDescription)
      }
    }
    return report
  }

  static func makeDirectory(_ name: String, under parent: URL) throws -> URL {
    let safe = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !safe.isEmpty, safe != ".", safe != "..", !safe.contains("/"), !safe.contains(":"),
      safe.utf8.count <= 255, folder(parent)
    else { throw CocoaError(.fileWriteInvalidFileName) }
    let target = parent.appendingPathComponent(safe, isDirectory: true)
    try fm.createDirectory(at: target, withIntermediateDirectories: false)
    return target
  }

  /// A nonempty query walks only within the open subtree, skipping packages
  /// and symlinks. Abandon an obsolete walk as soon as the query changes.
  static func entries(
    _ directory: URL, files: Bool, query: String, recent: [String], match: String,
    cancelled: () -> Bool
  ) throws -> [Item] {
    let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
    let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let walk = !text.isEmpty
    let opts: FileManager.DirectoryEnumerationOptions =
      walk
      ? [.skipsPackageDescendants, .skipsHiddenFiles]
      : [.skipsPackageDescendants, .skipsHiddenFiles, .skipsSubdirectoryDescendants]
    var readError: Error?
    guard
      let it = fm.enumerator(
        at: directory, includingPropertiesForKeys: keys, options: opts,
        errorHandler: { url, error in
          if directory.standardizedFileURL.path == url.standardizedFileURL.path {
            readError = error
          }
          return true
        })
    else { throw CocoaError(.fileReadNoPermission) }
    var scored = [(Item, Int)]()
    let fold: (String) -> String = {
      $0.folding(
        options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
    let needle = fold(text)
    for case let url as URL in it {
      if cancelled() { return [] }
      let isFolder = folder(url)
      if !isFolder { it.skipDescendants() }
      guard files || isFolder else { continue }
      let item = Item(url: url, directory: isFolder)
      var rank = isFolder ? 10 : 20
      if walk {
        let haystack = fold(item.name)
        if haystack.hasPrefix(needle) {
          rank -= 6
        } else if haystack.contains(needle) {
          rank -= 3
        } else {
          var remainder = haystack[...]
          var matches = true
          for character in needle {
            guard let idx = remainder.firstIndex(of: character) else {
              matches = false
              break
            }
            remainder = remainder[remainder.index(after: idx)...]
          }
          if !matches { continue }
        }
      } else if isFolder {
        let branch = url.standardizedFileURL.path + "/"
        if let index = recent.firstIndex(where: { ($0 + "/").hasPrefix(branch) }) {
          rank = index
        } else if !match.isEmpty, scored.count < 96,
          let children = fm.enumerator(
            at: url, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
        {
          for _ in 0..<64 {
            guard let entry = children.nextObject() as? URL else { break }
            if entry.pathExtension.lowercased() == match {
              rank = 9
              break
            }
          }
        }
      }
      scored.append((item, rank))
      if walk && scored.count >= 300 { break }
    }
    if let error = readError { throw error }
    return scored.sorted { a, b in
      a.1 != b.1 ? a.1 < b.1 : a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending
    }.map { $0.0 }
  }
}
