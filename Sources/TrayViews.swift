import AppKit
import ApplicationServices
import SwiftUI

private struct TrayFinish: ViewModifier {
  @AppStorage("look") var look = 0
  @ViewBuilder func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
    Group {
      if #available(macOS 26.0, *), look == 0 || look == 1 || look == 3 {
        content.glassEffect(look == 1 ? .clear : .regular, in: shape)
      } else if look == 4 {
        content.background(Color(red: 0.987, green: 0.965, blue: 0.913), in: shape)
      } else if look == 5 {
        content.background(Color(nsColor: .windowBackgroundColor), in: shape)
      } else {
        content.background(.regularMaterial, in: shape)
      }
    }
    .overlay(shape.strokeBorder(.white.opacity(0.3), lineWidth: 0.8))
    .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
  }
}

private struct TrayLine: View {
  @ObservedObject var info: TrayInfo
  let feature: TrayFeature
  var compact = false
  private var detail: String {
    switch feature {
    case .sound: return info.soundDetail
    case .music: return info.playerDetail
    case .battery: return info.batteryDetail
    case .network: return info.wifiDetail
    case .clock: return info.meeting
    }
  }
  @ViewBuilder private var headline: some View {
    switch feature {
    case .clock:
      TimelineView(.periodic(from: Date(), by: 1)) { context in
        Text(TrayInfo.clock(at: context.date)).monospacedDigit()
      }
    case .battery: Text(info.battery)
    case .music: Text(info.song)
    case .sound: Text(info.outputName)
    case .network: Text(info.wifi)
    }
  }
  @ViewBuilder private var controls: some View {
    switch feature {
    case .sound:
      if info.wireless {
        Button {
          info.checkAccessory()
        } label: {
          Image(systemName: "battery.75percent")
        }
        .disabled(info.readingAccessories)
        .help(PF("读取当前蓝牙设备电量", "Read current Bluetooth device battery"))
      }
      if !info.outputs.isEmpty {
        Menu {
          ForEach(info.outputs) { device in
            Button {
              info.chooseOutput(device.id)
            } label: {
              if device.id == info.outputID {
                Label(device.name, systemImage: "checkmark")
              } else {
                Text(device.name)
              }
            }
          }
        } label: {
          Image(systemName: "arrow.triangle.2.circlepath")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help(PF("切换输出", "Switch audio output"))
      }
    case .music:
      if info.player != nil {
        Button {
          info.playPause()
        } label: {
          Image(systemName: info.playing ? "pause.fill" : "play.fill")
        }
        .help(PF("播放或暂停", "Play or pause"))
      } else if !info.availablePlayers.isEmpty {
        Menu(PF("连接", "Connect")) {
          ForEach(info.availablePlayers, id: \.self) { id in
            Button(TrayInfo.name(id)) { info.connect(id) }
          }
        }.menuStyle(.borderlessButton).fixedSize()
      }
    case .network:
      if info.allowLocation && !compact {
        Button(PF("授权", "Allow")) { info.requestNetworkName() }
          .help(PF("允许读取无线网络名称", "Allow reading the Wi-Fi name"))
      }
    case .clock:
      if info.allowCalendar && !compact {
        Button(PF("显示日程", "Calendar")) { info.requestMeetings() }
      }
    case .battery: EmptyView()
    }
  }

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: feature.symbol)
        .font(.system(size: compact ? 13 : 16, weight: .medium))
        .frame(width: compact ? 23 : 33, height: compact ? 23 : 33)
        .background(.primary.opacity(0.08), in: Circle())
      VStack(alignment: .leading, spacing: 3) {
        headline.font(.system(size: compact ? 12 : 13, weight: .semibold))
          .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85)
        if !detail.isEmpty && (!compact || feature == .clock || feature == .music) {
          Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            .lineLimit(compact ? 1 : 2).truncationMode(.tail).help(detail)
        }
      }
      Spacer(minLength: 0)
      controls.controlSize(.small)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct TraySurface: View {
  @ObservedObject var tray: TrayShelf
  @ObservedObject var info: TrayInfo
  let side: Int
  @AppStorage("trayNames") private var names = true
  @AppStorage("trayCollapsed") private var collapsed = false
  @AppStorage("trayDivider") private var divider = false
  @State private var highlight: String?
  @State private var active = false
  @State private var selected: TrayFeature = .clock
  @FocusState private var typing: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var filtered: [TrayEntry] {
    let key = tray.search.trimmingCharacters(in: .whitespacesAndNewlines)
    return key.isEmpty
      ? tray.entries : tray.entries.filter { $0.hint.localizedStandardContains(key) }
  }

  var body: some View {
    Group {
      if let card = tray.feature {
        TrayLine(info: info, feature: card).padding(.horizontal, 3)
      } else {
        VStack(spacing: 9) {
          HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(PF("搜索菜单栏应用", "Search menu bar apps"), text: $tray.search)
              .focused($typing).textFieldStyle(.plain)
              .onSubmit { if let first = filtered.first { tray.activate(first) } }
            if !tray.search.isEmpty {
              Button {
                tray.search = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
              }
              .help(PF("清除搜索", "Clear search"))
            }
            if divider {
              Button {
                tray.setCollapsed(!collapsed)
              } label: {
                Image(
                  systemName: collapsed
                    ? "arrow.left.and.right" : "arrow.right.and.line.vertical.and.arrow.left")
              }.help(
                collapsed
                  ? PF("显示全部图标", "Show all icons")
                  : PF("收起分隔线左侧的图标", "Collapse icons left of the divider"))
            }
            Button {
              tray.refresh()
            } label: {
              Image(systemName: "arrow.clockwise")
            }
            .help(PF("刷新图标", "Refresh icons"))
            Button {
              tray.dismiss()
            } label: {
              Image(systemName: "xmark")
            }
            .help(PF("关闭", "Close"))
          }
          .font(.system(size: 12)).buttonStyle(.plain)
          .padding(.horizontal, 8).frame(height: 29)
          .background(.primary.opacity(0.066), in: Capsule())
          if side != 0 {
            TrayLine(info: info, feature: .music, compact: true)
            TrayLine(info: info, feature: .battery, compact: true)
            TrayLine(info: info, feature: .clock, compact: true)
          } else {
            HStack(spacing: 6) {
              ForEach(TrayFeature.allCases) { item in
                Button {
                  selected = item
                  info.read(item)
                } label: {
                  Image(systemName: item.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity).frame(height: 24)
                    .background(
                      item == selected
                        ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.055),
                      in: Capsule())
                }.buttonStyle(.plain).help(item.name).accessibilityLabel(item.name)
              }
            }
            TrayLine(info: info, feature: selected).frame(minHeight: 42)
          }
          Divider()
          if !tray.notice.isEmpty {
            Text(tray.notice).font(.caption).foregroundStyle(.secondary).lineLimit(2)
          }
          if filtered.isEmpty {
            Spacer(minLength: 0)
            if tray.loading {
              ProgressView().controlSize(.small)
            } else {
              Image(systemName: "menubar.rectangle").font(.title2).foregroundStyle(.secondary)
              Text(emptyText).multilineTextAlignment(.center).font(.callout).foregroundStyle(
                .secondary)
            }
            Spacer(minLength: 0)
          } else {
            ScrollView {
              LazyVGrid(
                columns: [GridItem(.adaptive(minimum: names ? 62 : 41), spacing: 6)], spacing: 7
              ) {
                ForEach(filtered) { item in
                  cell(item)
                }
              }.padding(2)
            }
          }
          if !names, let hovered = filtered.first(where: { $0.id == highlight }) {
            Text(hovered.hint).font(.caption).lineLimit(1).truncationMode(.middle)
          }
          Capsule().fill(.secondary.opacity(0.5)).frame(width: 42, height: 4)
            .frame(width: 86, height: 12).contentShape(Rectangle())
            .gesture(
              DragGesture(minimumDistance: 3).onChanged { _ in tray.dragHandle(end: false) }
                .onEnded { _ in tray.dragHandle(end: true) }
            )
            .help(PF("拖到屏幕左侧或右侧", "Drag to the left or right screen edge"))
        }
      }
    }
    .padding(13)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .modifier(TrayFinish())
    .padding(8)
    .opacity(active ? 1 : 0)
    .scaleEffect(active ? 1 : 0.95, anchor: side == 1 ? .leading : side == 2 ? .trailing : .top)
    .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.18), value: active)
    .onAppear {
      active = true
      typing = tray.pinned && tray.feature == nil
    }
    .onChange(of: tray.pinned) { _, value in typing = value && tray.feature == nil }
  }

  private var emptyText: String {
    if !tray.search.isEmpty { return PF("没有匹配的应用", "No matching apps") }
    if !AXIsProcessTrusted() {
      return PF(
        "在系统设置中允许辅助功能，才能读取菜单栏图标。", "Allow Accessibility in System Settings to list menu bar icons.")
    }
    return PF("没有应用提供可访问的菜单栏图标。", "No accessible menu bar icons found.")
  }

  private func cell(_ item: TrayEntry) -> some View {
    Button {
      tray.activate(item)
    } label: {
      VStack(spacing: 4) {
        Image(nsImage: tray.images[item.id] ?? item.icon)
          .resizable().scaledToFit().frame(width: 29, height: 29)
        if names {
          Text(item.title).lineLimit(1).truncationMode(.middle).font(
            .system(size: 10.5, weight: .medium))
        }
      }
      .frame(maxWidth: .infinity).frame(height: names ? 58 : 41)
      .background(
        Color.primary.opacity(item.id == highlight ? 0.12 : 0.038),
        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { inside in
      if inside { highlight = item.id } else if highlight == item.id { highlight = nil }
    }
    .help(item.hint).accessibilityLabel(item.hint)
    .contextMenu {
      Button(PF("打开原菜单", "Open menu")) { tray.activate(item) }
      if divider {
        Button(PF("显示全部图标", "Show all icons")) { tray.setCollapsed(false) }
      }
    }
  }
}

struct TraySettings: View {
  @ObservedObject var tray: TrayShelf
  @AppStorage("trayHover") private var hover = true
  @AppStorage("trayDivider") private var divider = false
  @AppStorage("trayCollapsed") private var collapsed = false
  @AppStorage("trayEdge") private var edge = 0
  @AppStorage("trayNames") private var names = true
  @AppStorage("trayOriginals") private var originals = false
  @AppStorage("trayCity") private var city = "Europe/London"
  @AppStorage("trayMeetings") private var meetings = false
  @AppStorage("trayPlayer.com.apple.Music") private var music = false
  @AppStorage("trayPlayer.com.spotify.client") private var spotify = false

  var body: some View {
    Section(PF("菜单栏与信息卡", "Menu bar and info cards")) {
      Toggle(PF("悬停显示信息卡", "Show cards on hover"), isOn: $hover)
      Toggle(PF("显示应用名称", "Show app names"), isOn: $names)
      Picker(PF("也可从屏幕边缘展开", "Also open from the edge"), selection: $edge) {
        Text(PF("关闭", "Off")).tag(0)
        Text(PF("左侧", "Left")).tag(1).disabled(TrayShelf.dockIsOn(1))
        Text(PF("右侧", "Right")).tag(2).disabled(TrayShelf.dockIsOn(2))
      }
      if edge != 0 {
        Text(
          PF(
            "与截图架同侧时，上半边打开截图，下半边打开菜单。程序坞所在侧不可用。",
            "On a shared edge, screenshots open above the midpoint and the menu below. The Dock edge is unavailable."
          )
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      Picker(PF("第二时区", "Second time zone"), selection: $city) {
        ForEach(TrayZone.all) { zone in Text(zone.name).tag(zone.id) }
      }
      Toggle(PF("使用原菜单栏图标", "Use original menu bar icons"), isOn: $originals)
        .onChange(of: originals) { _, _ in tray.refresh() }
      Text(
        PF(
          "只有已允许屏幕录制且系统能单独提供图标时才显示原图，否则使用应用图标。",
          "Originals need Screen Recording and a separate status window. Otherwise the app icon is shown."
        )
      )
      .font(.caption).foregroundStyle(.secondary)
      Button(PF("打开应用面板", "Open apps panel")) { tray.toggle() }
    }
    Section(PF("可选收纳", "Optional icon grouping")) {
      Toggle(PF("显示菜单栏分隔线", "Show a menu bar divider"), isOn: $divider)
        .onChange(of: divider) { _, newValue in
          if !newValue { tray.setCollapsed(false) }
          tray.configure()
        }
      if divider {
        Text(
          PF(
            "按住 ⌘ 拖动图标到分隔线左侧，再选择收起。请将箭头留在右侧。点击收起的应用时会暂时展开菜单栏。",
            "Command-drag icons left of the divider, keep the arrow on its right, then collapse. Opening a tucked item temporarily expands the bar."
          )
        )
        .font(.caption).foregroundStyle(.secondary)
        Button(
          collapsed
            ? PF("恢复全部图标", "Restore all icons")
            : PF("收起分隔线左侧图标", "Collapse icons left of the divider")
        ) {
          tray.setCollapsed(!collapsed)
        }
        if !tray.notice.isEmpty { Text(tray.notice).font(.caption).foregroundStyle(.secondary) }
      }
      Text(
        PF(
          "只使用系统允许的图标和分隔空间。部分系统版本或不可移动的项目可能不支持收起。暂停或退出会释放空间。",
          "Only accessible items and status-bar spacing are used. Some macOS versions and fixed items do not support grouping. Pausing or quitting releases the space."
        )
      )
      .font(.caption).foregroundStyle(.secondary)
    }
    Section(PF("可选信息", "Optional information")) {
      Button(meetings ? PF("停止显示日程", "Hide upcoming events") : PF("显示下一场会议…", "Show next meeting…"))
      {
        if meetings {
          meetings = false
          tray.info.read(.clock)
        } else {
          tray.info.requestMeetings()
        }
      }
      Button(PF("允许读取 Wi-Fi 名称…", "Allow Wi-Fi network name…")) { tray.info.requestNetworkName() }
      HStack {
        Button(music ? PF("断开 Music", "Disconnect Music") : PF("连接 Music…", "Connect Music…")) {
          if music {
            music = false
            tray.info.erase()
          } else {
            tray.info.connect("com.apple.Music")
          }
        }
        Button(
          spotify ? PF("断开 Spotify", "Disconnect Spotify") : PF("连接 Spotify…", "Connect Spotify…")
        ) {
          if spotify {
            spotify = false
            tray.info.erase()
          } else {
            tray.info.connect("com.spotify.client")
          }
        }
      }
      Text(
        PF(
          "请先启动播放器。读取歌名和控制播放需要自动化授权。日历、Wi-Fi 和播放器信息仅在本机使用。",
          "Start the player first. Track names and playback controls need Automation access. Calendar, Wi-Fi and player information stays on this Mac."
        )
      )
      .font(.caption).foregroundStyle(.secondary)
    }
  }
}
