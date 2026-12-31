import Foundation

/// A reusable drawing exists only in this app process and only after a
/// successful, explicitly opted-in export. The signed PDF is a separate file.
@MainActor final class EditSignature {
  static let shared = EditSignature()
  private(set) var strokes = [[CGPoint]]()

  static func removeLegacy(from defaults: UserDefaults = .standard) {
    // Older betas stored a drawing in preferences. Never load or migrate it.
    defaults.removeObject(forKey: "editor.signature.v1")
  }

  func completed(_ drawing: [[CGPoint]], remember: Bool) {
    strokes = remember ? drawing : []
  }

  func forget() { strokes = [] }
}
