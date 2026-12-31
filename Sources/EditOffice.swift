import AppKit
import PDFKit

enum EditOffice {
  static func installed(for file: URL) -> (id: String, name: String)? {
    #if LOCAL_ONLY
    return nil
    #else
    let appName: String
    switch file.pathExtension.lowercased() {
    case "key": appName = "Keynote"
    case "pages": appName = "Pages"
    case "numbers": appName = "Numbers"
    default: return nil
    }
    for identifier in ["com.apple." + appName, "com.apple.iWork." + appName] {
      if NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) != nil {
        return (identifier, appName)
      }
    }
    return nil
    #endif
  }
  #if !LOCAL_ONLY
  // The application ID comes from a fixed allowlist. Both paths are passed as
  // separate argument values, so quotes and script-like filenames cannot run.
  static func generate(_ file: URL, in staging: URL, to output: URL) throws {
    guard let app = installed(for: file) else {
      throw EditFailure(PF("请先安装对应的办公应用。", "Install the corresponding iWork app first."))
    }
    let copy = staging.appendingPathComponent("Document").appendingPathExtension(file.pathExtension)
    try FileManager.default.copyItem(at: file, to: copy)
    let program = """
      on run argv
          set sourceFile to (POSIX file (item 1 of argv)) as alias
          set targetFile to POSIX file (item 2 of argv)
          with timeout of 120 seconds
              tell application id "\(app.id)"
                  set tempDocument to open sourceFile
                  try
                      export tempDocument to targetFile as PDF
                  on error errText number errNo
                      try
                          close tempDocument saving no
                      end try
                      error errText number errNo
                  end try
                  close tempDocument saving no
              end tell
          end timeout
      end run
      """
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    task.arguments = ["-e", program, copy.path, output.path]
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try task.run()
    while task.isRunning {
      if Task.isCancelled {
        task.terminate()
        task.waitUntilExit()
        throw CancellationError()
      }
      Thread.sleep(forTimeInterval: 0.15)
    }
    guard task.terminationStatus == 0, let doc = PDFDocument(url: output), doc.pageCount > 0 else {
      throw EditFailure(
        PF(
          "未能导出。请先打开 \(app.name) 完成初始化，并检查系统设置中的自动化权限。",
          "Could not export. Set up \(app.name) first and check Automation in System Settings."))
    }
  }
  #endif
}
