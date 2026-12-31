import AppKit
import ApplicationServices

/// A positive result is advisory and short-lived. Never remember a system grant.
/// A broad grant left by an older build does not bypass the user's application list.
enum ScopedAccess {
  static var supportsTargets: Bool {
    #if PF_TARGET_AX && !LOCAL_ONLY
    if #available(macOS 27.3, *) { return true }
    #endif
    return false
  }

  static var requiresNewSDK: Bool {
    #if !PF_TARGET_AX && !LOCAL_ONLY
    if #available(macOS 27.3, *) { return true }
    #endif
    return false
  }

  /// Coarse UI hint only. Every operation checks its actual target below.
  static var trusted: Bool {
    #if LOCAL_ONLY
    return false
    #else
    guard !requiresNewSDK, WindowScope.hasTargets else { return false }
    if #available(macOS 27.3, *) {
      return WindowScope.targets().contains { allows(bundleID: $0) }
    }
    return AXIsProcessTrusted()
    #endif
  }

  static func allows(bundleID: String) -> Bool {
    #if LOCAL_ONLY
    return false
    #else
    return check(bundleID, prompt: false)
    #endif
  }

  /// Only call from an explicit action on a single selected app. The result
  /// describes the state before an asynchronous system prompt completes.
  @discardableResult static func request(bundleID: String) -> Bool {
    #if LOCAL_ONLY
    return false
    #else
    return check(bundleID, prompt: true)
    #endif
  }

  #if !LOCAL_ONLY
  private static func check(_ id: String, prompt: Bool) -> Bool {
    guard WindowScope.includes(id), id != Bundle.main.bundleIdentifier else { return false }
    if #available(macOS 27.3, *) {
      #if PF_TARGET_AX
      guard id != (kAXTrustedCheckTargetAllApplications as String) else { return false }
      let key = kAXTrustedCheckOptionTargetBundleIdentifier as String
      let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
      return AXIsProcessTrustedWithOptions([key: id, promptKey: prompt] as CFDictionary)
      #else
      // Never fall back to the all-apps query on a per-app OS.
      return false
      #endif
    }
    // Older macOS versions have one system switch. Never request it implicitly.
    return AXIsProcessTrusted()
  }
  #endif

  static func allows(pid: pid_t) -> Bool {
    #if LOCAL_ONLY
    return false
    #else
    guard pid > 0, pid != getpid(), let app = NSRunningApplication(processIdentifier: pid),
      !app.isTerminated, let id = app.bundleIdentifier else { return false }
    return allows(bundleID: id)
    #endif
  }

  static func allows(_ element: AXUIElement, expectedPID: pid_t? = nil) -> Bool {
    #if LOCAL_ONLY
    return false
    #else
    var pid: pid_t = 0
    return AXUIElementGetPid(element, &pid) == .success
      && (expectedPID == nil || expectedPID == pid) && allows(pid: pid)
    #endif
  }

  #if !LOCAL_ONLY
  /// Hit-test an approved application, never a system-wide AX object.
  /// Reject a foreign element even when returned by an approved application.
  @MainActor static func hit(_ point: CGPoint, among bundles: [String]) -> AXUIElement? {
    guard let top = NSScreen.screens.first?.frame.maxY else { return nil }
    for id in bundles where WindowScope.includes(id) {
      for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
        let pid = app.processIdentifier
        guard app.bundleIdentifier == id, !app.isTerminated, allows(pid: pid) else { continue }
        let target = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(target, 0.08)
        var result: AXUIElement?
        guard AXUIElementCopyElementAtPosition(target, Float(point.x), Float(top - point.y), &result)
          == .success, let item = result, allows(item, expectedPID: pid)
        else { continue }
        AXUIElementSetMessagingTimeout(item, 0.08)
        return item
      }
    }
    return nil
  }
  #endif
}
