import AppKit
import ColorSync
import SwiftUI

@MainActor final class DisplayProfiles: ObservableObject {
  struct Output: Identifiable, Equatable {
    let id: String
    let name: String
    let width: Int
    let height: Int
    var summary: String { "\(name) · \(width) × \(height)" }
  }
  @Published private(set) var outputs = [Output]()
  @Published private(set) var rules = [DisplayRule]()
  @Published private(set) var result: String = ""
  @Published var enabled = UserDefaults.standard.bool(forKey: "displayAutomation") {
    didSet {
      UserDefaults.standard.set(enabled, forKey: "displayAutomation")
      reset()
    }
  }
  private var gate = DisplayGate()
  private let key = "PaneFlow.displayRules.v1"
  private var displays = [String: NSScreen]()
  private var ids: [String] { outputs.map(\.id) }
  private(set) var blockedUntil = 0.0
  private var updated = true
  var matching: DisplayRule? { rules.first { $0.matches(ids) } }
  var pending: Bool { gate.pending }
  init() {
    if let data = UserDefaults.standard.data(forKey: key),
      let list = try? JSONDecoder().decode([DisplayRule].self, from: data)
    {
      var seen = Set<String>()
      rules = list.filter { $0.matches($0.setup) && seen.insert($0.id).inserted }
    }
    reset()
  }
  func reset() {
    refreshOutputs()
    gate.reset(ids)
    result = ""
  }
  func refreshOutputs() {
    var all = [Output]()
    var lookup = [String: NSScreen]()
    for screen in NSScreen.screens {
      guard
        let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
        let uuid = CGDisplayCreateUUIDFromDisplayID(num.uint32Value)?.takeRetainedValue()
      else { continue }
      let token = CFUUIDCreateString(nil, uuid) as String
      guard lookup[token] == nil else {
        all = []
        lookup = [:]
        break
      }
      lookup[token] = screen
      all.append(
        Output(
          id: token, name: screen.localizedName, width: Int(screen.frame.width),
          height: Int(screen.frame.height)))
    }
    if all.count != NSScreen.screens.count {
      all = []
      lookup = [:]
    }
    displays = lookup
    if outputs != all {
      outputs = all
      result = ""
    }
  }
  func changed() {
    updated = true
    refreshOutputs()
  }
  func save(target: String, workspace: String) {
    guard let display = outputs.first(where: { $0.id == target }),
      let rule = DisplayRule(
        setup: ids, target: target, workspace: workspace, displayName: display.name)
    else { return }
    rules.removeAll { $0.id == rule.id }
    rules.append(rule)
    persist()
    result = PF("已记住当前屏幕组合。", "Saved this display setup.")
  }
  func remove(_ rule: DisplayRule) {
    rules.removeAll { $0.id == rule.id }
    persist()
    result = ""
  }
  private func persist() {
    if let data = try? JSONEncoder().encode(rules) { UserDefaults.standard.set(data, forKey: key) }
    gate.reset(ids)
  }
  func tick(arrange: Arrange, time: Double, allowed: Bool) {
    if updated || enabled {
      refreshOutputs()
      updated = false
    }
    let settle = gate.poll(
      ids: ids, time: time, enabled: enabled && arrange.engine.trusted,
      busy: !allowed || arrange.isInteracting
        || !NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
      lastInteraction: arrange.lastInteraction)
    guard settle, let rule = matching else { return }
    blockedUntil = time + 20
    apply(rule, arrange: arrange, quiet: true)
  }
  func apply(_ rule: DisplayRule, arrange: Arrange, quiet: Bool) {
    guard let screen = displays[rule.target], rule.matches(ids) else { return }
    if !arrange.engine.trusted {
      if !quiet { arrange.engine.requestAccess() }
      return
    }
    let success = arrange.restoreWorkspace(
      rule.workspace, on: screen, quiet: quiet, acrossDisplays: true)
    result =
      success
      ? PF("已套用「\(rule.workspace)」。", "Applied “\(rule.workspace)”.")
      : PF("未能套用，请确认方案存在、窗口已打开且能调整大小。", "Check the saved layout and open its resizable windows.")
  }
}

struct DisplaySettings: View {
  @ObservedObject var profiles: DisplayProfiles
  let arrange: Arrange
  @State private var selected = ""
  @State private var layout = ""
  @State private var names = [String]()
  private func reload() {
    names = arrange.workspaces
    let rule = profiles.matching
    selected = rule?.target ?? profiles.outputs.last?.id ?? ""
    layout = rule.flatMap { names.contains($0.workspace) ? $0.workspace : nil } ?? names.first ?? ""
  }
  var body: some View {
    Section(PF("外接显示器", "Display setups")) {
      Toggle(PF("接入或拔掉显示器时切换布局", "Switch layouts on display changes"), isOn: $profiles.enabled)
      Text(
        PF(
          "分别在单屏、外接屏等状态下保存一条规则。屏幕稳定后，仅移动已打开的匹配窗口，按目标屏幕等比调整。",
          "Save a rule for each setup, such as laptop only or laptop with a monitor. Once displays settle, the rule moves matching open windows to the target display."
        )
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if profiles.outputs.isEmpty {
        Text(PF("暂时无法区分这些显示器，已跳过自动切换。", "Waiting for distinct display identities."))
          .foregroundStyle(.secondary)
      } else if names.isEmpty {
        Text(PF("先在「窗口组合」中保存一组布局。", "Save a layout in Windows first.")).foregroundStyle(.secondary)
      } else {
        Picker(PF("目标显示器", "Target display"), selection: $selected) {
          if !profiles.outputs.contains(where: { $0.id == selected }) { Text("—").tag(selected) }
          ForEach(Array(profiles.outputs.enumerated()), id: \.element.id) { i, d in
            Text("\(i+1). " + d.summary).lineLimit(1).tag(d.id)
          }
        }.frame(maxWidth: .infinity)
        Picker(PF("保存的布局", "Saved layout"), selection: $layout) {
          if !names.contains(layout) { Text("—").tag(layout) }
          ForEach(names, id: \.self) { name in Text(name).lineLimit(1).tag(name) }
        }
        Button(
          profiles.matching == nil
            ? PF("记住当前屏幕组合", "Save this setup") : PF("更新当前屏幕组合", "Update this setup")
        ) {
          profiles.save(target: selected, workspace: layout)
        }.disabled(layout.isEmpty || selected.isEmpty)
      }
      ForEach(profiles.rules) { rule in
        HStack {
          VStack(alignment: .leading, spacing: 3) {
            Text(rule.workspace).lineLimit(1).truncationMode(.middle)
            Text(
              PF("\(rule.setup.count) 块屏幕", "\(rule.setup.count) display(s)") + " · "
                + rule.displayName
            )
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
          }.help(rule.workspace)
          Spacer()
          if rule.id == profiles.matching?.id {
            Button(PF("套用", "Apply")) { profiles.apply(rule, arrange: arrange, quiet: false) }
          }
          Button(PF("移除", "Remove")) {
            profiles.remove(rule)
            reload()
          }
        }
      }
      if !profiles.result.isEmpty {
        Text(profiles.result).font(.callout).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
    }.onAppear {
      profiles.refreshOutputs()
      reload()
    }.onChange(of: profiles.outputs) { _, _ in reload() }
      .onReceive(NotificationCenter.default.publisher(for: WorkspaceStore.changed)) { _ in reload()
      }
  }
}
