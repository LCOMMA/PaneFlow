import Foundation

#if canImport(CoreGraphics)
  import CoreGraphics
#endif

enum JoinEdge: String, CaseIterable { case left, right, top, bottom }

/// A vertical divider separates left/right panes. A horizontal divider puts
/// the first pane at the top, even though the AppKit y axis points up.
indirect enum TileTree: Equatable {
  case leaf(String)
  case split(vertical: Bool, ratio: CGFloat, first: TileTree, second: TileTree)
}

struct Seam: Equatable {
  let path: [Bool]  // false = first child, true = second
  let frame: CGRect  // actual gap; the caller can expand the hit region
  let vertical: Bool
}

struct LayoutGroup: Equatable {
  var tree: TileTree
  var frame: CGRect
  var gap: CGFloat
  var minimumSizes: [String: CGSize]

  init(tree: TileTree, frame: CGRect, gap: CGFloat) {
    self.init(tree: tree, frame: frame, gap: gap, minimumSizes: [:])
  }

  init(tree: TileTree, frame: CGRect, gap: CGFloat, minimumSizes: [String: CGSize]) {
    self.tree = tree
    self.frame = frame
    self.gap = gap
    self.minimumSizes = minimumSizes
  }

  var ids: [String] { tree.leaves }
  var minimumSize: CGSize { minimum(tree) }
  var frames: [String: CGRect] { layout().windows }
  var seams: [Seam] { layout().dividers }

  /// Attach to one leaf. An outside edge grows the group; an inside edge
  /// reuses the receiving pane. Only grow past an interior edge if needed
  /// to respect the apps' minimum sizes.
  func joined(_ other: LayoutGroup, to target: String, edge: JoinEdge, within screen: CGRect)
    -> LayoutGroup?
  {
    let all = ids + other.ids
    guard frame.isUsable, other.frame.isUsable, screen.isUsable,
      Set(all).count == all.count, let destination = frames[target]
    else { return nil }

    let vertical = edge == .left || edge == .right
    let before = edge == .left || edge == .top
    let outer: Bool
    switch edge {
    case .left: outer = abs(destination.minX - frame.minX) < 0.01
    case .right: outer = abs(destination.maxX - frame.maxX) < 0.01
    case .top: outer = abs(destination.maxY - frame.maxY) < 0.01
    case .bottom: outer = abs(destination.minY - frame.minY) < 0.01
    }
    let incoming = other.frame.span(vertical)
    let previous = destination.span(vertical)
    let grow = outer ? incoming + spacing : 0
    // Start a new row/column in a composite layout with balanced cells.
    // For a pair retain the proportions the user gave the two windows.
    let ratio: CGFloat =
      ids.count == 1 ? (before ? incoming : previous) / (previous + incoming) : 0.5
    let insert = TileTree.split(
      vertical: vertical, ratio: ratio,
      first: before ? other.tree : .leaf(target),
      second: before ? .leaf(target) : other.tree)
    var next = self
    next.minimumSizes.merge(other.minimumSizes) { _, new in new }
    next.tree = tree.replacing(target, with: insert)
    let minSize = next.minimumSize
    guard minSize.width <= screen.width, minSize.height <= screen.height else { return nil }

    let width = min(screen.width, max(minSize.width, frame.width + (vertical ? grow : 0)))
    let height = min(screen.height, max(minSize.height, frame.height + (vertical ? 0 : grow)))
    let x = edge == .left ? frame.maxX - width : frame.minX
    let y = edge == .top ? frame.minY : frame.maxY - height
    next.frame = CGRect(x: x, y: y, width: width, height: height).confined(to: screen)

    // If we extend an existing row, don't expand its unrelated siblings.
    // Change their parent's ratio to keep the unaffected pane the same size.
    if frame.size != next.frame.size {
      func preserve(_ node: TileTree, _ oldRect: CGRect, _ newRect: CGRect) -> TileTree {
        guard case .split(let axis, let oldRatio, let left, let right) = node else { return insert }
        let oldParts = parts(
          of: oldRect, vertical: axis, ratio: oldRatio, first: left, second: right)
        let inLeft = left.contains(target)
        let newSpan = newRect.span(axis) - spacing
        let fixed = (inLeft ? oldParts.second : oldParts.first).span(axis)
        let adjusted: CGFloat
        if newSpan > 0, oldRect.span(axis) != newRect.span(axis) {
          adjusted = bounded(inLeft ? 1 - fixed / newSpan : fixed / newSpan, 0, 1)
        } else {
          adjusted = oldRatio
        }
        let expandedLeft = inLeft ? left.replacing(target, with: insert) : left
        let expandedRight = inLeft ? right : right.replacing(target, with: insert)
        let allocated = next.parts(
          of: newRect, vertical: axis, ratio: adjusted,
          first: expandedLeft, second: expandedRight)
        return .split(
          vertical: axis, ratio: adjusted,
          first: inLeft ? preserve(left, oldParts.first, allocated.first) : left,
          second: inLeft ? right : preserve(right, oldParts.second, allocated.second))
      }
      next.tree = preserve(tree, frame, next.frame)
    }
    return next
  }

  /// The pointer controls the centerline of the gap. Use the local bounds
  /// of this split, never the screen or the enclosing group's full bounds.
  func resized(_ seam: Seam, to point: CGPoint) -> LayoutGroup {
    guard point.x.isFinite, point.y.isFinite else { return self }
    func update(_ node: TileTree, _ rect: CGRect, _ depth: Int) -> TileTree {
      guard case .split(let axis, let ratio, let first, let second) = node else { return node }
      if depth == seam.path.count {
        guard axis == seam.vertical else { return node }
        let available = rect.span(axis) - spacing
        guard available > 0 else { return node }
        let distance = axis ? point.x - rect.minX : rect.maxY - point.y
        let start = minimum(first).span(axis)
        let end = available - minimum(second).span(axis)
        guard end >= start else { return node }
        let position = bounded((distance - spacing / 2).rounded(), start, end)
        return .split(vertical: axis, ratio: position / available, first: first, second: second)
      }
      let p = parts(of: rect, vertical: axis, ratio: ratio, first: first, second: second)
      let descendRight = seam.path[depth]
      return .split(
        vertical: axis, ratio: ratio,
        first: descendRight ? first : update(first, p.first, depth + 1),
        second: descendRight ? update(second, p.second, depth + 1) : second)
    }
    var next = self
    next.tree = update(tree, frame, 0)
    return next
  }

  /// Collapse the deleted pane's parent and give its sibling the whole cell.
  func removing(_ id: String) -> LayoutGroup? {
    guard let result = tree.removing(id) else { return nil }
    var next = self
    next.tree = result
    next.minimumSizes.removeValue(forKey: id)
    return next
  }

  func translated(by delta: CGPoint, within screen: CGRect) -> LayoutGroup {
    guard screen.isUsable, frame.isUsable, delta.x.isFinite, delta.y.isFinite else { return self }
    var next = self
    next.frame = frame.offsetBy(dx: delta.x, dy: delta.y).confined(to: screen)
    return next
  }

  private var spacing: CGFloat { gap.isFinite ? max(0, gap) : 0 }

  private func minimum(_ node: TileTree) -> CGSize {
    switch node {
    case .leaf(let id):
      let value = minimumSizes[id] ?? CGSize(width: 180, height: 110)
      return CGSize(
        width: value.width.isFinite ? max(1, value.width) : 180,
        height: value.height.isFinite ? max(1, value.height) : 110)
    case .split(let axis, _, let first, let second):
      let a = minimum(first)
      let b = minimum(second)
      return axis
        ? CGSize(width: a.width + spacing + b.width, height: max(a.height, b.height))
        : CGSize(width: max(a.width, b.width), height: a.height + spacing + b.height)
    }
  }

  private func parts(
    of r: CGRect, vertical: Bool, ratio: CGFloat, first: TileTree, second: TileTree
  )
    -> (first: CGRect, seam: CGRect, second: CGRect)
  {
    let a = minimum(first).span(vertical)
    let b = minimum(second).span(vertical)
    let span = r.span(vertical)
    // A restored layout might now be on a smaller display. Compress the
    // gap before compressing panes, never yielding a negative rectangle.
    let gutter = min(spacing, max(0, span - a - b))
    let usable = span - gutter
    let desired = (usable * (ratio.isFinite ? bounded(ratio, 0, 1) : 0.5)).rounded()
    let n = usable >= a + b ? bounded(desired, a, usable - b) : usable * a / (a + b)
    let rest = max(0, usable - n)
    if vertical {
      return (
        CGRect(x: r.minX, y: r.minY, width: n, height: r.height),
        CGRect(x: r.minX + n, y: r.minY, width: gutter, height: r.height),
        CGRect(x: r.minX + n + gutter, y: r.minY, width: rest, height: r.height)
      )
    }
    return (
      CGRect(x: r.minX, y: r.maxY - n, width: r.width, height: n),
      CGRect(x: r.minX, y: r.minY + rest, width: r.width, height: gutter),
      CGRect(x: r.minX, y: r.minY, width: r.width, height: rest)
    )
  }

  private func layout() -> (windows: [String: CGRect], dividers: [Seam]) {
    var windows: [String: CGRect] = [:]
    var dividers: [Seam] = []
    func visit(_ node: TileTree, _ rect: CGRect, _ path: [Bool]) {
      switch node {
      case .leaf(let id): windows[id] = rect
      case .split(let axis, let ratio, let first, let second):
        let p = parts(of: rect, vertical: axis, ratio: ratio, first: first, second: second)
        dividers.append(Seam(path: path, frame: p.seam, vertical: axis))
        visit(first, p.first, path + [false])
        visit(second, p.second, path + [true])
      }
    }
    if frame.isUsable { visit(tree, frame, []) }
    return (windows, dividers)
  }
}

extension TileTree {
  fileprivate var leaves: [String] {
    switch self {
    case .leaf(let id): return [id]
    case .split(_, _, let first, let second): return first.leaves + second.leaves
    }
  }

  fileprivate func contains(_ id: String) -> Bool {
    switch self {
    case .leaf(let key): return id == key
    case .split(_, _, let first, let second): return first.contains(id) || second.contains(id)
    }
  }

  fileprivate func replacing(_ id: String, with replacement: TileTree) -> TileTree {
    switch self {
    case .leaf(let key): return id == key ? replacement : self
    case .split(let axis, let ratio, let first, let second):
      return .split(
        vertical: axis, ratio: ratio,
        first: first.replacing(id, with: replacement),
        second: second.replacing(id, with: replacement))
    }
  }

  fileprivate func removing(_ id: String) -> TileTree? {
    switch self {
    case .leaf(let key): return id == key ? nil : self
    case .split(let axis, let ratio, let first, let second):
      guard let a = first.removing(id) else { return second }
      guard let b = second.removing(id) else { return first }
      return .split(vertical: axis, ratio: ratio, first: a, second: b)
    }
  }
}

extension CGSize {
  fileprivate func span(_ vertical: Bool) -> CGFloat { vertical ? width : height }
}

extension CGRect {
  fileprivate var isUsable: Bool {
    !isEmpty && !isInfinite && !isNull && minX.isFinite && minY.isFinite && maxX.isFinite
      && maxY.isFinite
  }
  fileprivate func span(_ vertical: Bool) -> CGFloat { size.span(vertical) }
  fileprivate func confined(to screen: CGRect) -> CGRect {
    let w = min(width, screen.width)
    let h = min(height, screen.height)
    return CGRect(
      x: bounded(minX, screen.minX, screen.maxX - w),
      y: bounded(minY, screen.minY, screen.maxY - h), width: w, height: h)
  }
}

private func bounded(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
  min(max(value, lower), upper)
}
