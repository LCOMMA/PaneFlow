import AppKit
import SwiftUI

extension FlowApp {
  /// Draw the real settings offscreen. No application discovery, permission
  /// requests, screen capture, or access to the user's personal files.
  func localCheck() {
    let d = UserDefaults.standard
    // Never change persistent user preferences in diagnostic mode, even if
    // a precondition fails or a test process is killed mid-render.
    let domain = UserDefaults.argumentDomain
    let pages = WindowScope.isLocal ? [0,2,5,6,7] : Array(0...8)
    let saved = d.volatileDomain(forName: domain)
    var temporary = saved
    for k in [
      "trayOn", "trayDivider", "trayMeetings", "trayPlayer.com.apple.Music",
      "trayPlayer.com.spotify.client",
    ] {
      temporary[k] = false
    }
    defer { d.setVolatileDomain(saved, forName: domain) }
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    do {
      try fm.createDirectory(at: temp, withIntermediateDirectories: true)
      let suite = UUID().uuidString
      let history = UserDefaults(suiteName: suite)!
      defer { history.removePersistentDomain(forName: suite) }
      history.set(["fixture"], forKey: "dropRecent")
      history.set("fixture", forKey: "dropType.png")
      history.set("untouched", forKey: "testFlag")
      DropNavigator.clearUnusedHistory(in: history)
      precondition(history.object(forKey: "dropRecent") == nil && history.object(forKey: "dropType.png") == nil)
      precondition(history.string(forKey: "testFlag") == "untouched")
      let src = temp.appendingPathComponent("report.txt")
      let dest = temp.appendingPathComponent("Copies")
      try Data("one".utf8).write(to: src)
      let a = try LandingLibrary.collect(src, move: false, into: dest)
      let b = try LandingLibrary.collect(src, move: false, into: dest)
      let c = try LandingLibrary.collect(src, move: true, into: dest)
      precondition(a != b && b != c && a != c)
      precondition(LandingLibrary.owns(a, in: dest))
      precondition(!LandingLibrary.owns(a, in: temp))
      let alias = dest.appendingPathComponent("alias.txt")
      try fm.createSymbolicLink(at: alias, withDestinationURL: a)
      precondition(!LandingLibrary.owns(alias, in: dest))
      let list = LandingLibrary.files(dest)
      precondition(list.count == 3 && !fm.fileExists(atPath: src.path))
      var base = ShelfBaseline()
      precondition(base.changes(nil).isEmpty)
      precondition(base.changes([list[0]]).isEmpty)
      precondition(base.changes(list).isEmpty)
      precondition(base.changes(list).count == 2)
      for f in list { base.acknowledge(f.url) }
      precondition(base.changes(list).isEmpty)
      precondition(base.changes(nil).isEmpty)
      precondition(base.changes(list).isEmpty && base.changes(list).isEmpty)
      precondition(LandingLibrary.listing(src) == nil)
      let pixels = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
      )!
      let fixture = pixels.representation(using: .tiff, properties: [:])!
      let out = try LandingLibrary.saveClipboardImage(fixture, into: dest)
      let decoded = NSBitmapImageRep(data: try Data(contentsOf: out))
      precondition(
        decoded?.pixelsWide == 3 && decoded?.pixelsHigh == 4 && out.pathExtension == "png")
      precondition(LandingLibrary.files(dest).count == 4 && !fm.fileExists(atPath: src.path))
    } catch { fatalError("Shelf test failed: \(error)") }
    let extended = ProcessInfo.processInfo.environment["PANEFLOW_TEST_EXTENDED"] == "1"
    let options: [(String, CGFloat, CGFloat, Bool, Bool)] = [
      ("", 814, 594, false, false), ("-compact", 750, 520, false, true),
      ("-dark", 750, 520, true, false), ("-wide", 1040, 760, true, true),
    ]
    for (suffix, width, height, dark, withAccess) in options.prefix(extended ? 4 : 1) {
      // A view-model flag simulates permission-dependent UI. AX permissions stay untouched.
      self.trusted = withAccess && !WindowScope.isLocal
      for lang in ["zh-Hans", "en"] {
        temporary["language"] = lang
        d.setVolatileDomain(temporary, forName: domain)
        precondition(PF("zh-Hans", "en") == lang && !d.bool(forKey: "trayOn"))
        for page in pages {
          autoreleasepool {
            self.pane = page
            let v = NSHostingView(
              rootView: Preferences(app: self).frame(width: width, height: height))
            let w = NSWindow(
              contentRect: CGRect(x: 0, y: 0, width: width, height: height),
              styleMask: [.borderless],
              backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.isReleasedWhenClosed = false
            w.contentView = v
            v.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.07))
            v.layoutSubtreeIfNeeded()
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else {
              fatalError("No render context")
            }
            v.cacheDisplay(in: v.bounds, to: rep)
            precondition(rep.pixelsWide >= Int(width) && rep.pixelsHigh >= Int(height))
            if let out = ProcessInfo.processInfo.environment["PANEFLOW_TEST_OUTPUT"],
              let png = rep.representation(using: .png, properties: [:])
            {
              let url = URL(fileURLWithPath: out).appendingPathComponent(
                "\(lang)-\(page)\(suffix).png")
              try? png.write(to: url, options: .atomic)
            }
            w.contentView = nil
            w.close()
          }
        }
      }
    }
    print("Shelf, clipboard, and \(pages.count * (extended ? 8 : 2)) localized settings renders passed.")
  }
}
