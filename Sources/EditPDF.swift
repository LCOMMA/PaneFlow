import AppKit
import CoreText
import NaturalLanguage
import PDFKit
import Vision

extension EditTask {
  static func indices(_ input: String, _ count: Int) throws -> [Int] {
    var pages = [Int]()
    let reason = EditFailure(
      PF("页码超出范围，请输入 1 到 \(count) 的页码或区间。", "Enter page numbers or ranges between 1 and \(count)."))
    for part in input.replacingOccurrences(of: "，", with: ",").replacingOccurrences(
      of: " ", with: ""
    ).split(separator: ",", omittingEmptySubsequences: false) {
      let ab = part.split(separator: "-", omittingEmptySubsequences: false)
      guard (1...2).contains(ab.count), let start = Int(ab[0]), let end = Int(ab.last!), start >= 1,
        start <= end, end <= count
      else { throw reason }
      guard pages.count + (end - start + 1) <= max(count, 500) else { throw reason }
      pages.append(contentsOf: (start - 1)..<end)
    }
    if pages.isEmpty { throw reason }
    return pages
  }
  static func pageSize(_ page: PDFPage) -> CGSize {
    let b = page.bounds(for: .cropBox)
    return page.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
  }
  static func graphic(_ page: PDFPage, limit: CGFloat = 3600) throws -> CGImage {
    let size = pageSize(page)
    guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else {
      throw EditFailure(PF("页面尺寸无效。", "Invalid page size."))
    }
    let s = min(2.5, limit / max(size.width, size.height))
    let ctx = try canvas(
      max(1, Int((size.width * s).rounded())), max(1, Int((size.height * s).rounded())))
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
    ctx.scaleBy(x: s, y: s)
    page.draw(with: .cropBox, to: ctx)
    guard let result = ctx.makeImage() else {
      throw EditFailure(PF("无法渲染此页。", "This page could not be rendered."))
    }
    return result
  }
  static func autoMask(_ url: URL) throws -> [Int: [CGRect]] {
    guard let doc = PDFDocument(url: url), !doc.isLocked else {
      throw EditFailure(PF("无法打开 PDF。", "Could not open this PDF."))
    }
    let detect = try NSDataDetector(
      types: NSTextCheckingResult.CheckingType.address.rawValue
        | NSTextCheckingResult.CheckingType.phoneNumber.rawValue
        | NSTextCheckingResult.CheckingType.link.rawValue)
    let re = try NSRegularExpression(
      pattern:
        #"(?i)(?:[\w.\-+]+@[\w.\-]+\.[a-z]{2,}|\+?\d(?:[ .()\-\d]{3,})\d|(?:姓名|住址|地址|名字|收件人|寄件人|name|address)\s*[:：].*)"#
    )
    var masks = [Int: [CGRect]]()
    for i in 0..<doc.pageCount {
      try Task.checkCancellation()
      guard let page = doc.page(at: i) else { continue }
      try autoreleasepool {
        let results = try recognize(graphic(page, limit: 2400))
        for r in results {
          guard let line = r.topCandidates(1).first?.string else { continue }
          let range = NSRange(line.startIndex..., in: line)
          var found =
            detect.firstMatch(in: line, range: range) != nil
            || re.firstMatch(in: line, range: range) != nil
          if !found {
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = line
            tagger.enumerateTags(
              in: line.startIndex..<line.endIndex, unit: .word, scheme: .nameType,
              options: [.joinNames]
            ) { tag, _ in
              if tag == .personalName {
                found = true
                return false
              }
              return true
            }
          }
          if found {
            let b = r.boundingBox
            masks[i, default: []].append(
              CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height).insetBy(
                dx: -0.003, dy: -0.003
              ).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)))
          }
        }
      }
    }
    return masks
  }
  private func flatten(_ doc: PDFDocument, _ out: URL) throws {
    if op == .redact && c.masks.values.allSatisfy({ $0.isEmpty }) {
      throw EditFailure(PF("先在页面上拖出需要遮盖的区域。", "Mark the areas to redact first."))
    }
    guard let ctx = CGContext(out as CFURL, mediaBox: nil, nil) else {
      throw EditFailure(PF("无法创建 PDF。", "Could not create a PDF."))
    }
    defer { ctx.closePDF() }
    var recognized = 0
    for i in 0..<doc.pageCount {
      try Task.checkCancellation()
      guard let page = doc.page(at: i) else {
        throw EditFailure(PF("无法读取第 \(i+1) 页。", "Could not read page \(i+1)."))
      }
      try autoreleasepool {
        var box = CGRect(origin: .zero, size: Self.pageSize(page))
        var image = try Self.graphic(page)
        if op == .redact {
          // Flatten into a NEW pixel buffer before writing. Underlying glyphs and pixels are discarded.
          let pixels = try Self.canvas(image.width, image.height)
          let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
          pixels.draw(image, in: r)
          pixels.setFillColor(CGColor(gray: 0, alpha: 1))
          pixels.setShouldAntialias(false)
          for b in c.masks[i] ?? [] {
            pixels.fill(
              CGRect(
                x: b.minX * r.width, y: (1 - b.maxY) * r.height, width: b.width * r.width,
                height: b.height * r.height
              ).integral.insetBy(dx: -1, dy: -1))
          }
          guard let clean = pixels.makeImage() else {
            throw EditFailure(PF("第 \(i+1) 页遮盖失败。", "Redaction failed on page \(i+1)."))
          }
          image = clean
        }
        ctx.beginPage(mediaBox: &box)
        ctx.draw(image, in: box)
        if op == .searchable {
          ctx.setTextDrawingMode(.invisible)
          for item in try Self.recognize(image) {
            guard let phrase = item.topCandidates(1).first?.string else { continue }
            let bounds = item.boundingBox.applying(
              CGAffineTransform(scaleX: box.width, y: box.height))
            let attr = NSAttributedString(
              string: phrase,
              attributes: [.font: NSFont.systemFont(ofSize: max(1, bounds.height * 0.88))])
            let line = CTLineCreateWithAttributedString(attr)
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.textMatrix = CGAffineTransform(scaleX: bounds.width / max(width, 1), y: 1)
            ctx.textPosition = CGPoint(x: bounds.minX, y: bounds.minY + 0.12 * bounds.height)
            CTLineDraw(line, ctx)
            recognized += 1
          }
        }
        ctx.endPage()
      }
    }
    if op == .searchable && recognized == 0 {
      throw EditFailure(PF("未识别到文字。", "No text detected."))
    }
  }
  func document() throws -> [URL] {
    guard let doc = PDFDocument(url: source), !doc.isLocked, doc.pageCount > 0 else {
      throw EditFailure(PF("PDF 已锁定或无法读取。", "PDF is locked or unreadable."))
    }
    guard doc.allowsCopying, doc.allowsDocumentChanges else {
      throw EditFailure(PF("此文档禁止复制或编辑。", "This document does not allow copying or editing."))
    }
    let out = output("pdf")
    func save(_ file: PDFDocument, _ url: URL, _ opts: [PDFDocumentWriteOption: Any] = [:]) throws {
      guard file.write(to: url, withOptions: opts) else {
        throw EditFailure(PF("无法写入 PDF。", "Could not save this PDF."))
      }
    }
    func subset(_ pages: [Int]) throws -> PDFDocument {
      let result = PDFDocument()
      for index in pages {
        guard let page = doc.page(at: index)?.copy() as? PDFPage else {
          throw EditFailure(PF("无法复制页面。", "Could not copy a page."))
        }
        result.insert(page, at: result.pageCount)
      }
      return result
    }
    switch op {
    case .join:
      for file in files.dropFirst() {
        try Task.checkCancellation()
        guard let other = PDFDocument(url: file), !other.isLocked, other.allowsCopying else {
          throw EditFailure(
            PF("无法读取 \(file.lastPathComponent)。", "Could not read \(file.lastPathComponent)."))
        }
        for i in 0..<other.pageCount {
          guard let page = other.page(at: i)?.copy() as? PDFPage else {
            throw EditFailure(PF("无法合并页面。", "Could not combine pages."))
          }
          doc.insert(page, at: doc.pageCount)
        }
      }
      try save(doc, out)
    case .pages: try save(subset(Self.indices(c.ranges, doc.pageCount)), out)
    case .smaller:
      try save(doc, out, [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true])
    case .password:
      guard !c.secret.isEmpty else {
        throw EditFailure(PF("请输入打开文档的密码。", "Enter a password to open this PDF."))
      }
      try save(doc, out, [.ownerPasswordOption: c.secret, .userPasswordOption: c.secret])
      guard let locked = PDFDocument(url: out), locked.isLocked,
        locked.unlock(withPassword: c.secret)
      else {
        throw EditFailure(
          PF("无法验证新文档的密码，请换一个密码。", "Could not verify the password. Try another one."))
      }
    case .split, .frames:
      var urls = [URL]()
      if op == .split && c.selection == 1 {
        guard let n = Int(c.ranges), n > 0, n < doc.pageCount else {
          throw EditFailure(PF("请输入最后一页之前的页码。", "Enter a page before the last one."))
        }
        for (i, r) in [Array(0..<n), Array(n..<doc.pageCount)].enumerated() {
          let item = output("pdf", " \(i+1)")
          try save(subset(r), item)
          urls.append(item)
        }
      } else {
        for i in 0..<doc.pageCount {
          try Task.checkCancellation()
          let item = output(op == .frames ? "png" : "pdf", String(format: " %03d", i + 1))
          try autoreleasepool {
            if op == .frames, let page = doc.page(at: i) {
              try Self.saveImage(Self.graphic(page), item)
            } else {
              try save(subset([i]), item)
            }
          }
          urls.append(item)
        }
      }
      return urls
    case .redact, .searchable: try flatten(doc, out)
    case .numbers, .sign:
      for i in 0..<doc.pageCount where op == .numbers || c.page == i {
        guard let page = doc.page(at: i), let ref = page.pageRef else {
          throw EditFailure(PF("无法读取页面。", "Could not read this page."))
        }
        let box = CGRect(origin: .zero, size: Self.pageSize(page))
        let inv = ref.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true)
          .inverted()
        if op == .sign {
          guard c.strokes.contains(where: { $0.count > 1 }) else {
            throw EditFailure(PF("请先在签名板上签名。", "Draw your signature first."))
          }
          let annotation = PDFAnnotation(
            bounds: page.bounds(for: .cropBox), forType: .ink, withProperties: nil)
          annotation.color = NSColor(calibratedRed: 0.03, green: 0.09, blue: 0.19, alpha: 1)
          let border = PDFBorder()
          border.lineWidth = max(1, c.signature.width * box.width / 135)
          annotation.border = border
          for stroke in c.strokes {
            let p = NSBezierPath()
            for (i, pt) in stroke.enumerated() {
              var spot = CGPoint(
                x: (c.signature.minX + pt.x * c.signature.width) * box.width,
                y: (1 - c.signature.minY - pt.y * c.signature.height) * box.height
              ).applying(inv)
              spot.x -= annotation.bounds.minX
              spot.y -= annotation.bounds.minY
              if i == 0 { p.move(to: spot) } else { p.line(to: spot) }
            }
            annotation.add(p)
          }
          page.addAnnotation(annotation)
        } else {
          let a = PDFAnnotation(
            bounds: CGRect(x: box.midX - 54, y: 12, width: 108, height: 22).applying(inv),
            forType: .freeText, withProperties: nil)
          a.contents = "\(i+1) / \(doc.pageCount)"
          a.font = NSFont.systemFont(ofSize: 11)
          a.fontColor = .black
          a.color = .clear
          a.alignment = .center
          page.addAnnotation(a)
        }
      }
      try save(doc, out, [.burnInAnnotationsOption: true])
    default: throw EditFailure(PF("此操作不支持 PDF。", "This action does not support PDFs."))
    }
    return [out]
  }
}
