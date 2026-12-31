import AppKit
import Foundation

@main struct PermissionTests {
  @MainActor static func main() {
    let name = "org.paneflow.PrivacyTests.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: name)!
    defer { prefs.removePersistentDomain(forName: name) }
    let id = "org.example.WindowEditor"
    let bad = ["", " ", "org.paneflow.Mac", "org.paneflow.Mac.Local", "*", "org.example.*",
               "org.example\n", "org.ex..ample", ".org.example", "org.example.", "x/y",
               String(repeating: "x", count: 256)]
    for value in bad {
      precondition(!WindowScope.valid(value))
      WindowScope.set(value, enabled: true, in: prefs)
    }
    precondition(WindowScope.targets(in: prefs).isEmpty)
    WindowScope.set(id, enabled: true, in: prefs)
    WindowScope.set(id, enabled: true, in: prefs)
    #if LOCAL_ONLY
    precondition(WindowScope.isLocal && !WindowScope.previewsEnabled)
    precondition(WindowScope.targets(in: prefs).isEmpty && !ScopedAccess.trusted)
    precondition(!ScopedAccess.supportsTargets)
    #else
    precondition(WindowScope.targets(in: prefs) == [id] && !WindowScope.isLocal)
    let shortcut = ActionShortcut()
    precondition(shortcut.configure(0) { fatalError() })
    precondition(!shortcut.configure(99) { fatalError() })
    shortcut.stop()
    #if PF_TARGET_AX
    if #available(macOS 27.3, *) { precondition(ScopedAccess.supportsTargets) }
    #else
    if #available(macOS 27.3, *) { precondition(ScopedAccess.requiresNewSDK) }
    #endif
    #endif
    WindowScope.set(id, enabled: false, in: prefs)
    precondition(WindowScope.targets(in: prefs).isEmpty)
    // Denied inputs are checked before invoking any system permission API.
    let absent = "org.example.unlisted.\(UUID().uuidString)"
    precondition(!ScopedAccess.allows(bundleID: absent))
    precondition(!ScopedAccess.allows(pid: -1) && !ScopedAccess.allows(pid: getpid()))
    precondition(!ScopedAccess.allows(bundleID: "*"))
    print("PASS scope defaults, identifiers, separation, removal, and denied targets")
  }
}
