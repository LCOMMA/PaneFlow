import AppKit
import CoreImage
import PDFKit
import UniformTypeIdentifiers
import Vision

extension EditTask {
  static func canvas(_ width: Int, _ height: Int) throws -> CGContext {
    guard width > 0, height > 0, width <= 32768, height <= 32768, width * height <= 90_000_000,
      let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw EditFailure(PF("尺寸太大，请缩小后重试。", "Image too large. Try a smaller size.")) }
    ctx.interpolationQuality = .high
    return ctx
  }
  static func image(_ file: URL, maxSize: Int = 32768) throws -> CGImage {
    guard let s = CGImageSourceCreateWithURL(file as CFURL, nil),
      let props = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [String: Any],
      let w = props[kCGImagePropertyPixelWidth as String] as? Int,
      let h = props[kCGImagePropertyPixelHeight as String] as? Int,
      max(w, h) <= 32768 || maxSize < 32768, Double(w) * Double(h) < 90_000_000 || maxSize < 9000,
      let pic = CGImageSourceCreateThumbnailAtIndex(
        s, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: min(maxSize, max(w, h)),
        ] as CFDictionary)
    else {
      throw EditFailure(
        PF("图片太大或无法读取，请换一张图片。", "The image is too large or unreadable. Choose another file."))
    }
    return pic
  }
  static func estimatedJPEG(_ file: URL) -> String? {
    guard bytes(file) < 20_000_000,
      let info = CGImageSourceCreateWithURL(file as CFURL, nil),
      let props = CGImageSourceCopyPropertiesAtIndex(info, 0, nil) as? [String: Any],
      let w = props[kCGImagePropertyPixelWidth as String] as? Int,
      let h = props[kCGImagePropertyPixelHeight as String] as? Int,
      Double(w) * Double(h) <= 18_000_000,
      let pic = try? image(file)
    else { return nil }
    let buffer = NSMutableData()
    guard
      let out = CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(
      out, pic,
      [
        kCGImageDestinationLossyCompressionQuality: 0.78,
        kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1),
      ] as CFDictionary)
    guard CGImageDestinationFinalize(out) else { return nil }
    return ByteCountFormatter.string(fromByteCount: Int64(buffer.length), countStyle: .file)
  }
  static func saveImage(_ image: CGImage, _ target: URL, quality: Double = 0.94) throws {
    guard let id = UTType(filenameExtension: target.pathExtension)?.identifier,
      let writer = CGImageDestinationCreateWithURL(target as CFURL, id as CFString, 1, nil)
    else { throw EditFailure(PF("系统不支持该编码格式。", "This encoder is unavailable on this Mac.")) }
    CGImageDestinationAddImage(
      writer, image,
      [
        kCGImageDestinationLossyCompressionQuality: quality,
        kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1),
      ] as CFDictionary)
    guard CGImageDestinationFinalize(writer) else {
      throw EditFailure(PF("未能写入图片。", "Could not save the image."))
    }
  }
  func photo() throws -> URL {
    if op == .toPDF {
      let doc = PDFDocument()
      for url in files {
        try Task.checkCancellation()
        let image = try Self.image(url)
        guard let page = PDFPage(image: NSImage(cgImage: image, size: .zero)) else {
          throw EditFailure(PF("无法生成 PDF 页面。", "Could not create a PDF page."))
        }
        doc.insert(page, at: doc.pageCount)
      }
      let out = output("pdf")
      guard doc.write(to: out) else {
        throw EditFailure(PF("无法生成 PDF。", "Could not create a PDF."))
      }
      return out
    }
    var image = try Self.image(source, maxSize: op == .collage ? 2048 : 32768)
    let w = image.width
    let h = image.height
    let bounds = CGRect(x: 0, y: 0, width: w, height: h)
    var ext = "png"
    if op == .convert { ext = ["jpg", "png", "heic", "avif"][c.selection] }
    if op == .smaller { ext = "jpg" }
    if op == .resize {
      let dim = c.selection == 0 ? max(1, max(w, h) / 2) : Int(c.width) ?? 0
      guard (1...16384).contains(dim) else {
        throw EditFailure(
          PF("长边应为 1 至 16384 像素。", "Choose a long edge between 1 and 16,384 pixels."))
      }
      let scale = Double(dim) / Double(max(w, h))
      let rw = max(1, Int((scale * Double(w)).rounded()))
      let rh = max(1, Int((scale * Double(h)).rounded()))
      let ctx = try Self.canvas(rw, rh)
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: rw, height: rh))
      guard let result = ctx.makeImage() else {
        throw EditFailure(PF("无法调整尺寸。", "Could not resize this image."))
      }
      image = result
    } else if op == .crop {
      guard
        let result = image.cropping(
          to: c.crop.applying(CGAffineTransform(scaleX: CGFloat(w), y: CGFloat(h))).integral
            .intersection(bounds))
      else { throw EditFailure(PF("请重新选择裁剪范围。", "Choose a valid crop region.")) }
      image = result
    } else if op == .collage {
      let n = files.count
      let cols = c.selection == 0 ? Int(ceil(sqrt(Double(n)))) : n
      let rows = (n + cols - 1) / cols
      let side = min(1100, 8192 / max(cols, rows))
      guard side >= 64 else { throw EditFailure(PF("拼图数量过多。", "Too many photos for one collage.")) }
      let ctx = try Self.canvas(cols * side, rows * side)
      ctx.setFillColor(CGColor(gray: 1, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 0, width: cols * side, height: rows * side))
      for (i, url) in files.enumerated() {
        try Task.checkCancellation()
        let pic = try Self.image(url, maxSize: side * 2)
        let slot = CGRect(
          x: (i % cols) * side, y: (rows - 1 - i / cols) * side, width: side, height: side
        ).insetBy(dx: 4, dy: 4)
        let scale = slot.width / CGFloat(min(pic.width, pic.height))
        let a = scale * CGFloat(pic.width)
        let b = scale * CGFloat(pic.height)
        ctx.saveGState()
        ctx.clip(to: slot)
        ctx.draw(pic, in: CGRect(x: slot.midX - a / 2, y: slot.midY - b / 2, width: a, height: b))
        ctx.restoreGState()
      }
      guard let result = ctx.makeImage() else {
        throw EditFailure(PF("无法生成拼图。", "Could not make a collage."))
      }
      image = result
    } else if [.cutout, .backdrop, .faces].contains(op) {
      let request = VNImageRequestHandler(cgImage: image, options: [:])
      let raw = CIImage(cgImage: image)
      let ci = CIContext()
      let blurred = raw.clampedToExtent().applyingFilter(
        "CIGaussianBlur", parameters: [kCIInputRadiusKey: max(14, CGFloat(min(w, h)) / 28)]
      ).cropped(to: bounds)
      var final = raw
      if op == .faces {
        let detect = VNDetectFaceRectanglesRequest()
        try request.perform([detect])
        guard let faces = detect.results, !faces.isEmpty else {
          throw EditFailure(PF("未识别到人脸。请先人工检查图片。", "No faces detected. Check the image manually."))
        }
        let ctx = try Self.canvas(w, h)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        for face in faces {
          let rect = VNImageRectForNormalizedRect(face.boundingBox, w, h)
          ctx.fillEllipse(in: rect.insetBy(dx: -rect.width * 0.24, dy: -rect.height * 0.30))
        }
        guard let m = ctx.makeImage() else {
          throw EditFailure(PF("未能建立蒙版。", "Could not create a mask."))
        }
        final = blurred.applyingFilter(
          "CIBlendWithAlphaMask",
          parameters: [kCIInputBackgroundImageKey: raw, kCIInputMaskImageKey: CIImage(cgImage: m)])
      } else {
        let req = VNGenerateForegroundInstanceMaskRequest()
        try request.perform([req])
        guard let obj = req.results?.first, !obj.allInstances.isEmpty else {
          throw EditFailure(PF("未识别到主体。", "No subject detected."))
        }
        let cut = try obj.generateMaskedImage(
          ofInstances: obj.allInstances, from: request, croppedToInstancesExtent: false)
        final = CIImage(cvPixelBuffer: cut)
        if op == .backdrop {
          let color = [
            CIColor.white, CIColor(red: 0.7, green: 0.71, blue: 0.73), CIColor.black, CIColor.clear,
            c.background,
          ][c.selection]
          final = final.composited(
            over: c.selection == 3 ? blurred : CIImage(color: color).cropped(to: bounds))
        }
      }
      guard let result = ci.createCGImage(final, from: bounds) else {
        throw EditFailure(PF("图片渲染失败。", "Could not render this image."))
      }
      image = result
    }
    let out = output(ext)
    try Self.saveImage(image, out, quality: op == .smaller ? c.amount : 0.96)
    return out
  }
  static func recognize(_ image: CGImage) throws -> [VNRecognizedTextObservation] {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant"]
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
    return req.results ?? []
  }
  func extract() throws -> String {
    var text = ""
    if kind == .pdf {
      guard let doc = PDFDocument(url: source), !doc.isLocked, doc.allowsCopying else {
        throw EditFailure(PF("文档已锁定或不允许复制文字。", "This PDF is locked or does not allow copying."))
      }
      text = doc.string ?? ""
    } else {
      text = try Self.recognize(Self.image(source, maxSize: 5000)).compactMap {
        $0.topCandidates(1).first?.string
      }.joined(separator: "\n")
    }
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw EditFailure(
        PF("没有可复制的文字。扫描件请先尝试识别。", "No text to copy. Try making this scan searchable first."))
    }
    return text
  }
}
