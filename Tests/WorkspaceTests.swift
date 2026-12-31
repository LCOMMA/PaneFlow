import CoreGraphics
import Foundation

@main
enum WorkspaceTests {
  static func main() throws {
    let primary = CGRect(x: -1800, y: 40, width: 1600, height: 1000)
    let external = CGRect(x: 0, y: -1080, width: 1200, height: 800)
    let original = LayoutGroup(
      tree: .split(
        vertical: true, ratio: 0.56, first: .leaf("private-a"),
        second: .split(
          vertical: false, ratio: 0.37, first: .leaf("private-b"), second: .leaf("private-c"))),
      frame: CGRect(x: -1640, y: 140, width: 1280, height: 800), gap: 8)
    let order = [
      WorkspaceWindow(id: "private-c", bundle: "app.editor"),
      WorkspaceWindow(id: "private-a", bundle: "app.editor"),
      WorkspaceWindow(id: "private-b", bundle: "app.notes"),
    ]
    let ws = try SavedWorkspace(group: original, screen: primary, ordered: order)
    let payload = try JSONEncoder().encode(ws)
    let text = String(decoding: payload, as: UTF8.self)
    precondition(!text.contains("private-") && !text.contains("title") && !text.contains("pid"))
    let suite = "PaneFlow.WorkspaceTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let store = WorkspaceStore(prefs)
    try store.save(ws, named: "工作 10")
    try store.save(ws, named: "工作 2")
    precondition(store.names == ["工作 2", "工作 10"])
    let saved = try WorkspaceStore(prefs).load("工作 10")
    let restored = try saved.resolve(on: primary, ordered: order)
    precondition(restored == original)
    let stable = try saved.resolve(
      on: primary, ordered: order.reversed(), preferredIDs: original.ids)
    precondition(stable == original)
    let fresh = [
      WorkspaceWindow(id: "first", bundle: "app.editor"),
      WorkspaceWindow(id: "second", bundle: "app.editor"),
      WorkspaceWindow(id: "note", bundle: "app.notes"),
    ]
    let other = try saved.resolve(on: external, ordered: fresh)
    precondition(other.frame == CGRect(x: 120, y: -1000, width: 960, height: 640))
    precondition(other.ids == ["second", "note", "first"] && other.seams.count == 2)
    let more = fresh + [WorkspaceWindow(id: "active", bundle: "app.editor")]
    let filtered = WorkspaceWindow.forScene(more, activeID: "active", protected: ["first"])
    precondition(filtered.map(\.id) == ["active", "second", "note"])
    let scene = try saved.resolve(on: external, ordered: filtered)
    precondition(scene.ids.contains("active") && !scene.ids.contains("first"))
    precondition(WorkspaceWindow.forScene(more, activeID: "active", protected: ["active"]).isEmpty)
    precondition(WorkspaceWindow.forScene(more, activeID: "missing", protected: []).isEmpty)
    let shifted = other.resized(other.seams[0], to: CGPoint(x: 565, y: -900))
    precondition(shifted.frames["first"]!.minX == 569 && shifted.frames["note"]!.minX == 569)
    do {
      _ = try saved.resolve(on: external, ordered: Array(fresh.dropFirst()))
      preconditionFailure("Missing windows cannot be substituted by another app")
    } catch WorkspaceError.unavailable(let bundle, let missing) {
      precondition(bundle == "app.editor" && missing == 1)
    }
    do {
      _ = try saved.resolve(on: CGRect(x: 0, y: 0, width: 270, height: 320), ordered: fresh)
      preconditionFailure("Never silently overflow a display")
    } catch WorkspaceError.tooSmall {}
    for invalid in [" ", String(repeating: "x", count: 65), "one\ntwo"] {
      do {
        try store.save(ws, named: invalid)
        preconditionFailure("Invalid name was stored")
      } catch WorkspaceError.invalid {}
    }
    store.delete("工作 10")
    precondition(store.names == ["工作 2"])
    print("Workspaces: storage, privacy, order, matching, display scaling and resizing passed.")
  }
}
