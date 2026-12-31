import CoreGraphics
import Foundation

// Runtime-only identity. Neither this type nor ManagedWindow is serialized.
struct WorkspaceWindow {
  let id: String
  let bundle: String

  // Scene bindings operate on current, free windows only. The foreground
  // window must win over a stale window from a different layout session.
  static func forScene(_ ordered: [WorkspaceWindow], activeID: String, protected: Set<String>)
    -> [WorkspaceWindow]
  {
    let eligible = ordered.filter { !protected.contains($0.id) }
    guard let active = eligible.first(where: { $0.id == activeID }) else { return [] }
    return [active] + eligible.filter { $0.id != activeID }
  }
}

enum WorkspaceError: Error, Equatable {
  case invalid
  case unavailable(bundle: String, missing: Int)
  case tooSmall
}

/// The persisted representation has no window IDs, process IDs, titles or paths.
/// A leaf identifies an application and its zero-based order within the group.
struct SavedWorkspace: Codable, Equatable {
  private struct Slot: Codable, Hashable {
    var bundle: String
    var ordinal: Int
  }
  private indirect enum Branch: Codable, Equatable {
    case pane(Slot)
    case pair(vertical: Bool, ratio: Double, first: Branch, second: Branch)

    var slots: [Slot] {
      switch self {
      case .pane(let slot): return [slot]
      case .pair(_, _, let a, let b): return a.slots + b.slots
      }
    }

    func tree(_ matches: [Slot: String]) throws -> TileTree {
      switch self {
      case .pane(let slot):
        guard let id = matches[slot] else { throw WorkspaceError.invalid }
        return .leaf(id)
      case .pair(let vertical, let ratio, let a, let b):
        guard ratio.isFinite, (0...1).contains(ratio) else { throw WorkspaceError.invalid }
        return try .split(
          vertical: vertical, ratio: ratio, first: a.tree(matches), second: b.tree(matches))
      }
    }
  }

  private var partition: Branch
  private var x, y, width, height: Double
  private var gap: Double

  // Imported layouts may originate from another user of a shared folder.
  // Reject invalid geometry, unbounded trees and non-app slot identifiers
  // before publishing any of them to the local workspace list.
  func validateForSync() throws {
    guard (-2...2).contains(x), (-2...2).contains(y), width > 0, width <= 3,
      height > 0, height <= 3, (0...100).contains(gap)
    else { throw WorkspaceError.invalid }
    var used = [String: Set<Int>]()
    var count = 0
    func visit(_ branch: Branch, depth: Int) throws {
      guard depth <= 32 else { throw WorkspaceError.invalid }
      switch branch {
      case .pane(let slot):
        count += 1
        guard count <= 128, (0..<128).contains(slot.ordinal), !slot.bundle.isEmpty,
          slot.bundle.utf8.count <= 255,
          slot.bundle.utf8.allSatisfy({ b in
            (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b)
              || b == 45 || b == 46 || b == 95
          }), used[slot.bundle, default: []].insert(slot.ordinal).inserted
        else { throw WorkspaceError.invalid }
      case .pair(_, let ratio, let a, let b):
        guard ratio > 0, ratio < 1 else { throw WorkspaceError.invalid }
        try visit(a, depth: depth + 1)
        try visit(b, depth: depth + 1)
      }
    }
    try visit(partition, depth: 0)
    guard count >= 2, used.values.allSatisfy({ $0 == Set(0..<$0.count) }) else {
      throw WorkspaceError.invalid
    }
  }

  init(group: LayoutGroup, screen: CGRect, ordered: [WorkspaceWindow]) throws {
    let ids = Set(group.ids)
    guard ids.count == group.ids.count, ids.count >= 2, !screen.isEmpty, !screen.isInfinite,
      !group.frame.isEmpty, !group.frame.isInfinite
    else { throw WorkspaceError.invalid }
    var slots: [String: Slot] = [:]
    var counters: [String: Int] = [:]
    for w in ordered where ids.contains(w.id) && slots[w.id] == nil {
      guard !w.bundle.isEmpty else { throw WorkspaceError.invalid }
      slots[w.id] = Slot(bundle: w.bundle, ordinal: counters[w.bundle, default: 0])
      counters[w.bundle, default: 0] += 1
    }
    func project(_ t: TileTree) throws -> Branch {
      switch t {
      case .leaf(let id):
        guard let s = slots[id] else { throw WorkspaceError.invalid }
        return .pane(s)
      case .split(let vertical, let ratio, let first, let second):
        return try .pair(
          vertical: vertical, ratio: ratio, first: project(first), second: project(second))
      }
    }
    partition = try project(group.tree)
    x = (group.frame.minX - screen.minX) / screen.width
    y = (group.frame.minY - screen.minY) / screen.height
    width = group.frame.width / screen.width
    height = group.frame.height / screen.height
    gap = group.gap
  }

  func resolve(on screen: CGRect, ordered: [WorkspaceWindow], preferredIDs: [String] = []) throws
    -> LayoutGroup
  {
    let slots = partition.slots
    guard !screen.isEmpty, !screen.isInfinite, slots.count >= 2, slots.count <= 256,
      Set(slots).count == slots.count, [x, y, width, height, gap].allSatisfy({ $0.isFinite }),
      width > 0, height > 0, (0...100).contains(gap)
    else { throw WorkspaceError.invalid }
    let available = Dictionary(grouping: ordered, by: { $0.bundle })
    var matched: [Slot: String] = [:]
    var used = Set<String>()
    // Prefer the same open windows during this session, even if their z-order
    // has changed. On relaunch, fall back to front-to-back ordinal matching.
    if preferredIDs.count == slots.count {
      for (slot, id) in zip(slots, preferredIDs)
      where available[slot.bundle]?.contains(where: { $0.id == id }) == true {
        if used.insert(id).inserted { matched[slot] = id }
      }
    }
    for bundle in Set(slots.map(\.bundle)).sorted() {
      let expected = slots.filter { $0.bundle == bundle }.sorted { $0.ordinal < $1.ordinal }
      guard !bundle.isEmpty, expected.map(\.ordinal) == Array(0..<expected.count) else {
        throw WorkspaceError.invalid
      }
      var choices = (available[bundle] ?? []).map(\.id).filter { !used.contains($0) }
      let unfilled = expected.filter { matched[$0] == nil }
      guard choices.count >= unfilled.count else {
        throw WorkspaceError.unavailable(bundle: bundle, missing: unfilled.count - choices.count)
      }
      for slot in unfilled {
        let id = choices.removeFirst()
        guard used.insert(id).inserted else { throw WorkspaceError.invalid }
        matched[slot] = id
      }
    }
    let relative = CGRect(
      x: screen.minX + (x * screen.width).rounded(), y: screen.minY + (y * screen.height).rounded(),
      width: (width * screen.width).rounded(), height: (height * screen.height).rounded())
    var layout = LayoutGroup(tree: try partition.tree(matched), frame: relative, gap: gap)
    let minSize = layout.minimumSize
    guard minSize.width <= screen.width, minSize.height <= screen.height else {
      throw WorkspaceError.tooSmall
    }
    layout.frame.size.width = max(relative.width, minSize.width)
    layout.frame.size.height = max(relative.height, minSize.height)
    return layout.translated(by: .zero, within: screen)
  }
}

struct WorkspaceStore {
  static let changed = Notification.Name("PaneFlowWorkspacesChanged")
  private let key = "PaneFlow.workspaces.v1"
  let preferences: UserDefaults
  init(_ preferences: UserDefaults = .standard) { self.preferences = preferences }
  private var records: [String: Data] {
    preferences.dictionary(forKey: key) as? [String: Data] ?? [:]
  }

  func snapshot() throws -> [String: Data] {
    guard let value = preferences.object(forKey: key) else { return [:] }
    guard let data = value as? [String: Data] else { throw WorkspaceError.invalid }
    return data
  }

  func commit(_ updated: [String: Data]) {
    guard updated != records else { return }
    preferences.set(updated, forKey: key)
    NotificationCenter.default.post(name: Self.changed, object: preferences)
  }

  var names: [String] {
    records.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  func load(_ name: String) throws -> SavedWorkspace {
    guard let payload = records[name] else { throw WorkspaceError.invalid }
    return try JSONDecoder().decode(SavedWorkspace.self, from: payload)
  }

  func save(_ workspace: SavedWorkspace, named name: String) throws {
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 64,
      name.rangeOfCharacter(from: .controlCharacters) == nil
    else { throw WorkspaceError.invalid }
    var updated = try snapshot()
    updated[name] = try JSONEncoder().encode(workspace)
    commit(updated)
  }

  func delete(_ name: String) {
    guard var updated = try? snapshot() else { return }
    updated.removeValue(forKey: name)
    commit(updated)
  }
}
