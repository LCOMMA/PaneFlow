import Foundation

/// Local policy is an additional restriction. An entry never confers OS access.
enum WindowScope {
  private static let key = "windowTargets.v1"
  static var isLocal: Bool {
    #if LOCAL_ONLY
    true
    #else
    false
    #endif
  }
  static var previewsEnabled: Bool {
    !isLocal && UserDefaults.standard.bool(forKey: "screenPreviews.v1")
  }
  static func valid(_ id: String) -> Bool {
    guard !id.isEmpty, id.utf8.count <= 255, id != "org.paneflow.Mac", id != "org.paneflow.Mac.Local",
      id.first != ".", id.last != ".", !id.contains("..") else { return false }
    return id.utf8.allSatisfy { b in
      (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) || b == 45 || b == 46
    }
  }
  static func targets(in prefs: UserDefaults = .standard) -> [String] {
    guard !isLocal else { return [] }
    return Set((prefs.stringArray(forKey: key) ?? []).filter(valid)).sorted()
  }
  static func includes(_ bundleID: String) -> Bool { targets().contains(bundleID) }
  static var hasTargets: Bool { !targets().isEmpty }
  static func set(_ id: String, enabled: Bool, in prefs: UserDefaults = .standard) {
    guard !isLocal, valid(id) else { return }
    var selected = Set(targets(in: prefs))
    if enabled { selected.insert(id) } else { selected.remove(id) }
    prefs.set(selected.sorted(), forKey: key)
  }
}
