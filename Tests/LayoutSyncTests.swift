import CryptoKit
import Foundation

@main enum LayoutSyncTests {
  struct Client {
    var local = [String: Data]()
    var cursor = LayoutJournal.Cursor()
    @discardableResult mutating func sync(_ folder: URL) throws -> LayoutJournal.Result {
      let r = try LayoutJournal.sync(folder: folder, local: local, baseline: cursor)
      cursor = try JSONDecoder().decode(
        LayoutJournal.Cursor.self, from: JSONEncoder().encode(r.cursor))
      local = r.records
      return r
    }
  }
  static func sample(_ ratio: CGFloat) throws -> Data {
    let area = CGRect(x: 2, y: 4, width: 1200, height: 800)
    let group = LayoutGroup(
      tree: .split(
        vertical: true, ratio: ratio, first: .leaf("private-title"),
        second: .leaf("secret-path")), frame: area, gap: 8)
    let ws = try SavedWorkspace(
      group: group, screen: area,
      ordered: [
        .init(id: "private-title", bundle: "com.testA"),
        .init(id: "secret-path", bundle: "com.testB"),
      ])
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try encoder.encode(ws)
  }
  @MainActor static func main() async throws {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: tmp) }
    let folder = tmp.appendingPathComponent("PaneFlow.Layouts.v1", isDirectory: true)
    var a = Client()
    var b = Client()
    let first = try sample(0.5)
    let second = try sample(0.6)
    let third = try sample(0.7)
    a.local["工作"] = first
    try a.sync(tmp)
    try b.sync(tmp)
    precondition(a.local == b.local)
    let path = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)[0]
    let raw = try Data(contentsOf: path)
    let text = String(decoding: raw, as: UTF8.self)
    precondition(!text.contains("private-title") && !text.contains("secret-path"))
    a.local["工作"] = second
    b.local["工作"] = third
    try a.sync(tmp)
    let merge = try b.sync(tmp)
    try a.sync(tmp)
    precondition(
      merge.conflicts == 1 && a.local == b.local && Set(a.local.values) == [second, third])
    a.local.removeValue(forKey: "工作 (2)")
    try a.sync(tmp)
    let deleted = try b.sync(tmp)
    precondition(deleted.backups.count == 1 && a.local.count == 1 && a.local == b.local)
    a.local = [:]
    b.local["工作"] = first
    try a.sync(tmp)
    try b.sync(tmp)
    try a.sync(tmp)
    precondition(a.local == ["工作": first])
    a.local.removeAll()
    try a.sync(tmp)
    try b.sync(tmp)
    precondition(b.local.isEmpty)
    b.local["工作"] = first
    try b.sync(tmp)
    try a.sync(tmp)
    precondition(a.local == b.local && a.local.count == 1)
    let before = a.local
    func mustRefuse() {
      do {
        try a.sync(tmp)
        preconditionFailure("Should not commit invalid or incomplete history")
      } catch { precondition(a.local == before) }
    }
    try fm.removeItem(at: path)
    mustRefuse()
    try Data("broken".utf8).write(to: path)
    mustRefuse()
    try raw.write(to: path)
    let bad = Data(text.replacingOccurrences(of: "com.testA", with: "../x").utf8)
    let invalid = folder.appendingPathComponent(
      SHA256.hash(data: bad).map { String(format: "%02x", $0) }.joined() + ".json")
    try bad.write(to: invalid)
    mustRefuse()
    try fm.removeItem(at: invalid)
    try fm.createSymbolicLink(at: invalid, withDestinationURL: path)
    mustRefuse()
    try fm.removeItem(at: invalid)
    try a.sync(tmp)
    precondition(a.local == before)
    let suite = "PaneFlow.TestSync." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let sync = LayoutSync(preferences: prefs)
    sync.start()
    precondition(!sync.enabled && !sync.running)
    sync.connect(tmp)
    for _ in 0..<200 where sync.running { try await Task.sleep(for: .milliseconds(25)) }
    let store = WorkspaceStore(prefs)
    precondition(sync.enabled && store.names == ["工作"], "Bookmark failed: \(sync.status)")
    sync.stop()
    let resume = LayoutSync(preferences: prefs)
    resume.start()
    for _ in 0..<200 where resume.running { try await Task.sleep(for: .milliseconds(25)) }
    precondition(resume.enabled && !resume.running)
    a.local.removeAll()
    try a.sync(tmp)
    resume.syncNow()
    for _ in 0..<200 where resume.running { try await Task.sleep(for: .milliseconds(25)) }
    precondition(resume.recoveryCount == 1 && store.names.isEmpty)
    resume.recover()
    precondition(store.names == ["工作"] && resume.recoveryCount == 0)
    try await Task.sleep(for: .milliseconds(75))
    for _ in 0..<200 where resume.running { try await Task.sleep(for: .milliseconds(25)) }
    try a.sync(tmp)
    precondition(a.local == before)
    store.delete("工作")
    try await Task.sleep(for: .milliseconds(50))
    for _ in 0..<200 where resume.running { try await Task.sleep(for: .milliseconds(25)) }
    try a.sync(tmp)
    precondition(a.local.isEmpty)
    resume.disconnect()
    precondition(!LayoutSync(preferences: prefs).enabled && fm.fileExists(atPath: path.path))
    print(
      "Layout sync: privacy, conflicts, deletion, recovery, concurrent edit, corrupt/missing files, symlinks, bookmark, relaunch and disconnect passed."
    )
  }
}
