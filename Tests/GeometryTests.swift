import Foundation

#if canImport(CoreGraphics)
  import CoreGraphics
#endif

@main
enum GeometryTests {
  static let screen = CGRect(x: 0, y: 32, width: 1440, height: 850)
  static func check(_ group: LayoutGroup, on display: CGRect = screen) {
    let windows = group.frames
    precondition(display.contains(group.frame))
    precondition(windows.count == group.ids.count && windows.count == group.seams.count + 1)
    let items = Array(windows.values) + group.seams.map(\.frame)
    var area: CGFloat = 0
    for (i, rect) in items.enumerated() {
      guard !rect.isEmpty else { continue }
      precondition(group.frame.contains(rect))
      area += rect.width * rect.height
      for other in items.dropFirst(i + 1) {
        precondition(rect.intersection(other).isEmpty)
      }
    }
    precondition(abs(area - group.frame.width * group.frame.height) < 0.01)
  }

  static func main() {
    let a = LayoutGroup(
      tree: .leaf("a"), frame: CGRect(x: 80, y: 400, width: 540, height: 430), gap: 8)
    let b = LayoutGroup(
      tree: .leaf("b"), frame: CGRect(x: 640, y: 450, width: 320, height: 300), gap: 8)
    let c = LayoutGroup(
      tree: .leaf("c"), frame: CGRect(x: 720, y: 110, width: 240, height: 240), gap: 8)
    let ab = a.joined(b, to: "a", edge: .right, within: screen)!
    check(ab)
    precondition(ab.frames["a"] == a.frame)
    precondition(ab.frames["b"] == CGRect(x: 628, y: 400, width: 320, height: 430))
    let abc = ab.joined(c, to: "b", edge: .bottom, within: screen)!
    check(abc)
    precondition(abc.frame.maxY == a.frame.maxY && abc.frame.height == 678)
    precondition(abc.frames["a"]!.height == 678)
    precondition(abc.frames["b"]!.height == 335 && abc.frames["c"]!.height == 335)
    precondition(abc.frames["b"]!.minY - abc.frames["c"]!.maxY == 8)
    precondition(abc.seams.map(\.path) == [[], [true]])
    let moved = abc.resized(abc.seams[0], to: CGPoint(x: 520, y: 0))
    check(moved)
    precondition(moved.frames["b"]!.minX == 524 && moved.frames["c"]!.minX == 524)
    let shifted = moved.resized(moved.seams[1], to: CGPoint(x: 0, y: 450))
    check(shifted)
    precondition(shifted.frames["a"] == moved.frames["a"] && shifted.frames["c"]!.maxY == 446)
    let tiny = CGRect(x: 0, y: 0, width: 240, height: 230)
    precondition(a.joined(b, to: "a", edge: .left, within: tiny) == nil)
    precondition(a.joined(a, to: "a", edge: .left, within: screen) == nil)
    precondition(a.joined(b, to: "x", edge: .left, within: screen) == nil)
    precondition(a.removing("a") == nil && abc.removing("unknown") == abc)
    precondition(abc.removing("b")!.frames["c"]!.height == 678)
    let external = CGRect(x: -1680, y: -200, width: 1680, height: 1050)
    check(abc.translated(by: CGPoint(x: -2000, y: 2000), within: external), on: external)
    var custom = abc
    custom.minimumSizes["c"] = CGSize(width: 270, height: 187)
    precondition(custom.resized(abc.seams[0], to: CGPoint(x: 2000, y: 0)).frames["b"]!.width == 270)
    precondition(custom.resized(abc.seams[1], to: .zero).frames["c"]!.height == 187)
    for gap: CGFloat in [0, 3, 8, 17] {
      for edge in JoinEdge.allCases {
        var source = a
        source.gap = gap
        let pair = source.joined(b, to: "a", edge: edge, within: screen)!
        for position in JoinEdge.allCases {
          for label in ["a", "b"] {
            let full = pair.joined(c, to: label, edge: position, within: screen)!
            check(full)
            for seam in full.seams {
              for offset: CGFloat in [-500, 300, 9000] {
                check(full.resized(seam, to: CGPoint(x: offset, y: offset)))
              }
            }
            for id in full.ids { check(full.removing(id)!) }
          }
        }
      }
    }
    print("Geometry: 128 nested layouts and edge cases passed.")
  }
}
