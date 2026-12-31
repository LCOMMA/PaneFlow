import AppKit
import CoreAudio
#if !LOCAL_ONLY
import Carbon
import CoreLocation
import CoreWLAN
import EventKit
import IOKit.ps
#endif

enum TrayFeature: String, CaseIterable, Identifiable {
  case clock, battery, sound, network, music
  var id: String { rawValue }
  var name: String {
    switch self {
    case .clock: return PF("时钟", "Clock")
    case .battery: return PF("电源", "Power")
    case .sound: return PF("声音", "Sound")
    case .network: return PF("无线网络", "Wi-Fi")
    case .music: return PF("正在播放", "Now Playing")
    }
  }
  var symbol: String {
    switch self {
    case .clock: return "clock"
    case .battery: return "battery.75percent"
    case .sound: return "speaker.wave.2"
    case .network: return "wifi"
    case .music: return "music.note"
    }
  }
  static func recognize(_ hint: String) -> TrayFeature? {
    let text = hint.lowercased()
    let keys: [(Self, [String])] = [
      (.music, ["nowplaying", "now playing", "正在播放", "当前播放", "播放中"]),
      (.clock, ["clock", "datetime", "date time", "date & time", "日期", "时间", "时钟", "時間", "時鐘"]),
      (.battery, ["battery", "power source", "电池", "電池", "电量", "電量"]),
      (.network, ["wi-fi", "wi‑fi", "wifi", "无线局域网", "無線區域網路"]),
      (.sound, ["sound", "volume", "audio", "声音", "音量", "聲音"]),
    ]
    return keys.first { $0.1.contains(where: text.contains) }?.0
  }
}

struct TrayAudioDevice: Identifiable {
  let id: AudioDeviceID
  let name: String
  let wireless: Bool
}

#if !LOCAL_ONLY
private enum TrayAudio {
  static let system = AudioObjectID(kAudioObjectSystemObject)
  static func key(
    _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
  ) -> AudioObjectPropertyAddress {
    .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }
  static var current: AudioDeviceID {
    var addr = key(kAudioHardwarePropertyDefaultOutputDevice)
    var count = UInt32(MemoryLayout<AudioDeviceID>.size)
    var id: AudioDeviceID = 0
    guard AudioObjectGetPropertyData(system, &addr, 0, nil, &count, &id) == noErr else { return 0 }
    return id
  }
  static var devices: [TrayAudioDevice] {
    var addr = key(kAudioHardwarePropertyDevices)
    var bytes: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &bytes) == noErr, bytes > 0 else {
      return []
    }
    var ids = [AudioDeviceID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioDeviceID>.size)
    let code = ids.withUnsafeMutableBytes {
      AudioObjectGetPropertyData(system, &addr, 0, nil, &bytes, $0.baseAddress!)
    }
    guard code == noErr else { return [] }
    return ids.compactMap { id in
      var streams = key(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput)
      var nameKey = key(kAudioObjectPropertyName)
      var streamSize: UInt32 = 0
      var size = UInt32(MemoryLayout<CFString?>.size)
      var name: Unmanaged<CFString>?
      guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr,
        streamSize > 0,
        AudioObjectGetPropertyData(id, &nameKey, 0, nil, &size, &name) == noErr,
        let name
      else { return nil }
      var transport = key(kAudioDevicePropertyTransportType)
      var route: UInt32 = 0
      var routeSize = UInt32(MemoryLayout<UInt32>.size)
      AudioObjectGetPropertyData(id, &transport, 0, nil, &routeSize, &route)
      let wireless =
        route == kAudioDeviceTransportTypeBluetooth || route == kAudioDeviceTransportTypeBluetoothLE
      return TrayAudioDevice(id: id, name: name.takeRetainedValue() as String, wireless: wireless)
    }
  }
  static func use(_ device: AudioDeviceID) -> Bool {
    guard devices.contains(where: { $0.id == device }) else { return false }
    var addr = key(kAudioHardwarePropertyDefaultOutputDevice)
    var output = device
    return AudioObjectSetPropertyData(
      system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &output) == noErr
  }
}

#endif

struct TrayZone: Identifiable {
  let id: String
  let name: String
  static var all: [Self] {
    [
      .init(id: "Europe/London", name: PF("伦敦", "London")),
      .init(id: "America/New_York", name: PF("纽约", "New York")),
      .init(id: "America/Los_Angeles", name: PF("旧金山", "San Francisco")),
      .init(id: "Europe/Berlin", name: PF("柏林", "Berlin")),
      .init(id: "Asia/Dubai", name: PF("迪拜", "Dubai")),
      .init(id: "Asia/Tokyo", name: PF("东京", "Tokyo")),
      .init(id: "Asia/Taipei", name: PF("台北", "Taipei")),
      .init(id: "Asia/Shanghai", name: PF("上海", "Shanghai")),
    ]
  }
}

#if LOCAL_ONLY
@MainActor final class TrayInfo: ObservableObject {
  let battery = "", batteryDetail = "", wifi = "", wifiDetail = "", meeting = ""
  let outputName = "", soundDetail = "", song = "", playerDetail = ""
  let outputs: [TrayAudioDevice] = []
  let outputID: AudioDeviceID = 0
  let availablePlayers: [String] = []
  let player: String? = nil
  let wireless = false, readingAccessories = false, playing = false
  let allowLocation = false, allowCalendar = false
  static func clock(at date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
  static func name(_ bundle: String) -> String { "" }
  func read(_ feature: TrayFeature? = nil) {}
  func erase() {}
  func chooseOutput(_ id: AudioDeviceID) {}
  func checkAccessory() {}
  func requestNetworkName() {}
  func requestMeetings() {}
  func connect(_ id: String) {}
  func playPause() {}
}
#else
@MainActor
final class TrayInfo: NSObject, ObservableObject, CLLocationManagerDelegate {
  @Published var battery = ""
  @Published var batteryDetail = ""
  @Published var wifi = ""
  @Published var wifiDetail = ""
  @Published var meeting = ""
  @Published var outputs: [TrayAudioDevice] = []
  @Published var outputID: AudioDeviceID = 0
  @Published var soundDetail = ""
  @Published var readingAccessories = false
  private var accessoryTask: Task<Void, Never>?
  @Published var song = ""
  @Published var playerDetail = ""
  @Published var player: String?
  @Published var playing = false
  @Published var availablePlayers = [String]()
  @Published var allowLocation = false
  @Published var allowCalendar = false
  private lazy var calendars = EKEventStore()
  private lazy var location: CLLocationManager = {
    let manager = CLLocationManager()
    manager.delegate = self
    return manager
  }()
  private var lastCalendarRead = Date.distantPast
  private var lastPlayerRead = Date.distantPast
  private let prefs = UserDefaults.standard

  func read(_ feature: TrayFeature? = nil) {
    if feature == .battery || feature == nil { readBattery() }
    if feature == .sound || feature == nil {
      outputs = TrayAudio.devices
      let current = TrayAudio.current
      if outputID != current {
        soundDetail = ""
        outputID = current
      }
    }
    if feature == .network || feature == nil { readNetwork() }
    if feature == .clock || feature == nil { readMeeting() }
    if feature == .music || feature == nil { readPlayer() }
  }

  func erase() {
    accessoryTask?.cancel()
    accessoryTask = nil
    readingAccessories = false
    song = ""
    playerDetail = ""
    meeting = ""
    wifi = ""
    wifiDetail = ""
    soundDetail = ""
    player = nil
    availablePlayers = []
    outputs = []
    lastCalendarRead = .distantPast
    lastPlayerRead = .distantPast
  }

  static func clock(at date: Date) -> String {
    let choice = UserDefaults.standard.string(forKey: "trayCity") ?? "Europe/London"
    let zones = TrayZone.all
    let city = zones.first(where: { $0.id == choice }) ?? zones[0]
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm"
    let local = f.string(from: date)
    f.timeZone = TimeZone(identifier: city.id)
    return "\(local)   ·   \(city.name) \(f.string(from: date))"
  }

  private func readBattery() {
    battery = PF("外接电源", "External power")
    batteryDetail = PF("未检测到电池", "No battery detected")
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [AnyObject]
    else { return }
    for source in sources {
      guard
        let data = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue()
          as? [String: Any],
        let value = data[kIOPSCurrentCapacityKey] as? Int,
        let maxCapacity = data[kIOPSMaxCapacityKey] as? Int, maxCapacity > 0
      else { continue }
      let charging = data[kIOPSIsChargingKey] as? Bool == true
      let plugged = data[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
      let percent = min(100, max(0, Int((100 * Double(value) / Double(maxCapacity)).rounded())))
      let sourceName =
        charging
        ? PF("充电中", "Charging") : plugged ? PF("已接电源", "Plugged in") : PF("电池供电", "On battery")
      battery = "\(percent)%   ·   \(sourceName)"
      var info: [String] = []
      if let mins = data[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int,
        mins > 0 && (!plugged || charging)
      {
        let time = PF("\(mins / 60) 小时 \(mins % 60) 分钟", "\(mins / 60)h \(mins % 60)m")
        info.append(
          charging
            ? PF("约 \(time) 充满", "Full in about \(time)") : PF("约剩 \(time)", "About \(time) left"))
      }
      switch data[kIOPSBatteryHealthKey] as? String {
      case kIOPSGoodValue: info.append(PF("健康状况正常", "Health normal"))
      case kIOPSFairValue: info.append(PF("容量下降", "Reduced capacity"))
      case kIOPSPoorValue: info.append(PF("建议检修", "Service recommended"))
      default: break
      }
      if ProcessInfo.processInfo.isLowPowerModeEnabled {
        info.append(PF("低电量模式", "Low power mode"))
      }
      batteryDetail = info.joined(separator: "  ·  ")
      return
    }
  }

  func chooseOutput(_ id: AudioDeviceID) {
    soundDetail = TrayAudio.use(id) ? "" : PF("无法切换到此设备", "Could not switch to this device")
    outputID = TrayAudio.current
  }

  var outputName: String {
    outputs.first(where: { $0.id == outputID })?.name ?? PF("未找到音频输出", "No audio output")
  }
  var wireless: Bool { outputs.first(where: { $0.id == outputID })?.wireless == true }

  /// Read the built-in System Information report on an explicit click only.
  /// Never save the report or show identifiers from other paired devices.
  func checkAccessory() {
    guard wireless, !readingAccessories else { return }
    let name = outputName
    let target = outputID
    readingAccessories = true
    soundDetail = PF("正在读取耳机电量…", "Reading device battery…")
    accessoryTask = Task { [weak self] in
      let value = await Task.detached(priority: .utility) { TrayAccessory.status(for: name) }.value
      guard let self, !Task.isCancelled else { return }
      self.readingAccessories = false
      guard self.outputID == target else { return }
      self.soundDetail = value ?? PF("系统未提供此设备电量", "Battery not reported by this device")
    }
  }

  private func readNetwork() {
    allowLocation = location.authorizationStatus == .notDetermined
    guard let net = CWWiFiClient.shared().interface(), net.powerOn() else {
      wifi = PF("无线网络已关闭", "Wi-Fi off")
      wifiDetail = ""
      return
    }
    let signal = net.rssiValue()
    let connected = signal < 0 && signal > -130
    let permitted = location.authorizationStatus == .authorizedAlways
    let name = permitted ? net.ssid() : nil
    wifi =
      name
      ?? (connected
        ? PF("无线网络已连接", "Wi-Fi connected")
        : permitted ? PF("未连接网络", "No Wi-Fi connection") : PF("无线网络已开启", "Wi-Fi on"))
    var details = [String]()
    if connected {
      details.append("\(signal) dBm")
      details.append(
        signal >= -60 ? PF("强", "Strong") : signal >= -75 ? PF("一般", "Fair") : PF("弱", "Weak"))
    }
    if !permitted { details.append(PF("网络名称需定位授权", "Location access needed for network name")) }
    wifiDetail = details.joined(separator: "  ·  ")
  }

  func requestNetworkName() {
    guard Bundle.main.object(forInfoDictionaryKey: "NSLocationUsageDescription") != nil else {
      return
    }
    location.requestWhenInUseAuthorization()
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    Task { @MainActor [weak self] in self?.readNetwork() }
  }

  func requestMeetings() {
    guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil
    else { return }
    Task { @MainActor in
      let ok = (try? await calendars.requestFullAccessToEvents()) ?? false
      prefs.set(ok, forKey: "trayMeetings")
      lastCalendarRead = .distantPast
      readMeeting()
    }
  }

  private func readMeeting() {
    let status = EKEventStore.authorizationStatus(for: .event)
    allowCalendar =
      status == .notDetermined || status == .fullAccess && !prefs.bool(forKey: "trayMeetings")
    guard status == .fullAccess, prefs.bool(forKey: "trayMeetings") else {
      meeting =
        allowCalendar
        ? PF("可选显示下一场会议", "Next meeting is optional") : PF("未允许读取日历", "Calendar access unavailable")
      return
    }
    let now = Date()
    guard now.timeIntervalSince(lastCalendarRead) > 60 else { return }
    lastCalendarRead = now
    let predicate = calendars.predicateForEvents(
      withStart: now, end: now.addingTimeInterval(7 * 86400), calendars: nil)
    let next = calendars.events(matching: predicate).filter { event in
      !event.isAllDay && event.status != .canceled && event.startDate >= now
        && !(event.attendees ?? []).contains(where: {
          $0.isCurrentUser && $0.participantStatus == .declined
        })
    }.min { $0.startDate < $1.startDate }
    guard let next else {
      meeting = PF("七天内没有即将开始的日程", "No upcoming events in the next week")
      return
    }
    let date = DateFormatter()
    date.dateFormat = Calendar.current.isDateInToday(next.startDate) ? "HH:mm" : "MM/dd HH:mm"
    meeting =
      date.string(from: next.startDate) + "  " + (next.title ?? PF("未命名日程", "Untitled event"))
  }

  static let players = ["com.apple.Music", "com.spotify.client"]
  static func name(_ bundle: String) -> String { bundle == "com.apple.Music" ? "Music" : "Spotify" }

  private func authorized(_ id: String) -> Bool {
    let target = NSAppleEventDescriptor(bundleIdentifier: id)
    return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
      == noErr
  }

  private func script(_ id: String, _ expression: String, prompt: Bool = false)
    -> NSAppleEventDescriptor?
  {
    guard Self.players.contains(id),
      !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty,
      Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") != nil,
      prompt || authorized(id)
    else { return nil }
    // Only fixed expressions and allowlisted player bundle identifiers.
    let script = NSAppleScript(
      source: """
        with timeout of 1 second
          tell application id "\(id)"
            \(expression)
          end tell
        end timeout
        """)
    var err: NSDictionary?
    let result = script?.executeAndReturnError(&err)
    return err == nil ? result : nil
  }

  func connect(_ id: String) {
    if script(id, "return name", prompt: true) != nil {
      prefs.set(true, forKey: "trayPlayer.\(id)")
      lastPlayerRead = .distantPast
      readPlayer()
    } else {
      playerDetail = PF("请检查自动化权限及播放器状态", "Check Automation access and player status")
    }
  }

  func playPause() {
    guard let player else { return }
    _ = script(player, "playpause")
    lastPlayerRead = .distantPast
    readPlayer()
  }

  private func readPlayer() {
    let now = Date()
    guard now.timeIntervalSince(lastPlayerRead) >= 3 else { return }
    lastPlayerRead = now
    availablePlayers = Self.players.filter {
      !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
    }
    player = nil
    playing = false
    song =
      availablePlayers.isEmpty
      ? PF("打开 Music 或 Spotify", "Open Music or Spotify") : PF("暂无正在播放的歌曲", "Nothing playing")
    playerDetail = ""
    for id in availablePlayers where prefs.bool(forKey: "trayPlayer.\(id)") {
      guard
        let data = script(
          id,
          "return {name of current track, artist of current track, duration of current track, player position, player state is playing}"
        ),
        let track = data.atIndex(1)?.stringValue
      else { continue }
      let running = data.atIndex(5)?.booleanValue == true
      if !running && player != nil { continue }
      let duration = (data.atIndex(3)?.doubleValue ?? 0) / (id == "com.spotify.client" ? 1000 : 1)
      let seconds = duration - (data.atIndex(4)?.doubleValue ?? 0)
      let remaining = seconds.isFinite ? Int(min(1_000_000, max(0, seconds.rounded()))) : 0
      let time = String(format: "%d:%02d", remaining / 60, remaining % 60)
      let artist = data.atIndex(2)?.stringValue ?? ""
      song = track
      playing = running
      player = id
      playerDetail = [artist, PF("剩余 \(time)", "\(time) remaining")].filter { !$0.isEmpty }.joined(
        separator: "  ·  ")
      if running { break }
    }
  }
}

enum TrayAccessory {
  static func status(for name: String) -> String? {
    let command = Process()
    let pipe = Pipe()
    command.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
    command.arguments = ["SPBluetoothDataType", "-json", "-timeout", "6"]
    command.standardOutput = pipe
    command.standardError = FileHandle.nullDevice
    do { try command.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    command.waitUntilExit()
    guard command.terminationStatus == 0 else { return nil }
    return battery(in: data, matching: name)
  }

  static func battery(in data: Data, matching name: String) -> String? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let records = root["SPBluetoothDataType"] as? [[String: Any]]
    else { return nil }
    let keys = [
      ("device_batteryLevelLeft", PF("左", "L")), ("device_batteryLevelRight", PF("右", "R")),
      ("device_batteryLevelCase", PF("盒", "Case")), ("device_batteryLevelMain", PF("设备", "Device")),
    ]
    for record in records {
      guard let connected = record["device_connected"] as? [[String: Any]] else { continue }
      for entry in connected {
        guard let device = entry[name] as? [String: Any] else { continue }
        let values = keys.compactMap { key, label -> String? in
          guard let raw = device[key] else { return nil }
          let number = String(describing: raw).replacingOccurrences(of: "%", with: "")
          guard let pct = Int(number), (0...100).contains(pct) else { return nil }
          return "\(label) \(pct)%"
        }
        if !values.isEmpty { return values.joined(separator: "  ·  ") }
      }
    }
    return nil
  }
}

#endif
