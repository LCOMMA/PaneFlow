import Foundation

/// Monitor identity and placement stay on this Mac. Only a layout's contents
/// can be exchanged by LayoutSync.
struct DisplayRule: Identifiable, Codable, Equatable {
  let setup: [String]
  let target: String
  let workspace: String
  let displayName: String
  var id: String { setup.sorted().joined(separator: "|") }
  init?(setup: [String], target: String, workspace: String, displayName: String) {
    guard !setup.isEmpty, !setup.contains(""), Set(setup).count == setup.count,
      setup.contains(target), !workspace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    self.setup = setup.sorted()
    self.target = target
    self.workspace = workspace
    self.displayName = displayName
  }
  func matches(_ screens: [String]) -> Bool {
    !screens.isEmpty && screens.sorted() == setup && Set(screens).count == screens.count
      && screens.contains(target)
  }
}

/// Ignore transient zero-display events, topology order changes, and rapid
/// reconnects to the same setup. A deliberate user window move wins.
struct DisplayGate {
  private(set) var settled: [String]?
  private var candidate: [String]?
  private var changedAt: TimeInterval = 0
  var pending: Bool { candidate != nil }
  mutating func reset(_ ids: [String]) {
    candidate = nil
    settled = ids.isEmpty ? nil : ids.sorted()
  }
  mutating func poll(
    ids: [String], time: TimeInterval, enabled: Bool, busy: Bool,
    lastInteraction: TimeInterval
  ) -> Bool {
    let known = ids.sorted()
    guard !ids.isEmpty, !known.contains(""), Set(ids).count == ids.count else {
      candidate = nil
      return false
    }
    guard enabled, settled != nil else {
      reset(ids)
      return false
    }
    guard known != settled else {
      candidate = nil
      return false
    }
    guard candidate == known else {
      candidate = known
      changedAt = time
      return false
    }
    if lastInteraction > changedAt || time - changedAt > 12 {
      reset(ids)
      return false
    }
    guard time - changedAt >= 1.6, !busy else { return false }
    reset(ids)
    return true
  }
}
