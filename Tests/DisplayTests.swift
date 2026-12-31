import Foundation

@main enum DisplayTests {
  static func main() throws {
    let home = ["built-in"]
    let work = ["built-in", "desk"]
    let rule = DisplayRule(setup: work, target: "desk", workspace: "分析", displayName: "Monitor")!
    precondition(rule.matches(work.reversed()) && !rule.matches(home))
    precondition(!rule.matches(["desk", "desk"]))
    precondition(
      DisplayRule(setup: home, target: "desk", workspace: "Desk", displayName: "Test") == nil)
    precondition(
      DisplayRule(setup: ["a", "a"], target: "a", workspace: "work", displayName: "X") == nil)
    let roundtrip = try JSONDecoder().decode(DisplayRule.self, from: JSONEncoder().encode(rule))
    precondition(rule == roundtrip)
    var gate = DisplayGate()
    func expect(
      _ ids: [String], _ t: Double, _ change: Bool = false, busy: Bool = false,
      enabled: Bool = true, moved: Double = 0
    ) {
      let result = gate.poll(
        ids: ids, time: t, enabled: enabled, busy: busy, lastInteraction: moved)
      precondition(result == change, "Incorrect display response at \(t)")
    }
    expect(home, 0)
    expect(work, 1)
    expect(home, 2)
    expect(home, 4)
    expect([], 5)
    expect(work, 6)
    expect(work.reversed(), 7)
    expect(work, 8, busy: true)
    expect(work, 9, true)
    expect(work.reversed(), 10)
    expect(home, 13)
    expect(home, 15, true)
    expect(work, 20)
    expect(work, 22, moved: 21)
    expect(work, 23)
    expect(home, 24, enabled: false)
    expect(home, 28)
    expect(work, 29)
    expect(work, 44)
    expect(work, 46)
    expect(home, 48)
    expect([], 49)
    expect(home, 50)
    expect(home, 51)
    expect(home, 52, true)
    for i in 0..<100 {
      let start = Double(i * 7 + 54)
      expect(work, start)
      expect(work, start + 2, true)
      expect(home, start + 3)
      expect(home, start + 5, true)
    }
    print(
      "Display changes: 100 connect/disconnect cycles, order, pause, settling, user priority and timeout passed."
    )
  }
}
