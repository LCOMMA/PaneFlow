import Foundation

@main enum SceneTests {
  static func main() {
    let wide = CGSize(width: 1700, height: 1000)
    let narrow = CGSize(width: 849, height: 1220)
    let apps = [
      SceneInput("file", "com.apple.finder"),
      SceneInput("web", "com.apple.Safari"),
      SceneInput("word", "com.microsoft.Word"),
      SceneInput("term", "com.apple.Terminal"),
      SceneInput("code", "com.apple.dt.Xcode"),
      SceneInput("pdf", "com.apple.Preview"),
      SceneInput("notes", "com.apple.Notes"),
      SceneInput("zoom", "us.zoom.xos"),
      SceneInput("unknown", "unknown.organization.app"),
      SceneInput("spoof", "com.apple.Safari.notes"),
    ]
    func plan(_ id: String, _ size: CGSize, _ automatic: Bool = true) -> ScenePlan? {
      SceneRules.plan(front: id, windows: apps, display: size, automatic: automatic)
    }
    let coding = plan("code", wide)!
    precondition(coding.kind == .coding && coding.ids == ["code", "term", "web"])
    precondition(coding.vertical && coding.ratio > 0.5)
    precondition(plan("term", narrow)?.ids == ["term", "code"])
    precondition(plan("term", narrow)?.vertical == false)
    precondition(
      plan("word", wide)?.kind == .writing && plan("word", wide)?.ids == ["word", "pdf"])
    precondition(
      plan("web", wide)?.kind == .research && plan("web", wide)?.ids == ["web", "notes", "pdf"])
    precondition(
      plan("zoom", wide)?.kind == .meeting && plan("zoom", wide)?.ids == ["zoom", "notes"])
    precondition(plan("unknown", wide) == nil && plan("spoof", wide) == nil)
    precondition(plan("unknown", wide, false)?.ids == ["unknown", "file"])
    precondition(plan("missing", wide, false) == nil)
    precondition(plan("code", CGSize(width: 260, height: 340)) == nil)
    precondition(
      SceneRules.plan(
        front: "code", windows: apps, display: wide, automatic: true,
        excluding: ["com.apple.dt.Xcode"]) == nil)
    precondition(
      SceneRules.plan(
        front: "code", windows: apps, display: wide, automatic: true,
        protected: ["code"]) == nil)
    precondition(
      SceneRules.plan(
        front: "code", windows: apps, display: wide, automatic: true,
        excluding: ["com.apple.Terminal"], protected: ["web"])?.ids == ["code", "pdf", "notes"])
    let duplicates = [
      SceneInput("a", "com.apple.Safari"), SceneInput("a", "com.apple.Safari"),
      SceneInput("b", "com.apple.Safari"),
    ]
    precondition(
      SceneRules.plan(front: "a", windows: duplicates, display: wide, automatic: true) == nil)
    precondition(
      SceneRules.plan(front: "a", windows: duplicates, display: wide, automatic: false)?.ids == [
        "a", "b",
      ])
    var gate = SceneGate()
    func attempt(_ context: String, _ time: Double, _ interaction: Double = 0, _ busy: Bool = false)
      -> Bool
    {
      gate.ready(context: context, now: time, delay: 3, interaction: interaction, busy: busy)
    }
    precondition(!attempt("A", 1))
    precondition(!attempt("B", 3))
    precondition(!attempt("B", 5))
    precondition(attempt("B", 6))
    precondition(!attempt("B", 9))
    precondition(!attempt("C", 10))
    precondition(!attempt("C", 12, 12))
    precondition(!attempt("C", 40, 12))
    precondition(!attempt("D", 41, 12))
    precondition(!attempt("D", 44, 12, true))
    precondition(!attempt("D", 46, 12))
    precondition(attempt("D", 47, 12))
    gate.deferChanges(until: 62)
    precondition(!attempt("E", 48, 12))
    precondition(!attempt("E", 61, 12))
    precondition(attempt("E", 62, 12))
    gate.reset()
    precondition(!attempt("E", 63, 12))
    precondition(attempt("E", 66, 12))
    print(
      "Scene rules passed: writing, coding, research, meetings, display fit, exclusions, group protection and debounce."
    )
  }
}
