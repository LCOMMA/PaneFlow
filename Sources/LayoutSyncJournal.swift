import CryptoKit
import Darwin
import Foundation

/// No shared mutable manifest or wall clocks. Every save is an immutable revision.
/// A delete supersedes only versions the deleting Mac actually observed.
enum LayoutJournal {
  enum Failure: Error { case invalid, pending, limit, folder }
  struct Binding: Codable, Equatable {
    let name: String
    let ids: [String]
    let digest: String
  }
  struct Cursor: Codable, Equatable {
    var known = Set<String>()
    var bindings = [String: Binding]()
  }
  struct Result {
    var cursor: Cursor
    var records: [String: Data]
    var backups: [String: Data]
    var conflicts: Int
  }
  private struct Revision: Codable {
    let nonce: UUID
    let name: String
    let parents: [String]
    let layout: SavedWorkspace?
  }
  private static let limit = 128 * 1024
  private static func encode<T: Encodable>(_ item: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(item)
  }
  private static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  private static func valid(_ name: String) -> Bool {
    name.count <= 64 && name.utf8.count <= 512
      && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
  }
  private static func readFile(_ url: URL) throws -> Data {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw Failure.folder }
    let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? input.close() }
    var st = stat()
    guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
      st.st_size > 0, st.st_size <= limit,
      let data = try input.read(upToCount: limit + 1), data.count == st.st_size
    else { throw Failure.invalid }
    return data
  }

  static func sync(folder: URL, local: [String: Data], baseline: Cursor) throws -> Result {
    try Task.checkCancellation()
    let fm = FileManager.default
    let root = folder.appendingPathComponent("PaneFlow.Layouts.v1", isDirectory: true)
    var info = stat()
    guard folder.isFileURL, lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR
    else { throw Failure.folder }
    if mkdir(root.path, 0o700) != 0, errno != EEXIST { throw Failure.folder }
    guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
      throw Failure.folder
    }
    let urls = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    guard urls.count <= 4096 else { throw Failure.limit }
    let decoder = JSONDecoder()
    var events = [String: Revision]()
    var size = 0
    var pending = false
    for url in urls {
      try Task.checkCancellation()
      if url.pathExtension == "icloud" {
        if fm.isUbiquitousItem(at: url) { try? fm.startDownloadingUbiquitousItem(at: url) }
        pending = true
        continue
      }
      guard url.pathExtension == "json" else { continue }
      if fm.isUbiquitousItem(at: url),
        try url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
          .ubiquitousItemDownloadingStatus == .notDownloaded
      {
        try fm.startDownloadingUbiquitousItem(at: url)
        pending = true
        continue
      }
      let data = try readFile(url)
      size += data.count
      guard size <= 16 * 1024 * 1024 else { throw Failure.limit }
      let id = digest(data)
      guard url.lastPathComponent == id + ".json" else { throw Failure.invalid }
      let rev = try decoder.decode(Revision.self, from: data)
      guard valid(rev.name), !rev.parents.isEmpty || rev.layout != nil,
        rev.parents.count <= 256, try encode(rev) == data
      else { throw Failure.invalid }
      try rev.layout?.validateForSync()
      events[id] = rev
    }
    guard !pending, baseline.known.isSubset(of: Set(events.keys)) else { throw Failure.pending }
    for rev in events.values {
      for parent in rev.parents {
        guard let prior = events[parent] else { throw Failure.pending }
        guard prior.name == rev.name, prior.layout != nil else { throw Failure.invalid }
      }
    }

    // Capture local edits against their exact base, including while offline.
    var writes = [String: Data]()
    var localData = [String: Data]()
    for key in Set(local.keys).union(baseline.bindings.keys).sorted() {
      guard valid(key) else { throw Failure.invalid }
      let old = baseline.bindings[key]
      let layout = try local[key].map { try decoder.decode(SavedWorkspace.self, from: $0) }
      try layout?.validateForSync()
      if let layout {
        let payload = try encode(layout)
        localData[key] = payload
        if old?.digest == digest(payload) { continue }
      }
      let rev = Revision(
        nonce: UUID(), name: old?.name ?? key, parents: old?.ids ?? [], layout: layout)
      let data = try encode(rev)
      size += data.count
      guard data.count <= limit, size <= 16 * 1024 * 1024, events.count < 4096,
        rev.parents.count <= 256
      else { throw Failure.limit }
      let id = digest(data)
      writes[id] = data
      events[id] = rev
    }
    // Concurrent edits survive under separate names. Identical edits coalesce.
    let obsolete = Set(events.values.flatMap(\.parents))
    let heads = events.filter { !obsolete.contains($0.key) && $0.value.layout != nil }
    let groups = Dictionary(grouping: heads.keys, by: { events[$0]!.name })
    var occupied = Set(groups.keys)
    var records = [String: Data]()
    var cursor = Cursor(known: Set(events.keys))
    for name in groups.keys.sorted() {
      var versions = [Data: [String]]()
      for id in groups[name]!.sorted() {
        versions[try encode(events[id]!.layout!), default: []].append(id)
      }
      var index = 1
      for (data, ids) in versions.sorted(by: { $0.value[0] < $1.value[0] }) {
        guard ids.count <= 256 else { throw Failure.limit }
        var key = name
        if index > 1 {
          repeat {
            let suffix = " (\(index))"
            key = String(name.prefix(64 - suffix.count)) + suffix
            index += 1
          } while occupied.contains(key)
          occupied.insert(key)
        } else {
          index += 1
        }
        records[key] = localData[key] == data ? local[key] : data
        cursor.bindings[key] = Binding(name: name, ids: ids, digest: digest(data))
      }
    }
    guard records.count <= 512 else { throw Failure.limit }
    let activeDigests = Set(cursor.bindings.values.map(\.digest))
    let backups = local.filter { key, _ in
      guard let original = localData[key], records[key] != local[key] else { return false }
      return !activeDigests.contains(digest(original))
    }
    // No writes until the whole batch passed validation. Never replace, edit or unlink
    // a file supplied by the user or another device.
    for (id, data) in writes {
      try Task.checkCancellation()
      let tmp = root.appendingPathComponent("." + UUID().uuidString + ".tmp")
      try data.write(to: tmp, options: [.withoutOverwriting])
      let target = root.appendingPathComponent(id + ".json")
      guard renamex_np(tmp.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
        try? fm.removeItem(at: tmp)
        throw Failure.folder
      }
    }
    return Result(
      cursor: cursor, records: records, backups: backups,
      conflicts: records.count - groups.count)
  }
}
