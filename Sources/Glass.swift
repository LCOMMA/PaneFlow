import AppKit

// Only an outline and a liquid neck are drawn. The actual window content stays
// in the owning process, so snapping works without screen recording.
final class GlassRim: NSView {
  var rects: [CGRect] = []
  var pair: (CGRect, CGRect, JoinEdge)?
  var tint: NSColor {
    UserDefaults.standard.integer(forKey: "look") == 3
      ? .systemTeal : .init(red: 1, green: 0.78, blue: 0.39, alpha: 1)
  }
  override func draw(_ dirtyRect: NSRect) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let halo = NSShadow()
    halo.shadowBlurRadius = 9
    halo.shadowOffset = .zero
    halo.shadowColor = tint.withAlphaComponent(0.64)
    halo.set()
    let colors = NSGradient(colors: [
      .white.withAlphaComponent(0.78), tint.withAlphaComponent(0.91),
      .white.withAlphaComponent(0.86),
    ])!
    for r in rects {
      let a = r.insetBy(dx: -1.5, dy: -1.5)
      let rim = NSBezierPath(roundedRect: a, xRadius: 15, yRadius: 15)
      rim.append(
        NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12).reversed)
      colors.draw(in: rim, angle: 72)
    }
    guard let (a, b, side) = pair else { return }
    let vert = side == .left || side == .right
    let first = (side == .right || side == .top) ? a : b
    let second = first == a ? b : a
    let start = vert ? first.maxX : first.maxY
    let end = vert ? second.minX : second.minY
    let high = vert ? min(a.maxY, b.maxY) : min(a.maxX, b.maxX)
    let low = vert ? max(a.minY, b.minY) : max(a.minX, b.minX)
    let mid = (low + high) / 2
    let space = end - start
    guard space > 0, high > low + 18 else { return }
    let radius = min((high - low) * 0.44, max(26, 90 - space * 0.56))
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { vert ? .init(x: x, y: y) : .init(x: y, y: x) }
    let neck = NSBezierPath()
    for sign in [CGFloat(-1), 1] {
      let x = sign < 0 ? start : end
      let w = min(17, space * 0.45) * (-sign)
      let h = mid - radius
      let t = mid + radius
      neck.move(to: p(x, h))
      neck.curve(
        to: p(x + w, mid), controlPoint1: p(x, h + radius * 0.52),
        controlPoint2: p(x + w, mid - radius * 0.84))
      neck.curve(
        to: p(x, t), controlPoint1: p(x + w, mid + radius * 0.84),
        controlPoint2: p(x, t - radius * 0.52))
      neck.close()
    }
    if space < 40 {
      neck.removeAllPoints()
      neck.move(to: p(start, mid - radius))
      neck.curve(
        to: p(end, mid - radius), controlPoint1: p(start, mid - radius + space * 0.88),
        controlPoint2: p(end, mid - radius + space * 0.88))
      neck.line(to: p(end, mid + radius))
      neck.curve(
        to: p(start, mid + radius), controlPoint1: p(end, mid + radius - space * 0.88),
        controlPoint2: p(start, mid + radius - space * 0.88))
      neck.close()
    }
    NSGradient(starting: tint.withAlphaComponent(0.45), ending: .white.withAlphaComponent(0.21))?
      .draw(in: neck, angle: 38)
    NSColor.white.withAlphaComponent(0.7).setStroke()
    neck.lineWidth = 1.3
    neck.stroke()
  }
}

@MainActor final class GlassOverlay {
  private let panel = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private let rim = GlassRim()
  private var generation = 0
  init() {
    panel.level = .floating
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
    panel.animationBehavior = .none
    panel.contentView = rim
  }
  func show(_ rects: [CGRect], pair: (CGRect, CGRect, JoinEdge)? = nil) {
    guard !rects.isEmpty, rects.allSatisfy({ !$0.isEmpty && !$0.isInfinite }) else {
      hide()
      return
    }
    let frame = rects.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -14, dy: -14).integral
    guard frame.width.isFinite, frame.height.isFinite, frame.width * frame.height <= 48_000_000
    else {
      hide()
      return
    }
    func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -frame.minX, dy: -frame.minY) }
    generation += 1
    if panel.frame != frame { panel.setFrame(frame, display: false) }
    rim.rects = rects.map(local)
    rim.pair = pair.map { (local($0.0), local($0.1), $0.2) }
    rim.needsDisplay = true
    panel.alphaValue = 1
    if !panel.isVisible { panel.orderFrontRegardless() }
  }
  func hide(_ fade: Bool = false) {
    guard panel.isVisible else { return }
    generation += 1
    let token = generation
    if !fade || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      panel.orderOut(nil)
      return
    }
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.22
      self.panel.animator().alphaValue = 0
    } completionHandler: { [weak self] in
      Task { @MainActor in if let self, token == self.generation { self.panel.orderOut(nil) } }
    }
  }
}

final class GripView: NSView {
  var vertical = true
  var hovered = false
  var callback: ((NSEvent.EventType, CGPoint) -> Void)?
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() {
    addCursorRect(bounds, cursor: vertical ? .resizeLeftRight : .resizeUpDown)
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways], owner: self))
  }
  override func mouseEntered(with event: NSEvent) {
    hovered = true
    needsDisplay = true
  }
  override func mouseExited(with event: NSEvent) {
    hovered = false
    needsDisplay = true
  }
  override func mouseDown(with event: NSEvent) { callback?(.leftMouseDown, NSEvent.mouseLocation) }
  override func mouseDragged(with event: NSEvent) {
    callback?(.leftMouseDragged, NSEvent.mouseLocation)
  }
  override func mouseUp(with event: NSEvent) { callback?(.leftMouseUp, NSEvent.mouseLocation) }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.white.withAlphaComponent(hovered ? 0.25 : 0.03).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
    let r =
      vertical
      ? CGRect(x: bounds.midX - 1.5, y: bounds.midY - 18, width: 3, height: 36)
      : CGRect(x: bounds.midX - 18, y: bounds.midY - 1.5, width: 36, height: 3)
    NSColor.black.withAlphaComponent(0.2).setFill()
    NSBezierPath(roundedRect: r.insetBy(dx: -0.75, dy: -0.75), xRadius: 2.4, yRadius: 2.4).fill()
    NSColor.white.withAlphaComponent(hovered ? 1 : 0.66).setFill()
    NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
  }
}
@MainActor final class GlassDivider {
  let panel: NSPanel
  let grip = GripView()
  init(_ seam: Seam, callback: @escaping (NSEvent.EventType, CGPoint) -> Void) {
    panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hidesOnDeactivate = false
    panel.hasShadow = false
    panel.level = .floating
    panel.collectionBehavior = [.ignoresCycle, .transient]
    grip.vertical = seam.vertical
    grip.callback = callback
    panel.contentView = grip
    move(seam)
    panel.orderFrontRegardless()
  }
  func move(_ seam: Seam) {
    let r = seam.frame
    // Keep the entire interactive panel inside the gutter. An 8-point
    // overlay on a 4-point gap would steal both windows' resize edges.
    let size = min(8, seam.vertical ? r.width : r.height)
    guard size > 0 else {
      panel.ignoresMouseEvents = true
      panel.alphaValue = 0
      return
    }
    panel.ignoresMouseEvents = false
    panel.alphaValue = 1
    let f =
      seam.vertical
      ? CGRect(x: r.midX - size / 2, y: r.minY + 3, width: size, height: max(1, r.height - 6))
      : CGRect(x: r.minX + 3, y: r.midY - size / 2, width: max(1, r.width - 6), height: size)
    if panel.frame != f { panel.setFrame(f, display: true) }
  }
  func close() {
    grip.callback = nil
    panel.orderOut(nil)
  }
}
