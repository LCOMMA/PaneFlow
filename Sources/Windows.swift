import AppKit
import ApplicationServices

/// Geometry is always in global AppKit points (bottom left), including on secondary displays.
struct ManagedWindow: Identifiable {
  let id: String
  let pid: pid_t
  let appName: String
  let title: String
  let icon: NSImage
  let frame: CGRect
  let element: AXUIElement
  let minimized: Bool
  let number: CGWindowID?
}

@MainActor
final class WindowEngine {
  var trusted: Bool { ScopedAccess.trusted }
  var onAccessRequest: (() -> Void)?
  func requestAccess() { onAccessRequest?() }

  #if LOCAL_ONLY
  func retireClosedWindows(_ now: TimeInterval) {}
  func list(includeMinimized: Bool = true) -> [ManagedWindow] { [] }
  func dockWindows(of app: NSRunningApplication, includeMinimized: Bool, dragging: Bool)
    -> [ManagedWindow] { [] }
  func hasFocus(in group: [ManagedWindow]) -> Bool { false }
  func focused() -> ManagedWindow? { nil }
  func at(_ point: CGPoint, titleBarHeight: CGFloat) -> ManagedWindow? { nil }
  func currentFrame(_ w: ManagedWindow) -> CGRect? { nil }
  func isMinimized(_ w: ManagedWindow) -> Bool? { nil }
  @discardableResult func setMinimized(_ w: ManagedWindow, _ minimized: Bool) -> Bool { false }
  func canArrange(_ w: ManagedWindow) -> Bool { false }
  @discardableResult func place(_ w: ManagedWindow, in rect: CGRect, focus: Bool = false) -> Bool { false }
  func focus(_ w: ManagedWindow) {}
  func raise(_ w: ManagedWindow) {}
  @discardableResult func closeWindow(_ w: ManagedWindow) -> Bool { false }
  #else
  private struct Surface {
    let pid: pid_t
    let number: CGWindowID
    let bounds: CGRect
    let order: Int
  }

  // WindowServer and AX use a top-left origin on the primary display.
  // NSScreen.main can be the display containing the focused window instead.
  private var top: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

  private func flip(_ rect: CGRect) -> CGRect {
    CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
  }

  /// Window metadata only. Never requests screen capture or reads pixels.
  private func surfaces() -> [Surface] {
    let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let rows = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
      return []
    }
    return rows.enumerated().compactMap { i, row in
      guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
        let number = row[kCGWindowNumber as String] as? CGWindowID,
        (row[kCGWindowLayer as String] as? Int) == 0,
        (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
        let bounds = row[kCGWindowBounds as String] as? [String: Any],
        let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
        rect.width > 1, rect.height > 1
      else { return nil }
      // Keep occluders for hit testing, without reading any window title.
      return Surface(pid: pid, number: number, bounds: rect, order: i)
    }
  }

  private func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard ScopedAccess.allows(element),
      AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  private func values(_ element: AXUIElement, _ keys: [String]) -> [AnyObject]? {
    var raw: CFArray?
    guard ScopedAccess.allows(element),
      AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &raw) == .success,
      let result = raw as? [AnyObject], result.count == keys.count
    else { return nil }
    return result
  }

  private func geometry(_ attributes: [AnyObject]) -> CGRect? {
    guard attributes.count >= 2,
      CFGetTypeID(attributes[0]) == AXValueGetTypeID(),
      CFGetTypeID(attributes[1]) == AXValueGetTypeID()
    else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(attributes[0] as! AXValue, .cgPoint, &point),
      AXValueGetValue(attributes[1] as! AXValue, .cgSize, &size),
      point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite,
      size.width > 1, size.height > 1
    else { return nil }
    return CGRect(origin: point, size: size)
  }

  private func close(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 2) -> Bool {
    abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
      && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
  }

  // CGWindowID cannot be obtained directly from AX via public APIs. Keep a
  // separate AX identity so coincident frames and minimized windows stay distinct.
  private var identities: [AXUIElement: String] = [:]
  private var staleChecks: [AXUIElement] = []
  private var lastSweep: TimeInterval = 0

  // Never discard a minimized or off-Space window merely because it is absent
  // from a filtered query. Probe at most one cached element per idle tick.
  func retireClosedWindows(_ now: TimeInterval) {
    guard identities.count > 32 else {
      staleChecks.removeAll()
      return
    }
    if staleChecks.isEmpty {
      guard now - lastSweep > 90 else { return }
      lastSweep = now
      staleChecks = Array(identities.keys)
    }
    guard let w = staleChecks.popLast(), identities[w] != nil else { return }
    var value: CFTypeRef?
    if !ScopedAccess.allows(w)
      || AXUIElementCopyAttributeValue(w, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    {
      identities.removeValue(forKey: w)
    }
  }

  private func windows(
    in app: NSRunningApplication, visible: [Surface],
    includeMinimized: Bool, allowOffscreen: Bool = false
  ) -> [(Int, ManagedWindow)] {
    let pid = app.processIdentifier
    guard pid > 0, pid != getpid(), app.activationPolicy == .regular,
      !app.isTerminated, allowOffscreen || !app.isHidden,
      allowOffscreen || includeMinimized || !visible.isEmpty, ScopedAccess.allows(pid: pid)
    else { return [] }
    let ax = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(ax, 0.16)
    guard let list = read(ax, kAXWindowsAttribute) as? [AXUIElement], !list.isEmpty else {
      return []
    }
    let appName = app.localizedName ?? app.bundleIdentifier ?? String(pid)
    let icon =
      app.icon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil) ?? NSImage()
    let keys = [
      kAXPositionAttribute, kAXSizeAttribute, kAXRoleAttribute, kAXSubroleAttribute,
      kAXMinimizedAttribute, "AXFullScreen",
    ]
    var remaining = visible
    var result = [(Int, ManagedWindow)]()
    var seen = Set<AXUIElement>()
    for w in list where seen.insert(w).inserted {
      guard ScopedAccess.allows(w, expectedPID: pid) else { continue }
      AXUIElementSetMessagingTimeout(w, 0.16)
      guard let a = values(w, keys), let bounds = geometry(a),
        a[2] as? String == kAXWindowRole,
        (a[3] as? String ?? kAXStandardWindowSubrole) == kAXStandardWindowSubrole,
        allowOffscreen || a[5] as? Bool != true
      else { continue }
      let minimized = a[4] as? Bool ?? false
      guard !minimized || includeMinimized else { continue }
      // AX and WindowServer both enumerate front to back. Keep a local ordinal
      // instead of querying document, tab or window titles to disambiguate.
      let label = "\(appName) · \(result.count + 1)"
      var match: Surface?
      if !minimized {
        let matches = remaining.filter { close($0.bounds, bounds, tolerance: 4) }
        if let surface = matches.first {
          match = surface
          remaining.removeAll { $0.number == surface.number }
        } else if !allowOffscreen {
          continue
        }
      }
      let id = identities[w] ?? "\(pid):\(UUID().uuidString)"
      identities[w] = id
      let item = ManagedWindow(
        id: id, pid: pid, appName: appName,
        title: label, icon: icon,
        frame: flip(bounds), element: w, minimized: minimized,
        number: match?.number)
      result.append((match?.order ?? Int.max, item))
    }
    return result
  }

  /// Normal windows on the current Space, front to back. Minimized windows
  /// listed by each application have no visible surface and follow the rest.
  func list(includeMinimized: Bool = true) -> [ManagedWindow] {
    guard trusted else { return [] }
    let byPID = Dictionary(grouping: surfaces(), by: { $0.pid })
    var pairs = [(Int, ManagedWindow)]()
    for app in NSWorkspace.shared.runningApplications {
      pairs += windows(
        in: app, visible: byPID[app.processIdentifier] ?? [],
        includeMinimized: includeMinimized)
    }
    let result = pairs.sorted { $0.0 < $1.0 }.map { $0.1 }
    // A filtered query must not invalidate minimized IDs needed by undo.
    if includeMinimized {
      let active = Set(result.map { $0.element })
      let live = Set(NSWorkspace.shared.runningApplications.map { $0.processIdentifier })
      identities = identities.filter { element, _ in
        if active.contains(element) { return true }
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success && live.contains(pid)
          && read(element, kAXRoleAttribute) != nil
      }
    }
    return result
  }

  /// Dock switcher only. Off-Space and full-screen windows can be focused
  /// when returned by AX, but are never offered to the layout engine.
  func dockWindows(of app: NSRunningApplication, includeMinimized: Bool, dragging: Bool)
    -> [ManagedWindow]
  {
    guard trusted, ScopedAccess.allows(pid: app.processIdentifier) else { return [] }
    return windows(
      in: app, visible: surfaces().filter { $0.pid == app.processIdentifier },
      includeMinimized: includeMinimized, allowOffscreen: !dragging
    )
    .sorted { $0.0 < $1.0 }.map { $0.1 }
  }

  private func focusTarget(in app: NSRunningApplication) -> AXUIElement? {
    guard ScopedAccess.allows(pid: app.processIdentifier) else { return nil }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.16)
    guard let target = read(ax, kAXFocusedWindowAttribute) ?? read(ax, kAXMainWindowAttribute),
      CFGetTypeID(target) == AXUIElementGetTypeID()
    else { return nil }
    let window = target as! AXUIElement
    guard ScopedAccess.allows(window, expectedPID: app.processIdentifier) else { return nil }
    return window
  }

  /// The divider already has a group and will independently verify its
  /// visible surfaces. No reason to enumerate every window a second time.
  func hasFocus(in group: [ManagedWindow]) -> Bool {
    guard trusted, let app = NSWorkspace.shared.frontmostApplication,
      app.processIdentifier != getpid(), let target = focusTarget(in: app)
    else { return false }
    return group.contains { $0.pid == app.processIdentifier && CFEqual($0.element, target) }
  }

  func focused() -> ManagedWindow? {
    guard trusted, let app = NSWorkspace.shared.frontmostApplication else { return nil }
    if app.processIdentifier == getpid() { return list(includeMinimized: false).first }
    guard let target = focusTarget(in: app) else { return nil }
    let candidates = windows(
      in: app, visible: surfaces().filter { $0.pid == app.processIdentifier },
      includeMinimized: false)
    return candidates.first { CFEqual($0.1.element, target) }?.1
  }

  /// Query only the frontmost process at this point. Never target an unrelated
  /// window behind an inaccessible window, dialog or full-screen app.
  func at(_ point: CGPoint, titleBarHeight: CGFloat) -> ManagedWindow? {
    guard trusted else { return nil }
    let all = surfaces()
    let quartz = CGPoint(x: point.x, y: top - point.y)
    // Ordinary clicks inside documents should never need an AX walk of
    // the app. Keep the same four-point slack as the AX/surface matching.
    guard let hit = all.first(where: { $0.bounds.contains(quartz) }),
      quartz.y - hit.bounds.minY <= titleBarHeight + 4,
      let app = NSRunningApplication(processIdentifier: hit.pid)
    else { return nil }
    let candidates = windows(
      in: app, visible: all.filter { $0.pid == hit.pid }, includeMinimized: false)
    guard let window = candidates.first(where: { $0.1.number == hit.number })?.1,
      point.y >= window.frame.maxY - titleBarHeight
    else { return nil }
    return window
  }

  private func permitted(_ w: ManagedWindow, allowFullScreen: Bool = false) -> Bool {
    guard trusted, ScopedAccess.allows(w.element, expectedPID: w.pid),
      read(w.element, kAXRoleAttribute) as? String == kAXWindowRole,
      allowFullScreen || read(w.element, "AXFullScreen") as? Bool != true
    else { return false }
    return true
  }

  func currentFrame(_ w: ManagedWindow) -> CGRect? {
    guard trusted, let a = values(w.element, [kAXPositionAttribute, kAXSizeAttribute]),
      let frame = geometry(a)
    else { return nil }
    return flip(frame)
  }

  func isMinimized(_ w: ManagedWindow) -> Bool? {
    guard trusted else { return nil }
    return read(w.element, kAXMinimizedAttribute) as? Bool
  }

  @discardableResult
  func setMinimized(_ w: ManagedWindow, _ minimized: Bool) -> Bool {
    guard permitted(w) else { return false }
    if read(w.element, kAXMinimizedAttribute) as? Bool == minimized { return true }
    return set(w, kAXMinimizedAttribute as CFString, minimized ? kCFBooleanTrue : kCFBooleanFalse)
  }

  func canArrange(_ w: ManagedWindow) -> Bool {
    permitted(w) && isMinimized(w) == false && writable(w, kAXSizeAttribute)
      && writable(w, kAXPositionAttribute)
  }
  private func writable(_ w: ManagedWindow, _ name: String) -> Bool {
    var flag = DarwinBoolean(false)
    return ScopedAccess.allows(w.element, expectedPID: w.pid)
      && AXUIElementIsAttributeSettable(w.element, name as CFString, &flag) == .success
      && flag.boolValue
  }

  @discardableResult private func set(_ w: ManagedWindow, _ key: CFString, _ value: CFTypeRef) -> Bool {
    guard ScopedAccess.allows(w.element, expectedPID: w.pid) else { return false }
    return AXUIElementSetAttributeValue(w.element, key, value) == .success
  }

  @discardableResult
  func place(_ w: ManagedWindow, in rect: CGRect, focus: Bool = false) -> Bool {
    guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width.isFinite,
      rect.size.height.isFinite,
      rect.size.width >= 2, rect.size.height >= 2,
      NSScreen.screens.contains(where: { $0.frame.intersects(rect) }),
      permitted(w), let old = currentFrame(w)
    else { return false }
    let goal = flip(rect)
    var point = CGPoint(x: goal.origin.x.rounded(), y: goal.origin.y.rounded())
    var size = CGSize(width: goal.width.rounded(), height: goal.height.rounded())
    let resize = abs(old.width - size.width) > 1 || abs(old.height - size.height) > 1
    guard writable(w, kAXPositionAttribute), !resize || writable(w, kAXSizeAttribute),
      let positionValue = AXValueCreate(.cgPoint, &point),
      let sizeValue = AXValueCreate(.cgSize, &size)
    else { return false }
    if read(w.element, kAXMinimizedAttribute) as? Bool == true && !setMinimized(w, false) {
      return false
    }
    // Shrinking first avoids screen-edge clamping. Apply the target size
    // again after a display change, then correct any position adjustment.
    let position = kAXPositionAttribute as CFString
    let dimension = kAXSizeAttribute as CFString
    if resize && (size.width < old.width || size.height < old.height) {
      set(w, dimension, sizeValue)
    }
    set(w, position, positionValue)
    if resize { set(w, dimension, sizeValue) }
    if let actual = currentFrame(w), !close(actual, rect) {
      set(w, position, positionValue)
    }
    if focus { self.focus(w) }
    guard let actual = currentFrame(w) else { return false }
    return close(actual, rect)
  }

  func focus(_ w: ManagedWindow) {
    guard permitted(w, allowFullScreen: true),
      let app = NSRunningApplication(processIdentifier: w.pid)
    else { return }
    if app.isHidden { app.unhide() }
    if read(w.element, kAXMinimizedAttribute) as? Bool == true && !setMinimized(w, false) { return }
    set(w, kAXMainAttribute as CFString, kCFBooleanTrue)
    guard ScopedAccess.allows(w.element, expectedPID: w.pid) else { return }
    app.activate(options: [])
    raise(w)
  }

  func raise(_ w: ManagedWindow) {
    guard ScopedAccess.allows(w.element, expectedPID: w.pid) else { return }
    AXUIElementPerformAction(w.element, kAXRaiseAction as CFString)
  }

  @discardableResult
  func closeWindow(_ w: ManagedWindow) -> Bool {
    guard permitted(w, allowFullScreen: true),
      let button = read(w.element, kAXCloseButtonAttribute),
      CFGetTypeID(button) == AXUIElementGetTypeID()
    else { return false }
    let target = button as! AXUIElement
    guard ScopedAccess.allows(target, expectedPID: w.pid) else { return false }
    return AXUIElementPerformAction(target, kAXPressAction as CFString) == .success
  }
  #endif
}
