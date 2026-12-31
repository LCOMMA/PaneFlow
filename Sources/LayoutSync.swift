import AppKit
import SwiftUI

@MainActor final class LayoutSync: ObservableObject {
  private enum Key {
    static let folder = "PaneFlow.sharedLayouts.bookmark"
    static let cursor = "PaneFlow.sharedLayouts.cursor.v1"
    static let backup = "PaneFlow.sharedLayouts.recovery.v1"
  }
  private let store: WorkspaceStore
  private var prefs: UserDefaults { store.preferences }
  private var timer: Task<Void, Never>?
  private var worker: Task<LayoutJournal.Result, Error>?
  private var generation = 0
  private var observer: NSObjectProtocol?
  @Published private(set) var enabled: Bool
  @Published private(set) var running = false
  @Published private(set) var folderName = ""
  @Published private(set) var status = ""
  @Published private(set) var recoveryCount = 0
  init(preferences: UserDefaults = .standard) {
    store = WorkspaceStore(preferences)
    enabled = preferences.data(forKey: Key.folder) != nil
    recoveryCount = preferences.dictionary(forKey: Key.backup)?.count ?? 0
  }
  func start() {
    guard enabled, timer == nil else { return }
    observer = NotificationCenter.default.addObserver(
      forName: WorkspaceStore.changed, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.timer != nil, !self.running else { return }
        self.syncNow()
      }
    }
    timer = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(20)) } catch { return }
        self?.syncNow()
      }
    }
    syncNow()
  }
  func stop() {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    timer?.cancel()
    timer = nil
    generation += 1
    worker?.cancel()
    worker = nil
    running = false
  }
  func choose() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = PF(
      "在每台 Mac 选择同一个私人同步文件夹。", "Choose the same private synced folder on each Mac.")
    panel.prompt = PF("启用同步", "Enable Sync")
    guard panel.runModal() == .OK, let url = panel.url else { return }
    connect(url)
  }
  func connect(_ url: URL) {
    do {
      // A local, non-sandboxed build may not have the app-scoped bookmark entitlement.
      let data: Data
      do {
        data = try url.bookmarkData(
          options: .withSecurityScope, includingResourceValuesForKeys: nil,
          relativeTo: nil)
      } catch {
        data = try url.bookmarkData(
          options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
      }
      stop()
      prefs.removeObject(forKey: Key.cursor)
      prefs.set(data, forKey: Key.folder)
      enabled = true
      start()
    } catch { status = PF("无法保存授权，请重新选择文件夹。", "Could not save access. Choose a folder again.") }
  }
  func disconnect() {
    stop()
    prefs.removeObject(forKey: Key.folder)
    prefs.removeObject(forKey: Key.cursor)
    enabled = false
    status = PF("已撤销授权。本机和共享文件未删除。", "Access removed. Local and shared files were kept.")
    folderName = ""
  }
  func syncNow() {
    guard enabled, !running, let bookmark = prefs.data(forKey: Key.folder) else { return }
    let ticket = generation
    do {
      let local = try store.snapshot()
      var baseline = LayoutJournal.Cursor()
      if let data = prefs.data(forKey: Key.cursor) {
        baseline = try JSONDecoder().decode(LayoutJournal.Cursor.self, from: data)
      }
      var stale = false
      let folder: URL
      do {
        folder = try URL(
          resolvingBookmarkData: bookmark,
          options: [.withSecurityScope, .withoutUI, .withoutMounting],
          relativeTo: nil, bookmarkDataIsStale: &stale)
      } catch {
        folder = try URL(
          resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
          relativeTo: nil, bookmarkDataIsStale: &stale)
      }
      folderName = folder.lastPathComponent
      let granted = folder.startAccessingSecurityScopedResource()
      if stale,
        let renewed = try? folder.bookmarkData(
          options: .withSecurityScope,
          includingResourceValuesForKeys: nil, relativeTo: nil)
      {
        prefs.set(renewed, forKey: Key.folder)
      }
      running = true
      let task = Task.detached(priority: .utility) { [baseline] in
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        return try LayoutJournal.sync(folder: folder, local: local, baseline: baseline)
      }
      worker = task
      Task {
        let outcome = await task.result
        guard generation == ticket else { return }
        worker = nil
        defer { running = false }
        do {
          let result = try outcome.get()
          guard try store.snapshot() == local else {
            status = PF("本机布局有变化，稍后重新核对。", "Local layouts changed. Retrying shortly.")
            return
          }
          let cursor = try JSONEncoder().encode(result.cursor)
          if !result.backups.isEmpty {
            var copies = prefs.dictionary(forKey: Key.backup) as? [String: Data] ?? [:]
            for (key, data) in result.backups { copies[key] = data }
            prefs.set(copies, forKey: Key.backup)
            recoveryCount = copies.count
          }
          store.commit(result.records)
          if baseline != result.cursor { prefs.set(cursor, forKey: Key.cursor) }
          let count = result.records.count
          let n = result.conflicts
          status =
            Date().formatted(date: .omitted, time: .standard) + " · "
            + PF("已同步 \(count) 个布局", "Synced \(count) layout(s)")
            + (n == 0 ? "" : PF(" · 已另存 \(n) 个冲突版本", " · Kept \(n) conflicting version(s)"))
        } catch LayoutJournal.Failure.pending {
          status = PF(
            "共享记录尚未齐全，等待下载。本机布局已保留。", "Waiting for missing revisions. Local layouts kept.")
        } catch LayoutJournal.Failure.limit {
          status = PF("共享记录过多，已暂停写入。请换用新文件夹。", "Sync history is full. Choose a new folder.")
        } catch LayoutJournal.Failure.invalid {
          status = PF("共享记录校验失败，已保留本机布局。", "Shared data failed validation. Local layouts kept.")
        } catch {
          status = PF("无法同步，请检查文件夹权限和文件完整性。", "Check folder access and file integrity.")
        }
      }
    } catch {
      status = PF(
        "无法读取布局或授权，请检查后重新选择文件夹。", "Cannot read layouts or access the folder. Reconnect it.")
    }
  }
  func recover() {
    guard !running, let copies = prefs.dictionary(forKey: Key.backup) as? [String: Data] else {
      return
    }
    do {
      var records = try store.snapshot()
      for (name, data) in copies {
        try JSONDecoder().decode(SavedWorkspace.self, from: data).validateForSync()
        var key = name
        var n = 2
        while let existing = records[key], existing != data {
          let suffix = " (\(n))"
          key = String(name.prefix(64 - suffix.count)) + suffix
          n += 1
        }
        records[key] = data
      }
      store.commit(records)
      prefs.removeObject(forKey: Key.backup)
      recoveryCount = 0
      status = PF("已恢复本机副本。", "Local copies restored.")
    } catch { status = PF("无法恢复副本。", "Could not restore copies.") }
  }
}

struct LayoutSyncSettings: View {
  @ObservedObject var sync: LayoutSync
  var body: some View {
    Section(PF("跨 Mac 同步布局", "Sync layouts across Macs")) {
      Text(
        PF(
          "在每台 Mac 上选择同一个私人 iCloud 云盘或同步文件夹。仅共享布局名称、应用标识、窗口顺序与位置，不包含窗口标题或文件路径。目录内的布局未另行加密。",
          "Choose the same private iCloud Drive or synced folder on every Mac. Only layout names, app IDs, window order and geometry are shared. No window titles or paths. Layout files have no extra encryption."
        )
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if sync.enabled {
        HStack {
          Label(sync.folderName, systemImage: "folder").lineLimit(1).truncationMode(.middle)
          Spacer()
          Button(PF("立即同步", "Sync Now")) { sync.syncNow() }.disabled(sync.running)
          Button(PF("撤销授权", "Disconnect")) { sync.disconnect() }
        }
        Text(
          PF(
            "每 20 秒检查一次。删除也会同步，历史版本仍保留在共享文件夹。撤销授权不会删除文件。",
            "Checks every 20 seconds. Deletions sync too. Revision history stays in the folder, even after disconnecting."
          )
        )
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        Button(PF("选择文件夹并启用…", "Choose Folder and Enable…")) { sync.choose() }
      }
      if sync.running || !sync.status.isEmpty {
        Text(sync.running ? PF("正在同步…", "Syncing…") : sync.status)
          .font(.callout).fixedSize(horizontal: false, vertical: true)
      }
      if sync.recoveryCount > 0 {
        Button(
          PF("恢复同步前的本机副本（\(sync.recoveryCount)）", "Restore local copies (\(sync.recoveryCount))")
        ) {
          sync.recover()
        }.disabled(sync.running)
      }
    }
  }
}
