import AppKit
import ApplicationServices

/// Resolve an item under the pointer without clipboard mutations, synthetic
/// keystrokes, or a prompt. Fall back to selection only for a deliberate shortcut.
@MainActor
enum DropFinder {
  private static func attr(_ item: AXUIElement, _ name: String) -> AnyObject? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(item, name as CFString, &result) == .success else {
      return nil
    }
    return result
  }

  private static func fileURL(_ raw: AnyObject?) -> URL? {
    let url: URL?
    if let u = raw as? URL {
      url = u
    } else if let string = raw as? String, string.hasPrefix("file://") {
      url = URL(string: string)
    } else {
      return nil
    }
    guard let u = url, u.isFileURL else { return nil }
    return u.standardizedFileURL
  }

  private static func direct(_ item: AXUIElement) -> URL? {
    if let u = fileURL(attr(item, kAXURLAttribute)) { return u }
    return fileURL(attr(item, kAXValueAttribute))
  }

  private static func related(_ element: AXUIElement, depth: Int) -> URL? {
    if let u = direct(element) { return u }
    guard depth > 0, let children = attr(element, kAXChildrenAttribute) as? [AXUIElement] else {
      return nil
    }
    for child in children.prefix(6) {
      if let url = related(child, depth: depth - 1) { return url }
    }
    return nil
  }

  private static func lookup(_ point: CGPoint) -> AXUIElement? {
    guard AXIsProcessTrusted(), let height = NSScreen.screens.first?.frame.maxY else { return nil }
    let system = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(system, 0.08)
    var item: AXUIElement?
    guard
      AXUIElementCopyElementAtPosition(system, Float(point.x), Float(height - point.y), &item)
        == .success,
      let element = item
    else { return nil }
    var pid: pid_t = 0
    guard AXUIElementGetPid(element, &pid) == .success,
      let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
      bundle == "com.apple.finder" || bundle == "com.apple.dock"
    else { return nil }
    AXUIElementSetMessagingTimeout(element, 0.08)
    return element
  }

  static func under(_ point: CGPoint) -> URL? {
    guard var node = lookup(point) else { return nil }
    var title: String?
    for _ in 0..<8 {
      let role = attr(node, kAXRoleAttribute) as? String ?? ""
      if role == kAXWindowRole {
        if let title = title, let base = fileURL(attr(node, kAXDocumentAttribute)) {
          let candidate = base.appendingPathComponent(title)
          if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        break
      }
      if ["AXList", "AXScrollArea", "AXOutline", "AXTable", "AXBrowser", "AXGroup"].contains(role) {
        if title == nil { break }
      } else {
        if let url = direct(node) { return url }
        if role == kAXRowRole || role == kAXCellRole {
          if let url = related(node, depth: 2) { return url }
        }
        if title == nil, ["AXStaticText", "AXImage", "AXButton", "AXTextField"].contains(role),
          let name = (attr(node, kAXTitleAttribute) as? String)
            ?? (attr(node, kAXValueAttribute) as? String),
          !name.isEmpty, !name.contains("/"), name != ".", name != ".."
        {
          title = name
        }
      }
      guard let raw = attr(node, kAXParentAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID()
      else { break }
      node = raw as! AXUIElement
    }
    return nil
  }

  static func selection(_ point: CGPoint) -> [URL] {
    let atPointer = under(point)
    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else {
      return atPointer.map { [$0] } ?? []
    }
    var selected = [URL]()
    if let finder = NSWorkspace.shared.frontmostApplication {
      let app = AXUIElementCreateApplication(finder.processIdentifier)
      AXUIElementSetMessagingTimeout(app, 0.12)
      if let raw = attr(app, kAXFocusedUIElementAttribute),
        CFGetTypeID(raw) == AXUIElementGetTypeID()
      {
        var item = raw as! AXUIElement
        for _ in 0..<6 {
          for attribute in [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute] {
            guard let rows = attr(item, attribute) as? [AXUIElement], !rows.isEmpty else {
              continue
            }
            let urls = rows.compactMap { related($0, depth: 2) }
            if urls.count == rows.count {
              selected = urls
              break
            }
          }
          if !selected.isEmpty { break }
          guard let raw = attr(item, kAXParentAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID()
          else { break }
          item = raw as! AXUIElement
        }
      }
    }
    if selected.isEmpty && atPointer == nil { selected = permittedSelection() }
    if let url = atPointer, !selected.contains(where: { $0.path == url.path }) { return [url] }
    return selected
  }

  private static func permittedSelection() -> [URL] {
    let descriptor = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
    defer { withExtendedLifetime(descriptor) {} }
    guard let target = descriptor.aeDesc,
      AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, false) == noErr
    else { return [] }
    let script = NSAppleScript(
      source: """
        tell application "Finder"
            set paths to {}
            repeat with itemRef in (selection as alias list)
                set end of paths to POSIX path of itemRef
            end repeat
            return paths
        end tell
        """)
    var error: NSDictionary?
    guard let result = script?.executeAndReturnError(&error), error == nil, result.numberOfItems > 0
    else { return [] }
    return (1...result.numberOfItems).compactMap {
      guard let s = result.atIndex($0)?.stringValue, s.hasPrefix("/") else { return nil }
      return URL(fileURLWithPath: s)
    }
  }
}
