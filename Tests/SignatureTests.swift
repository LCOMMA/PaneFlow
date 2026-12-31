import CoreGraphics
import Foundation

@main
enum SignatureTests {
  @MainActor static func main() {
    let suite = "org.paneflow.signature-fixture." + UUID().uuidString
    let isolated = UserDefaults(suiteName: suite)!
    defer { isolated.removePersistentDomain(forName: suite) }
    let legacy = "editor.signature.v1"
    isolated.set(Data("old drawing".utf8), forKey: legacy)
    isolated.set("preserve", forKey: "other")
    EditSignature.removeLegacy(from: isolated)
    EditSignature.removeLegacy(from: isolated)
    precondition(isolated.data(forKey: legacy) == nil)
    precondition(isolated.string(forKey: "other") == "preserve")

    let memory = EditSignature()
    let fixture = [[CGPoint.zero, CGPoint(x: 1, y: 1)]]
    precondition(memory.strokes.isEmpty)
    memory.completed(fixture, remember: false)
    precondition(memory.strokes.isEmpty)
    memory.completed(fixture, remember: true)
    precondition(memory.strokes == fixture)
    precondition(EditSignature().strokes.isEmpty)
    memory.forget()
    precondition(memory.strokes.isEmpty)
    memory.completed(fixture, remember: true)
    memory.completed(fixture, remember: false)
    precondition(memory.strokes.isEmpty)
    print("Signature: opt-in memory, clear, fresh session and legacy preference removal passed.")
  }
}
