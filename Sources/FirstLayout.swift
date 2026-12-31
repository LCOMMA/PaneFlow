import SwiftUI

struct LayoutUndoButton: View {
  @ObservedObject var arrange: Arrange
  var body: some View {
    Button(PF("撤销", "Undo")) { arrange.undo() }.disabled(!arrange.canUndo)
  }
}

/// The same proportion is passed to Arrange only after the user clicks Apply.
/// The preview never queries or captures a real window.
struct FirstLayout: View {
  @ObservedObject var app: FlowApp
  @ObservedObject var arrange: Arrange
  @State private var count = 2
  @State private var percent = 55
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private func pane(_ symbol: String, _ name: String, _ primary: Bool) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: 8).fill(
        primary
          ? Color(red: 0.15, green: 0.15, blue: 0.14) : Color(red: 0.97, green: 0.95, blue: 0.91))
      VStack(spacing: 5) {
        HStack(spacing: 3) {
          ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 4, height: 4) }
          Spacer()
        }.opacity(0.45)
        Spacer(minLength: 0)
        Label(name, systemImage: symbol).font(.system(size: 12, weight: .semibold))
          .lineLimit(1).minimumScaleFactor(0.85)
        Spacer(minLength: 4)
      }.padding(.horizontal, 9).padding(.vertical, 7)
    }.foregroundStyle(primary ? Color.white : Color.black.opacity(0.77))
      .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
  }
  private func update(_ value: Int) { percent = min(70, max(30, value)) }
  private var board: some View {
    GeometryReader { g in
      let width = max(1, g.size.width - 36)
      let left = width * Double(percent) / 100
      HStack(spacing: 0) {
        pane("macwindow", PF("主窗口", "Main window"), true).frame(width: left)
        ZStack {
          Capsule().fill(Color.black.opacity(0.38)).frame(width: 4, height: 34)
          Image(systemName: "arrow.left.and.right").font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 23, height: 23).background(Circle().fill(.black))
        }.frame(width: 18).frame(maxHeight: .infinity).contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("splitPreview")).onChanged {
              e in
              update(Int(((e.location.x - 18) * 100 / width).rounded()))
            }
          )
          .accessibilityElement().accessibilityLabel(PF("主窗口宽度", "Main window width"))
          .accessibilityValue("\(percent)%")
          .accessibilityAdjustableAction { dir in update(percent + (dir == .increment ? 5 : -5)) }
          .help(PF("左右拖动以调整分割比例", "Drag left or right to resize"))
          .zIndex(2)
        VStack(spacing: 6) {
          pane("doc.text", PF("参考资料", "Reference"), false)
          if count == 3 { pane("square.and.pencil", PF("笔记", "Notes"), false) }
        }.frame(width: width - left)
      }.padding(9).frame(width: g.size.width, height: g.size.height)
        .background(
          LinearGradient(
            colors: [
              Color(red: 0.83, green: 0.83, blue: 0.8), Color(red: 0.68, green: 0.69, blue: 0.69),
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .coordinateSpace(name: "splitPreview")
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: count)
    }.frame(height: 134)
  }
  var body: some View {
    Section {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text(PF("试试分屏", "Try a split")).font(.headline)
          Spacer()
          Text("\(percent) : \(100-percent)").monospacedDigit().foregroundStyle(.secondary)
          Picker(PF("窗口数量", "Windows"), selection: $count) {
            Text(PF("两窗", "Two")).tag(2)
            Text(PF("三窗", "Three")).tag(3)
          }.labelsHidden().pickerStyle(.segmented).frame(width: 123)
        }
        board
        #if LOCAL_ONLY
        Text(PF("沙盒版仅预览布局，不移动其他应用的窗口。", "Local previews layouts without moving other apps’ windows."))
          .font(.callout).foregroundStyle(.secondary)
        #else
        Text(
          PF(
            "拖动中间的分隔线预览。点「套用」后才会排列前面的 \(count) 个窗口，可从菜单栏撤销。",
            "Drag the divider to preview. Apply arranges the front \(count) windows. Undo from the menu bar."
          )
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        #endif
        HStack {
          #if !LOCAL_ONLY
          if app.trusted {
            Button(PF("套用到窗口", "Apply to windows")) {
              arrange.quick(count, ratio: Double(percent) / 100)
            }.buttonStyle(.borderedProminent)
            if arrange.canUndo {
              Button(PF("撤销布局", "Undo layout")) { arrange.undo() }
            }
          } else {
            Button(PF("选择应用…", "Choose apps…")) { app.request() }.buttonStyle(
              .borderedProminent)
            Text(PF("预览无需授权", "No access needed for preview")).font(.caption).foregroundStyle(
              .secondary)
          }
          #endif
          Spacer()
          Button(PF("对半分", "50 / 50")) { percent = 50 }
        }
      }.padding(.vertical, 5)
    }
  }
}
