import CoreGraphics
import Foundation

struct Attraction: Equatable {
  let target: String
  let edge: JoinEdge
  let distance: CGFloat
  let overlap: CGFloat

  // Front-to-back surface order. Empty IDs are visible obstructions only
  // (e.g. a non-resizable sheet), never targets for a layout.
  static func best(
    _ moving: CGRect, among targets: [(String, CGRect)], radius: CGFloat,
    within screen: CGRect? = nil
  ) -> Attraction? {
    guard !moving.isEmpty, !moving.isInfinite, radius.isFinite, radius >= 0 else { return nil }
    let area = moving.insetBy(dx: -radius - 1, dy: -radius - 1)
    var best: Attraction?
    var cost = CGFloat.infinity
    var foreground: [CGRect] = []
    for (id, r) in targets where !r.isEmpty && !r.isInfinite && r.intersects(area) {
      defer { foreground.append(r) }
      guard !id.isEmpty else { continue }
      let candidates: [(JoinEdge, CGFloat, CGFloat, Bool)] = [
        (.left, r.minX - moving.maxX, r.minX + 0.5, true),
        (.right, moving.minX - r.maxX, r.maxX - 0.5, true),
        (.bottom, r.minY - moving.maxY, r.minY + 0.5, false),
        (.top, moving.minY - r.maxY, r.maxY - 0.5, false),
      ]
      for (edge, d, axis, vertical) in candidates where d >= -radius * 0.7 && d <= radius {
        let span = vertical ? min(moving.height, r.height) : min(moving.width, r.width)
        let minimum = max(42, span * 0.30)
        let visible = screen.map { r.intersection($0) } ?? r
        guard !visible.isEmpty,
          vertical
            ? axis >= visible.minX && axis < visible.maxX
            : axis >= visible.minY && axis < visible.maxY
        else { continue }
        let lo = vertical ? max(moving.minY, visible.minY) : max(moving.minX, visible.minX)
        let hi = vertical ? min(moving.maxY, visible.maxY) : min(moving.maxX, visible.maxX)
        guard hi - lo >= minimum else { continue }
        // A long hidden edge split by several foreground windows must
        // still have one contiguous region large enough to snap to.
        var segments = [(lo, hi)]
        for cover in foreground {
          let crosses =
            vertical
            ? cover.minX <= axis && axis < cover.maxX
            : cover.minY <= axis && axis < cover.maxY
          guard crosses else { continue }
          let a = vertical ? cover.minY : cover.minX
          let b = vertical ? cover.maxY : cover.maxX
          guard a < hi, b > lo else { continue }
          var remaining = [(CGFloat, CGFloat)]()
          for (start, end) in segments {
            if min(a, end) - start >= minimum { remaining.append((start, min(a, end))) }
            if end - max(b, start) >= minimum { remaining.append((max(b, start), end)) }
          }
          segments = remaining
          if segments.isEmpty { break }
        }
        guard let overlap = segments.map({ $0.1 - $0.0 }).max() else { continue }
        let c = abs(d) + (1 - overlap / span) * radius * 0.65
        if c < cost {
          cost = c
          best = Attraction(target: id, edge: edge, distance: d, overlap: overlap)
        }
      }
    }
    return best
  }
}

/// Propagate only actual changes. A slow application can report mixed flags
/// for several polls after a minimize request. Never invert that request or
/// retry a rejected write on every timer tick.
struct GroupMinimization {
  private var previous: [Bool]?
  private var expected: Bool?
  private var deadline: TimeInterval = 0

  mutating func requested(_ flag: Bool, at now: TimeInterval) {
    expected = flag
    deadline = now + 1.2
  }

  mutating func observe(_ flags: [Bool], linked: Bool, at now: TimeInterval) -> Bool? {
    guard !flags.isEmpty else { return nil }
    if let expected {
      if now >= deadline || flags.allSatisfy({ $0 == expected }) {
        previous = flags
        self.expected = nil
      }
      return nil
    }
    let before = previous ?? Array(repeating: false, count: flags.count)
    previous = flags
    guard linked, flags.count == before.count, flags.contains(true), flags.contains(false) else {
      return nil
    }
    let changed = Set(zip(before, flags).compactMap { old, new in old == new ? nil : new })
    return changed.count == 1 ? changed.first : nil
  }
}
