import CoreGraphics
import Foundation

@main
enum AttractionTests {
  static func main() {
    let base = CGRect(x: 120, y: 300, width: 460, height: 340)
    let candidates = [("A", base)]
    for dx: CGFloat in [-3100, 0, 1400] {
      for dy: CGFloat in [-1200, 0, 1800] {
        let dest = base.offsetBy(dx: dx, dy: dy)
        for separation: CGFloat in [-32, -28, -1, 0, 17, 40, 41] {
          for edge in JoinEdge.allCases {
            var source = dest
            switch edge {
            case .left: source.origin.x -= dest.width + separation
            case .right: source.origin.x += dest.width + separation
            case .top: source.origin.y += dest.height + separation
            case .bottom: source.origin.y -= dest.height + separation
            }
            let hit = Attraction.best(source, among: [("dest", dest)], radius: 40)
            if separation < -28 || separation > 40 {
              precondition(hit == nil)
            } else {
              precondition(hit?.edge == edge && hit?.distance == separation)
              precondition(hit?.target == "dest")
            }
          }
        }
      }
    }

    let right = base.offsetBy(dx: base.width + 18, dy: 0)
    precondition(Attraction.best(right, among: candidates, radius: -1) == nil)
    precondition(Attraction.best(right, among: candidates, radius: .nan) == nil)
    precondition(Attraction.best(.null, among: candidates, radius: 40) == nil)
    precondition(Attraction.best(.zero, among: candidates, radius: 40) == nil)
    precondition(Attraction.best(base, among: candidates, radius: 40) == nil)
    precondition(
      Attraction.best(right.offsetBy(dx: 0, dy: 290), among: candidates, radius: 40) == nil)

    // Near but behind a front window, or hidden by the union of two separate windows.
    let cover = CGRect(x: 450, y: 210, width: 360, height: 500)
    precondition(Attraction.best(right, among: [("front", cover)] + candidates, radius: 40) == nil)
    precondition(
      Attraction.best(right, among: candidates + [("back", cover)], radius: 40)?.target == "A")
    let low = CGRect(x: 535, y: 300, width: 240, height: 180)
    let high = CGRect(x: 480, y: 459, width: 350, height: 220)
    precondition(
      Attraction.best(right, among: [("", low), ("", high)] + candidates, radius: 40) == nil)
    precondition(
      Attraction.best(right, among: [("", low)] + candidates, radius: 40)?.overlap == 160)
    let center = CGRect(x: 560, y: 400, width: 78, height: 140)
    precondition(Attraction.best(right, among: [("", center)] + candidates, radius: 40) == nil)
    let clipped = CGRect(x: 575, y: 552, width: 480, height: 680)
    precondition(Attraction.best(right, among: candidates, radius: 40, within: clipped) == nil)
    let outside = CGRect(x: 581, y: 0, width: 500, height: 940)
    precondition(Attraction.best(right, among: candidates, radius: 40, within: outside) == nil)
    let inside = CGRect(x: 10, y: 130, width: 1440, height: 910)
    precondition(
      Attraction.best(right, among: candidates, radius: 40, within: inside)?.overlap == 340)
    precondition(
      Attraction.best(right, among: candidates + [("B", base)], radius: 40)?.target == "A")

    var state = GroupMinimization()
    precondition(state.observe([false, false, false], linked: true, at: 0) == nil)
    precondition(state.observe([true, false, false], linked: true, at: 1) == true)
    state.requested(true, at: 1)
    // Delayed propagation and a window which rejects a minimize request.
    precondition(state.observe([true, false, false], linked: true, at: 1.2) == nil)
    for i in 0..<400 {
      precondition(
        state.observe([true, true, false], linked: true, at: 1.4 + Double(i) / 4) == nil)
    }
    precondition(state.observe([false, true, false], linked: true, at: 102) == false)
    state.requested(false, at: 102)
    precondition(state.observe([false, false, false], linked: true, at: 102.3) == nil)
    precondition(state.observe([true, true, true], linked: true, at: 103) == nil)
    precondition(state.observe([true, false, true], linked: true, at: 104) == false)
    precondition(state.observe([true, false, false], linked: false, at: 105) == nil)
    precondition(state.observe([true, false, false], linked: true, at: 106) == nil)
    print(
      "Attraction: 252 directional cases, occlusion, clipping and delayed minimize transitions passed."
    )
  }
}
