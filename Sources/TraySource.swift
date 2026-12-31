import AppKit
import ApplicationServices
#if !LOCAL_ONLY
import ScreenCaptureKit
#endif

/// The icon's native AX element is the action target. Never synthesize a click
/// based on a stale screen coordinate, which could invoke an unrelated item.
struct TrayEntry: Identifiable {
  let id: String
  let pid: pid_t
  let title: String
  let detail: String
  let icon: NSImage
  let element: AXUIElement
  let frame: CGRect?
  let feature: TrayFeature?

  var hint: String {
    detail.isEmpty || title == detail ? title : title + "  ·  " + detail
  }
}

enum TraySource {
  #if LOCAL_ONLY
  @MainActor static func hovered(at point: CGPoint) -> (TrayFeature, CGRect)? { nil }
  @MainActor static func entries() async -> [TrayEntry] { [] }
  @MainActor static func iconImages(_ items: [TrayEntry], receive: @escaping (String, NSImage) -> Void) async {}
  #else
  private static func data(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard ScopedAccess.allows(element),
      AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  static func label(_ item: AXUIElement) -> String {
    let keys = [
      kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXIdentifierAttribute,
    ]
    // Each lookup crosses process boundaries, including on pointer hover.
    for key in keys {
      guard let raw = data(item, key) as? String else { continue }
      let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if !candidate.isEmpty { return candidate }
    }
    return ""
  }

  static func frame(_ item: AXUIElement) -> CGRect? {
    guard let a = data(item, kAXPositionAttribute), let b = data(item, kAXSizeAttribute),
      CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID()
    else { return nil }
    var origin = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(a as! AXValue, .cgPoint, &origin),
      AXValueGetValue(b as! AXValue, .cgSize, &size),
      size.width > 0, size.height > 0, size.width < 600, size.height < 100
    else { return nil }
    return CGRect(origin: origin, size: size)
  }

  @MainActor
  static func hovered(at point: CGPoint) -> (TrayFeature, CGRect)? {
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    guard let hit = ScopedAccess.hit(point, among: [
      "com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.ControlCenter",
      "com.apple.SystemUIServer",
    ]), data(hit, kAXRoleAttribute) as? String == kAXMenuBarItemRole
    else { return nil }
    let text = (data(hit, kAXIdentifierAttribute) as? String ?? "") + " " + label(hit)
    guard let type = TrayFeature.recognize(text), let frame = frame(hit) else { return nil }
    return (
      type, CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    )
  }

  private struct Raw: @unchecked Sendable {
    let pid: pid_t
    let element: AXUIElement
    let title: String
    let hint: String
    let frame: CGRect?
  }

  private static func extras(_ pid: pid_t) -> [Raw] {
    guard ScopedAccess.allows(pid: pid),
      let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return [] }
    // Third-party status labels can contain messages, account names or balances.
    // Use the app name and an ordinal instead of reading their accessibility text.
    let isSystem = ["com.apple.controlcenter", "com.apple.systemuiserver"].contains(bundle.lowercased())
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.09)
    guard let raw = data(app, kAXExtrasMenuBarAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID()
    else { return [] }
    let bar = raw as! AXUIElement
    guard ScopedAccess.allows(bar, expectedPID: pid) else { return [] }
    AXUIElementSetMessagingTimeout(bar, 0.09)
    guard let icons = data(bar, kAXChildrenAttribute) as? [AXUIElement] else { return [] }
    return icons.prefix(96).enumerated().compactMap { index, icon in
      guard !Task.isCancelled, ScopedAccess.allows(icon, expectedPID: pid) else { return nil }
      AXUIElementSetMessagingTimeout(icon, 0.09)
      guard data(icon, kAXRoleAttribute) as? String == kAXMenuBarItemRole else { return nil }
      return Raw(
        pid: pid, element: icon, title: isSystem ? label(icon) : (icons.count > 1 ? "#\(index + 1)" : ""),
        hint: isSystem ? (data(icon, kAXIdentifierAttribute) as? String ?? "") : "", frame: frame(icon))
    }
  }

  @MainActor
  static func entries() async -> [TrayEntry] {
    guard ScopedAccess.trusted else { return [] }
    let metadata =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    let statusLevel = CGWindowLevelForKey(.statusWindow)
    let owners = Set(
      metadata.compactMap { row -> pid_t? in
        guard row[kCGWindowLayer as String] as? Int32 == statusLevel else { return nil }
        return row[kCGWindowOwnerPID as String] as? pid_t
      })
    let apps = NSWorkspace.shared.runningApplications.filter { app in
      ScopedAccess.allows(pid: app.processIdentifier)
        && (owners.contains(app.processIdentifier) || app.activationPolicy != .prohibited
          || ["com.apple.controlcenter", "com.apple.systemuiserver"].contains(
            app.bundleIdentifier?.lowercased() ?? ""))
    }
    let pids = apps.map { $0.processIdentifier }
    // Keep unresponsive third-party menu extras off the main loop.
    let raw = await withTaskGroup(of: [Raw].self, returning: [Raw].self) { group in
      var result = [Raw]()
      var next = pids.makeIterator()
      for _ in 0..<6 {
        if let pid = next.next() { group.addTask { extras(pid) } }
      }
      for await items in group {
        if Task.isCancelled {
          group.cancelAll()
          break
        }
        result += items
        if let pid = next.next() { group.addTask { extras(pid) } }
      }
      return result
    }
    var list = [TrayEntry]()
    var seen = Set<AXUIElement>()
    for item in raw where seen.insert(item.element).inserted {
      guard ScopedAccess.allows(item.element, expectedPID: item.pid),
        let app = apps.first(where: { $0.processIdentifier == item.pid }), !app.isTerminated
      else { continue }
      let system = ["com.apple.controlcenter", "com.apple.systemuiserver"].contains(
        app.bundleIdentifier?.lowercased() ?? "")
      let feature = system ? TrayFeature.recognize(item.hint + " " + item.title) : nil
      let name = app.localizedName ?? app.bundleIdentifier ?? String(item.pid)
      let title = feature?.name ?? (system && !item.title.isEmpty ? item.title : name)
      let icon =
        feature.flatMap { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: title) }
        ?? app.icon ?? NSImage(
          systemSymbolName: "menubar.rectangle", accessibilityDescription: title) ?? NSImage()
      let id = "\(item.pid).\(CFHash(item.element)).\(list.count)"
      list.append(
        .init(
          id: id, pid: item.pid, title: title, detail: item.title,
          icon: icon, element: item.element, frame: item.frame, feature: feature))
    }
    return list.sorted { a, b in
      if a.frame?.minX != b.frame?.minX {
        return (a.frame?.minX ?? .infinity) < (b.frame?.minX ?? .infinity)
      }
      return a.title.localizedStandardCompare(b.title) == .orderedAscending
    }
  }

  @MainActor
  static func iconImages(_ items: [TrayEntry], receive: @escaping (String, NSImage) -> Void) async {
    guard items.contains(where: { ScopedAccess.allows($0.element, expectedPID: $0.pid) }),
      WindowScope.previewsEnabled && CGPreflightScreenCaptureAccess(),
      let content = try? await SCShareableContent.excludingDesktopWindows(
        true, onScreenWindowsOnly: true)
    else { return }
    let level = CGWindowLevelForKey(.statusWindow)
    for item in items {
      guard !Task.isCancelled else { return }
      guard let rect = item.frame, ScopedAccess.allows(item.element, expectedPID: item.pid) else { continue }
      let candidates = content.windows.filter {
        $0.owningApplication?.processID == item.pid && $0.windowLayer == level
          && abs($0.frame.midX - rect.midX) < 6 && abs($0.frame.midY - rect.midY) < 6
          && $0.frame.width < 180 && $0.frame.height < 70
      }
      guard candidates.count == 1, let source = candidates.first else { continue }
      let config = SCStreamConfiguration()
      config.width = max(2, Int(source.frame.width * 2))
      config.height = max(2, Int(source.frame.height * 2))
      config.showsCursor = false
      config.ignoreShadowsSingleWindow = true
      let filter = SCContentFilter(desktopIndependentWindow: source)
      if WindowScope.previewsEnabled && CGPreflightScreenCaptureAccess(), ScopedAccess.allows(item.element, expectedPID: item.pid),
        let image = try? await SCScreenshotManager.captureImage(
          contentFilter: filter, configuration: config),
        !Task.isCancelled, ScopedAccess.allows(item.element, expectedPID: item.pid),
        WindowScope.previewsEnabled && CGPreflightScreenCaptureAccess()
      {
        receive(item.id, NSImage(cgImage: image, size: .zero))
      }
    }
  }
  #endif
}
