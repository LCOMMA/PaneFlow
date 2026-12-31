import Foundation

@main
enum DropTests {
  static func main() throws {
    let manager = FileManager.default
    let base = manager.temporaryDirectory.appendingPathComponent(
      "PaneFlow-test-" + UUID().uuidString)
    try manager.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: base) }
    let one = try DropFiles.makeDirectory("First", under: base)
    let two = try DropFiles.makeDirectory("Second", under: base)
    let three = try DropFiles.makeDirectory("Archive", under: two)
    let deep = try DropFiles.makeDirectory("Projects", under: three)
    let a = one.appendingPathComponent("report.test")
    let b = two.appendingPathComponent("report.test")
    try Data("a".utf8).write(to: a)
    try Data("b".utf8).write(to: b)
    for name in ["../escaped", ".", "..", "First", "", " / "] {
      let url = try? DropFiles.makeDirectory(name, under: base)
      precondition(url == nil)
    }
    precondition(!DropFiles.canPlace([two], in: deep, copy: true))
    precondition(!DropFiles.canPlace([a], in: one, copy: false))
    let ranked = try DropFiles.entries(
      base, files: false, query: "", recent: [deep.path], match: "", cancelled: { false })
    precondition(ranked.map(\.name) == ["Second", "First"])
    let matching = try DropFiles.entries(
      base, files: false, query: "Prjt", recent: [], match: "", cancelled: { false })
    precondition(matching.map(\.name) == ["Projects"])
    let all = try DropFiles.entries(
      base, files: true, query: "test", recent: [], match: "", cancelled: { false })
    precondition(all.count == 2)
    let copied = DropFiles.transfer([a], to: two, copy: true)
    let aText = try Data(contentsOf: a)
    let bText = try Data(contentsOf: b)
    precondition(aText == Data("a".utf8) && bText == Data("b".utf8))
    precondition(copied.completed.first?.destination.lastPathComponent == "report 2.test")
    let moved = DropFiles.transfer([a, a], to: two, copy: false)
    precondition(
      moved.completed.count == 1
        && moved.completed[0].destination.lastPathComponent == "report 3.test")
    precondition(!manager.fileExists(atPath: a.path))
    try Data("other".utf8).write(to: a)
    let protected = DropFiles.undo(moved.completed)
    precondition(protected.completed.isEmpty && protected.errors.count == 1)
    try manager.removeItem(at: a)
    let undone = DropFiles.undo(moved.completed)
    let restored = try Data(contentsOf: a)
    precondition(undone.completed.count == 1 && restored == aText)
    let folder = DropFiles.transfer([two], to: one, copy: true)
    precondition(folder.completed.count == 1 && DropFiles.needsConfirmation(folder.completed[0]))
    let nested = folder.completed[0].destination.appendingPathComponent("Archive/Projects/new.txt")
    try Data("work".utf8).write(to: nested)
    precondition(
      DropFiles.undo(folder.completed).completed.isEmpty && manager.fileExists(atPath: nested.path))
    let changed = DropFiles.transfer([a], to: three, copy: false)
    try Data("changed".utf8).write(to: changed.completed[0].destination, options: .atomic)
    let skipped = DropFiles.undo(changed.completed)
    precondition(skipped.completed.isEmpty && skipped.errors.count == 1)
    print("Drop files: nested search, collision handling, move, copy and safe undo passed.")
  }
}
