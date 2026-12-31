import AVKit
import PDFKit
import SwiftUI

struct EditControls: View {
  @ObservedObject var model: EditSession
  let op: EditOp
  @State var shape = 0
  @State var customColor: Color = .blue
  @State var stroke = [CGPoint]()
  @State var dragged: CGRect?
  @State var anchor: CGPoint?
  var c: EditConfig { model.config }
  var kind: EditKind { model.kind }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.preparing {
        HStack {
          Spacer()
          ProgressView().controlSize(.small)
          Text(PF("正在读取…", "Reading…"))
          Spacer()
        }.padding(.vertical, 16)
      } else {
        options
      }
    }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
  }
  func segments(_ items: [String]) -> some View {
    Picker("", selection: $model.config.selection) {
      ForEach(items.indices, id: \.self) { i in Text(items[i]).tag(i) }
    }.labelsHidden().pickerStyle(.segmented)
  }
  func note(_ message: String) -> some View {
    Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(
      horizontal: false, vertical: true)
  }
  @ViewBuilder var options: some View {
    switch op {
    case .smaller:
      if kind == .photo {
        HStack {
          Text(PF("图像质量", "Quality"))
          Slider(value: $model.config.amount, in: 0.22...0.98)
          Text(c.amount, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(
            width: 48)
        }
        note(PF("导出为 JPEG。透明背景会变为白色。", "Exports a JPEG. Transparent areas become white."))
      } else if kind == .audio {
        segments(["64 kbps", "96 kbps", "128 kbps"])
        note(PF("导出为 M4A 音频。", "Exports M4A audio."))
      } else {
        segments([PF("中等", "Medium"), "720p", "1080p"])
      }
    case .convert:
      segments(
        kind == .photo ? EditConfig.photoTypes : kind == .audio ? ["M4A", "WAV"] : ["MP4", "MOV"])
    case .backdrop:
      segments([
        PF("白色", "White"), PF("灰色", "Gray"), PF("黑色", "Black"), PF("虚化", "Blur"), PF("自选", "Color"),
      ])
      if c.selection == 4 {
        ColorPicker(PF("背景颜色", "Background"), selection: $customColor, supportsOpacity: false)
          .onChange(of: customColor) { _, value in
            if let rgb = NSColor(value).usingColorSpace(.deviceRGB) {
              model.config.background = CIColor(
                red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
            }
          }
      }
    case .resize:
      segments([PF("缩小一半", "Half size"), PF("设置长边", "Long side")])
      if c.selection == 1 {
        HStack {
          TextField("2048", text: $model.config.width).frame(width: 80)
          Text("px")
          Spacer()
          ForEach(["512", "1080", "2048"], id: \.self) { s in Button(s) { model.config.width = s } }
        }
      }
    case .toPDF where kind == .other:
      if let app = EditOffice.installed(for: model.source) {
        Text(PF("使用 \(app.name) 导出 PDF", "Export to PDF with \(app.name)")).font(.headline)
        note(
          PF(
            "确认后将打开文档临时副本。首次使用时，请在系统提示中允许控制 \(app.name)。原文件保持不变。",
            "This opens a temporary copy. When prompted by macOS, allow this app to control \(app.name). Your original stays unchanged."
          ))
      }
    case .collage, .join, .toPDF:
      if op == .collage { segments([PF("网格", "Grid"), PF("横排", "Row")]) }
      note(PF("按以下顺序合成。使用箭头调整顺序。", "Files are combined in this order. Use the arrows to reorder."))
      ScrollView {
        VStack(spacing: 8) {
          ForEach(model.files.indices, id: \.self) { i in
            HStack {
              Text("\(i+1)").foregroundStyle(.secondary).monospacedDigit().frame(width: 20)
              Text(model.files[i].lastPathComponent).lineLimit(1).truncationMode(.middle)
              Spacer()
              Button {
                if i > 0 { model.files.swapAt(i, i - 1) }
              } label: {
                Image(systemName: "arrow.up")
              }.disabled(i == 0)
              Button {
                if i + 1 < model.files.count { model.files.swapAt(i, i + 1) }
              } label: {
                Image(systemName: "arrow.down")
              }.disabled(i == model.files.count - 1)
            }
          }
        }
      }.frame(height: min(CGFloat(model.files.count) * 32, 200))
    case .crop:
      Picker("", selection: $shape) {
        ForEach([PF("自由", "Free"), "1:1", "4:5", "16:9", "9:16"].indices, id: \.self) { i in
          Text([PF("自由", "Free"), "1:1", "4:5", "16:9", "9:16"][i]).tag(i)
        }
      }.labelsHidden().pickerStyle(.segmented).onChange(of: shape) { _, _ in resetCrop() }
      interactivePreview
      HStack {
        note(PF("拖动图像以选择范围。", "Drag on the image to select a region."))
        Spacer()
        Button(PF("重置", "Reset")) { resetCrop() }
      }
    case .speed:
      Picker(PF("倍速", "Speed"), selection: $model.config.speed) {
        ForEach([0.5, 1.25, 1.5, 2.0], id: \.self) { v in Text("\(v.formatted())×").tag(v) }
      }.labelsHidden().pickerStyle(.segmented)
    case .trim, .gif, .split, .frames:
      if kind == .pdf {
        segments([PF("每页一份", "Every page"), PF("分成两份", "Two parts")])
        if c.selection == 1 {
          TextField(PF("从第几页之后拆分", "Split after page"), text: $model.config.ranges)
        }
        note(PF("共 \(model.pages) 页。", "\(model.pages) pages."))
      } else if op == .frames {
        segments([PF("均匀取 10 张", "10 frames"), PF("每秒一张", "Every second")])
        note(PF("按时间排序，导出为 PNG 图片。", "Exports PNG images in chronological order."))
      } else {
        timeline
      }
    case .pages:
      note(PF("共 \(model.pages) 页，支持逗号和区间。", "\(model.pages) pages. Enter page numbers or ranges."))
      TextField("1-3, 5", text: $model.config.ranges)
    case .redact, .sign:
      HStack {
        Stepper(
          "\(c.page+1) / \(model.pages)", value: $model.config.page, in: 0...max(0, model.pages - 1)
        ).fixedSize().onChange(of: c.page) { _, _ in model.loadPage() }
        Spacer()
        if op == .redact {
          Button(PF("自动识别", "Detect"), action: model.detect)
          Button(PF("清空本页", "Clear page")) { model.config.masks[c.page] = [] }
        } else {
          Button(PF("清除签名", "Clear signature")) {
            stroke = []
            model.clearSignature()
          }
        }
      }
      interactivePreview
      if op == .sign {
        signaturePad
      } else {
        let total = c.masks.values.reduce(0) { $0 + $1.count }
        note(
          PF(
            "共遮盖 \(total) 处。拖动添加，点按取消。自动检测可能遗漏，请逐页检查。副本会栅格化。",
            "\(total) areas. Drag to add, click to remove. Detection can miss details. Check all pages. Output is flattened to pixels."
          ))
      }
    case .password:
      SecureField(PF("输入打开文档的密码", "Enter a password to open this PDF"), text: $model.config.secret)
      note(PF("请自行保存密码，本机不会记录。", "Keep the password safe. It won’t be stored."))
    case .rename:
      TextField(PF("新文件名", "New file name"), text: $model.config.name)
      note(PF("这会重命名原文件。请保留扩展名。", "Renames the original file. Keep the extension."))
    default: EmptyView()
    }
  }
  var timeline: some View {
    VStack(alignment: .leading, spacing: 9) {
      if let player = model.player {
        EditPlayer(player: player).frame(height: kind == .video ? 212 : 65).clipShape(
          RoundedRectangle(cornerRadius: 11))
      }
      if model.duration > 0 {
        if kind == .video && model.thumbnails.count == 10 {
          GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
              HStack(spacing: 0) {
                ForEach(model.thumbnails.indices, id: \.self) { i in
                  Image(nsImage: model.thumbnails[i]).resizable().scaledToFill().frame(
                    width: w / 10, height: 52
                  ).clipped()
                }
              }
              if op == .split {
                Rectangle().fill(.yellow).frame(width: 3).offset(x: c.start / model.duration * w)
              } else {
                let x = c.start / model.duration * w
                let span = max(1, (c.end - c.start) / model.duration * w)
                Rectangle().fill(Color.black.opacity(0.45)).frame(width: x)
                Rectangle().fill(Color.black.opacity(0.45)).frame(width: max(0, w - x - span))
                  .offset(x: x + span)
                RoundedRectangle(cornerRadius: 7).strokeBorder(.yellow, lineWidth: 3).frame(
                  width: span
                ).offset(x: x)
              }
            }.clipShape(RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
              .gesture(
                DragGesture(minimumDistance: 0).onChanged { v in
                  let s = max(0, min(model.duration, v.location.x / w * model.duration))
                  if op == .split || abs(c.start - s) < abs(c.end - s) {
                    model.config.start = min(s, c.end)
                  } else {
                    model.config.end = max(c.start, s)
                  }
                })
          }.frame(height: 52)
        }
        timeSelect(op == .split ? PF("分割", "Split") : PF("起点", "Start"), $model.config.start)
        if op != .split { timeSelect(PF("终点", "End"), $model.config.end) }
        note(
          PF("总时长 \(duration(model.duration)) 秒", "Duration \(duration(model.duration)) s")
            + (op == .gif ? PF(" · 动图最长 30 秒", " · GIF up to 30 seconds") : ""))
      }
    }
  }
  func duration(_ t: Double) -> String { String(format: "%.2f", t) }
  func timeSelect(_ label: String, _ t: Binding<Double>) -> some View {
    HStack {
      Text(label).frame(width: 42, alignment: .leading)
      Slider(value: t, in: 0...model.duration)
      TextField("0.00", value: t, format: .number.precision(.fractionLength(2))).frame(width: 78)
        .monospacedDigit()
    }.onChange(of: t.wrappedValue) { _, time in
      if !time.isFinite || time < 0 || time > model.duration {
        t.wrappedValue = min(model.duration, max(0, time.isFinite ? time : 0))
        return
      }
      model.player?.pause()
      model.player?.seek(to: EditTask.clock(time), toleranceBefore: .zero, toleranceAfter: .zero)
    }
  }
  func resetCrop() {
    guard let pic = model.preview else { return }
    let ratio = [0, 1.0, 0.8, 16.0 / 9.0, 9.0 / 16.0][shape] * pic.size.height / pic.size.width
    let w = ratio <= 0 ? 1 : min(1, ratio)
    let h = ratio <= 0 ? 1 : min(1, 1 / ratio)
    model.config.crop = CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
  }
  @ViewBuilder var interactivePreview: some View {
    if let pic = model.preview {
      let maxHeight: CGFloat = op == .sign ? 245 : 316
      let s = min(405 / pic.size.width, maxHeight / pic.size.height)
      let size = CGSize(width: pic.size.width * s, height: pic.size.height * s)
      ZStack(alignment: .topLeading) {
        Image(nsImage: pic).resizable().frame(width: size.width, height: size.height)
        Canvas { ctx, _ in
          let transform = CGAffineTransform(scaleX: size.width, y: size.height)
          if op == .crop {
            let rect = c.crop.applying(transform)
            var dim = Path(CGRect(origin: .zero, size: size))
            dim.addRect(rect)
            ctx.fill(dim, with: .color(.black.opacity(0.58)), style: FillStyle(eoFill: true))
            ctx.stroke(Path(rect), with: .color(.white), lineWidth: 3)
            for i in 1...2 {
              let x = rect.minX + CGFloat(i) * rect.width / 3
              let y = rect.minY + CGFloat(i) * rect.height / 3
              var rule = Path()
              rule.move(to: CGPoint(x: x, y: rect.minY))
              rule.addLine(to: CGPoint(x: x, y: rect.maxY))
              rule.move(to: CGPoint(x: rect.minX, y: y))
              rule.addLine(to: CGPoint(x: rect.maxX, y: y))
              ctx.stroke(rule, with: .color(.white.opacity(0.57)), lineWidth: 0.7)
            }
          } else if op == .redact {
            for mask in c.masks[c.page] ?? [] {
              ctx.fill(Path(mask.applying(transform)), with: .color(.black))
            }
            if let r = dragged {
              ctx.fill(Path(r.applying(transform)), with: .color(.black.opacity(0.85)))
            }
          } else {
            let sign = c.signature.applying(transform)
            ctx.stroke(
              Path(sign), with: .color(.blue), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            for path in c.strokes {
              ctx.stroke(signaturePath(path, sign), with: .color(.indigo), lineWidth: 1.3)
            }
          }
        }
      }.frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .gesture(selectionGesture(size)).frame(maxWidth: .infinity)
    }
  }
  func normalized(_ point: CGPoint, _ size: CGSize) -> CGPoint {
    CGPoint(x: max(0, min(1, point.x / size.width)), y: max(0, min(1, point.y / size.height)))
  }
  func selectionGesture(_ size: CGSize) -> some Gesture {
    DragGesture(minimumDistance: 0).onChanged { v in
      let a = normalized(v.startLocation, size)
      let b = normalized(v.location, size)
      var box = CGRect(
        x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
      if op == .crop && box.width > 0.01 && box.height > 0.01 {
        if shape > 0 {
          let ratio = [1.0, 1, 0.8, 16.0 / 9.0, 9.0 / 16.0][shape] * size.height / size.width
          box.size.width = min(box.width, box.height * ratio)
          box.size.height = box.width / ratio
          if b.x < a.x { box.origin.x = a.x - box.width }
          if b.y < a.y { box.origin.y = a.y - box.height }
        }
        model.config.crop = box
      } else if op == .redact {
        dragged = box
      } else if op == .sign {
        model.config.signature.origin = CGPoint(
          x: max(0, min(1 - c.signature.width, b.x - c.signature.width / 2)),
          y: max(0, min(1 - c.signature.height, b.y - c.signature.height / 2)))
      }
    }.onEnded { v in
      defer { dragged = nil }
      guard op == .redact else { return }
      if let b = dragged, b.width > 0.004, b.height > 0.004 {
        model.config.masks[c.page, default: []].append(b)
      } else if let i = c.masks[c.page]?.lastIndex(where: {
        $0.contains(normalized(v.location, size))
      }) {
        model.config.masks[c.page]?.remove(at: i)
      }
    }
  }
  func signaturePath(_ points: [CGPoint], _ box: CGRect) -> Path {
    var path = Path()
    for (i, p) in points.enumerated() {
      let v = CGPoint(x: box.minX + p.x * box.width, y: box.minY + p.y * box.height)
      if i == 0 { path.move(to: v) } else { path.addLine(to: v) }
    }
    return path
  }
  var signaturePad: some View {
    VStack(alignment: .leading, spacing: 7) {
      note(PF("在白框内签名，再点按页面放置。", "Sign below, then click on the page to place."))
      HStack {
        Canvas { ctx, size in
          for path in c.strokes + [stroke] {
            ctx.stroke(
              signaturePath(path, CGRect(origin: .zero, size: size)), with: .color(.black),
              lineWidth: 2)
          }
        }.frame(width: 256, height: 80).background(.white, in: RoundedRectangle(cornerRadius: 8))
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0).onChanged { v in
              stroke.append(normalized(v.location, CGSize(width: 256, height: 80)))
            }.onEnded { _ in
              if stroke.count > 1 { model.config.strokes.append(stroke) }
              stroke = []
            })
        VStack(alignment: .leading) {
          Text(PF("签名大小", "Size")).font(.caption)
          Slider(value: $model.config.signature.size.width, in: 0.15...0.55).onChange(
            of: c.signature.width
          ) { _, v in
            guard let pic = model.preview else { return }
            let h = min(0.5, v * pic.size.width / pic.size.height / 3.2)
            model.config.signature.size.height = h
            model.config.signature.origin = CGPoint(
              x: min(1 - v, c.signature.minX), y: min(1 - h, c.signature.minY))
          }
        }
      }
      Toggle(
        PF("仅在退出浮光前记住签名", "Remember signature until PaneFlow quits"),
        isOn: Binding(get: { model.keepSign }, set: model.setRemember)
      ).toggleStyle(.checkbox)
    }
  }
}

private struct EditPlayer: NSViewRepresentable {
  let player: AVPlayer
  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .inline
    view.player = player
    return view
  }
  func updateNSView(_ view: AVPlayerView, context: Context) {
    if view.player !== player { view.player = player }
  }
  static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player = nil }
}
