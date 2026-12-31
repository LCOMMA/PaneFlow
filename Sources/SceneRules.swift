import Foundation

// Only app IDs, window identities and display dimensions enter these rules.
// A browser tab or a private document title cannot affect the score.
struct SceneInput: Equatable {
  let id: String
  let bundle: String
  init(_ id: String, _ bundle: String) {
    self.id = id
    self.bundle = bundle.lowercased()
  }
}

enum SceneKind: String {
  case writing, coding, research, meeting, general
}

struct ScenePlan: Equatable {
  let kind: SceneKind
  let ids: [String]
  let vertical: Bool
  let ratio: CGFloat
}

enum SceneRules {
  private enum Role: Hashable {
    case code, terminal, browser, document, notes, reader, call, slides, files, other
  }

  private static let roles: [String: Role] = {
    var table = [String: Role]()
    func add(_ role: Role, _ ids: String) {
      for id in ids.lowercased().split(separator: " ") { table[String(id)] = role }
    }
    add(
      .code,
      "com.apple.dt.Xcode com.microsoft.VSCode com.microsoft.VSCodeInsiders com.todesktop.230313mzl4w4u92 com.exafunction.windsurf com.sublimetext.4 com.panic.Nova dev.zed.Zed com.google.android.studio com.openai.codex"
    )
    add(
      .terminal,
      "com.apple.Terminal com.googlecode.iterm2 com.mitchellh.ghostty dev.warp.Warp-Stable net.kovidgoyal.kitty org.alacritty"
    )
    add(
      .browser,
      "com.apple.Safari com.apple.SafariTechnologyPreview com.google.Chrome com.google.Chrome.canary company.thebrowser.Browser org.mozilla.firefox org.mozilla.firefoxdeveloperedition com.microsoft.edgemac com.brave.Browser com.vivaldi.Vivaldi com.operasoftware.Opera"
    )
    add(
      .notes,
      "com.apple.Notes md.obsidian notion.id net.shinyfrog.bear com.microsoft.onenote com.evernote.Evernote"
    )
    add(
      .document,
      "com.apple.iWork.Pages com.microsoft.Word com.apple.TextEdit abnerworks.Typora byword com.ia.writer com.ulyssesapp.mac com.literatureandlatte.scrivener3"
    )
    add(
      .reader,
      "com.apple.Preview com.apple.iBooksX com.adobe.Reader com.adobe.Acrobat.Pro com.readdle.PDFExpert-Mac org.zotero.zotero"
    )
    add(
      .call,
      "us.zoom.xos com.apple.FaceTime com.microsoft.teams com.microsoft.teams2 com.cisco.webexmeetingsapp com.cisco.webex2 com.tencent.meeting"
    )
    add(.slides, "com.apple.iWork.Keynote com.microsoft.Powerpoint")
    add(.files, "com.apple.finder")
    return table
  }()

  private static func role(_ app: String) -> Role {
    if app.hasPrefix("com.jetbrains.") && !app.contains("toolbox") { return .code }
    return roles[app] ?? .other
  }

  /// Candidates are already ordered front to back on the focused display.
  /// Unrecognized apps can only be paired by an explicit manual request.
  static func plan(
    front: String, windows: [SceneInput], display: CGSize, automatic: Bool,
    excluding: Set<String> = [], protected: Set<String> = []
  ) -> ScenePlan? {
    let blocked = Set(excluding.map { $0.lowercased() })
    var unique = Set<String>()
    let available = windows.filter {
      !$0.id.isEmpty && !$0.bundle.isEmpty && !blocked.contains($0.bundle)
        && (!automatic || !protected.contains($0.id)) && unique.insert($0.id).inserted
    }
    guard let main = available.first(where: { $0.id == front }),
      display.width.isFinite, display.height.isFinite,
      display.width >= 540, display.height >= 460
    else { return nil }
    let kind: SceneKind
    let preference: [Role]
    let share: CGFloat
    switch role(main.bundle) {
    case .code:
      kind = .coding
      preference = [.terminal, .browser, .reader, .notes, .code]
      share = 0.62
    case .terminal:
      kind = .coding
      preference = [.code, .browser, .terminal]
      share = 0.4
    case .document, .notes:
      kind = .writing
      preference = [.reader, .browser, .notes, .document]
      share = 0.59
    case .browser, .reader:
      kind = .research
      preference = [.notes, .reader, .document, .browser]
      share = 0.55
    case .call:
      kind = .meeting
      preference = [.notes, .slides, .document, .browser]
      share = 0.57
    default:
      kind = .general
      preference = []
      share = 0.5
    }
    let companions = available.filter { $0.id != front }
    var chosen = [main]
    let three =
      display.width >= 1440 && display.height >= 820 && display.width >= display.height
      && (kind == .coding || kind == .research)
    for wanted in preference {
      // Skip a duplicate before ranking so a second app in the same role
      // can still qualify, even if its top window sits behind the duplicate.
      if let next = companions.first(where: { candidate in
        guard role(candidate.bundle) == wanted else { return false }
        if !automatic && chosen.count == 1 { return true }
        return !chosen.contains(where: { $0.bundle == candidate.bundle })
      }) {
        chosen.append(next)
        if !three || chosen.count == 3 { break }
      }
    }
    let vertical = display.width >= 950 && display.width >= display.height
    if !vertical && display.height < 620 { return nil }
    if chosen.count == 1 {
      guard !automatic, let second = companions.first else { return nil }
      return ScenePlan(kind: .general, ids: [front, second.id], vertical: vertical, ratio: 0.5)
    }
    let extent = vertical ? display.width : display.height
    let minimum = min(0.5, (vertical ? 455 : 290) / extent)
    let ratio = max(minimum, min(1 - minimum, share))
    return ScenePlan(kind: kind, ids: chosen.map(\.id), vertical: vertical, ratio: ratio)
  }
}

/// One attempt per stable context. Moving or undoing a layout consumes the
/// current context even after the cooldown. A fresh context can arm it again.
struct SceneGate {
  private var context: String?
  private var began: TimeInterval = 0
  private var attempted = false
  private var lastInteraction: TimeInterval = 0
  private var quietUntil: TimeInterval = 0

  mutating func reset() {
    context = nil
    attempted = false
  }

  mutating func deferChanges(until time: TimeInterval) {
    quietUntil = max(quietUntil, time)
    attempted = true
  }

  mutating func ready(
    context next: String, now: TimeInterval, delay: TimeInterval,
    interaction: TimeInterval, busy: Bool
  ) -> Bool {
    if next != context {
      context = next
      began = now
      attempted = false
    }
    if interaction > lastInteraction {
      lastInteraction = interaction
      if now - interaction < 15 { deferChanges(until: interaction + 15) }
    }
    if busy {
      began = now
      return false
    }
    guard !attempted, now >= quietUntil, now - began >= max(2, delay) else { return false }
    attempted = true
    return true
  }
}
