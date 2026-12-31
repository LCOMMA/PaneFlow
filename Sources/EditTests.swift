#if EDITOR_TEST
  import Foundation
  import SwiftUI
  import AppKit
  import AVFoundation
  import PDFKit

  @main struct EditTests {
    static func main() async throws {
      let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: dir) }
      func file(_ path: String) -> URL { dir.appendingPathComponent(path) }
      let picture = file("sample.png")
      let source = file("sample.pdf")
      let voice = file("sound.wav")
      let movie = file("test.mov")
      let ctx = try EditTask.canvas(800, 600)
      ctx.setFillColor(CGColor(gray: 1, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
      func message(_ c: CGContext) {
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.textPosition = CGPoint(x: 20, y: 450)
        CTLineDraw(
          CTLineCreateWithAttributedString(
            NSAttributedString(
              string: "TOP SECRET 12345678", attributes: [.font: NSFont.systemFont(ofSize: 52)])), c
        )
        c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        c.fill(CGRect(x: 40, y: 20, width: 90, height: 90))
      }
      message(ctx)
      try EditTask.saveImage(ctx.makeImage()!, picture)
      var rect = CGRect(x: 0, y: 0, width: 800, height: 600)
      let pdf = CGContext(source as CFURL, mediaBox: &rect, nil)!
      for _ in 0..<2 {
        pdf.beginPage(mediaBox: nil)
        message(pdf)
        pdf.endPage()
      }
      pdf.closePDF()
      do {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 88200)!
        buffer.frameLength = buffer.frameCapacity
        let writer = try AVAudioFile(forWriting: voice, settings: fmt.settings)
        try writer.write(from: buffer)
      }
      let writer = try AVAssetWriter(outputURL: movie, fileType: .mov)
      let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
          AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240,
        ])
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240,
        ])
      writer.add(input)
      guard writer.startWriting() else { throw writer.error! }
      writer.startSession(atSourceTime: .zero)
      for i in 0..<60 {
        var buf: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buf)
        while !input.isReadyForMoreMediaData {
          if writer.status == .failed { throw writer.error! }
          try await Task.sleep(nanoseconds: 2_000_000)
        }
        _ = adaptor.append(buf!, withPresentationTime: CMTime(value: Int64(i), timescale: 30))
      }
      input.markAsFinished()
      await writer.finishWriting()
      if ProcessInfo.processInfo.environment["EDIT_PANELS"] != nil {
        _ = NSApplication.shared
        for (url, op) in [
          (picture, nil as EditOp?), (picture, .crop), (source, .redact), (source, .sign),
          (movie, .gif), (picture, .resize),
        ] {
          let session = EditSession([url])
          if let op { session.choose(op) }
          while session.preparing { try await Task.sleep(nanoseconds: 10_000_000) }
          if op == .gif { try await Task.sleep(nanoseconds: 500_000_000) }
          if op == .crop { session.config.crop = CGRect(x: 0.15, y: 0.3, width: 0.7, height: 0.6) }
          let window = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 342, height: 306), styleMask: [.borderless],
            backing: .buffered, defer: false)
          let host = NSHostingView(rootView: EditShell(model: session, maxHeight: 680))
          host.sizingOptions = [.intrinsicContentSize]
          window.isReleasedWhenClosed = false
          window.contentView = host
          window.backgroundColor = .clear
          window.isOpaque = false
          let size = host.fittingSize
          print(op as Any, size)
          window.setContentSize(size)
          host.layoutSubtreeIfNeeded()
          if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) {
              print("IMAGE", png.base64EncodedString())
            }
          }
          session.stop()
          window.close()
        }
        return
      }
      var failed = 0
      var passed = 0
      let soundMovie = file("av.mov")
      let mixed = AVMutableComposition()
      for (type, file) in [(AVMediaType.video, movie), (.audio, voice)] {
        let t = mixed.addMutableTrack(
          withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let input = AVURLAsset(url: file)
        let track = try await input.loadTracks(withMediaType: type)[0]
        let duration = try await track.load(.timeRange)
        try t.insertTimeRange(duration, of: track, at: .zero)
        withExtendedLifetime(input) {}
      }
      let mix = AVAssetExportSession(asset: mixed, presetName: AVAssetExportPresetHighestQuality)!
      mix.outputURL = soundMovie
      mix.outputFileType = .mov
      await mix.export()
      if mix.status != .completed { throw mix.error! }
      for (url, op, selection) in [
        (soundMovie, EditOp.sound, 0), (soundMovie, .mute, 0), (soundMovie, .convert, 1),
        (soundMovie, .crop, 0), (soundMovie, .speed, 0), (voice, .convert, 1),
        (picture, .convert, 1), (picture, .convert, 2), (picture, .convert, 3),
      ] {
        if url == picture && selection >= EditConfig.photoTypes.count { continue }
        var c = EditConfig()
        c.selection = selection
        c.crop = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        do {
          let file = try await EditTask([url], EditKind(url), op, c).run().files.first!
          if url == soundMovie {
            let asset = AVURLAsset(url: file)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            if audioTracks.isEmpty != (op == .mute) || videoTracks.isEmpty != (op == .sound) {
              throw EditFailure("Invalid exported tracks")
            }
            if op == .crop, let t = videoTracks.first {
              let size = try await t.load(.naturalSize)
              guard size.width == 160 && size.height == 120 else {
                throw EditFailure("Wrong video crop")
              }
            }
          }
          print("PASS", file.lastPathComponent, EditTask.bytes(file))
          passed += 1
        } catch {
          print("FAIL", op, selection, error)
          failed += 1
        }
      }
      var rename = EditConfig()
      rename.name = "renamed.png"
      let renamed = try await EditTask([picture], .photo, .rename, rename).run()
      try renamed.undo()
      guard FileManager.default.fileExists(atPath: picture.path) else { throw EditFailure("undo") }
      passed += 1
      for url in [source, picture, movie, voice] {
        let kind = EditKind(url)
        let ops =
          kind.operations([url])
          + kind.operations([url, url]).filter { [EditOp.collage, .join].contains($0) }
        for op in ops where ![.rename, .faces, .cutout, .backdrop, .expand, .sound].contains(op) {
          var c = EditConfig()
          c.crop = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
          c.ranges = "1"
          c.secret = "Test123456"
          c.start = 0.4
          c.end = 1.5
          c.strokes = [[.zero, CGPoint(x: 1, y: 1)]]
          c.masks = [0: [CGRect(x: 0, y: 0, width: 1, height: 0.5)]]
          let files = ([.collage, .join].contains(op) ? [url, url] : [url])
          do {
            let result = try await EditTask(files, kind, op, c).run()
            if op == .redact || op == .searchable || op == .numbers || op == .sign {
              let output = PDFDocument(url: result.files.first!)!
              if op == .redact {
                let img = try EditTask.graphic(output.page(at: 0)!, limit: 800)
                let bitmap = NSBitmapImageRep(cgImage: img)
                guard (bitmap.colorAt(x: 50, y: 80)?.redComponent ?? 1) < 0.1,
                  (bitmap.colorAt(x: 50, y: 550)?.redComponent ?? 0) > 0.9,
                  output.string?.contains("SECRET") != true
                else { throw EditFailure("redaction verification failed") }
              }
              if op == .searchable && output.string?.contains("SECRET") != true {
                throw EditFailure("OCR text missing")
              }
              if op == .sign {
                let bitmap = NSBitmapImageRep(
                  cgImage: try EditTask.graphic(output.page(at: 0)!, limit: 800))
                guard (bitmap.colorAt(x: 580, y: 456)?.redComponent ?? 1) < 0.9 else {
                  throw EditFailure("signature verification failed")
                }
              }
            }
            if op == .crop && kind == .photo {
              let pic = try EditTask.image(result.files[0])
              guard pic.width == 400 && pic.height == 300 else { throw EditFailure("crop size") }
            }
            if [.video, .audio].contains(kind) && [.trim, .speed, .join, .split].contains(op) {
              let len = try await EditTask.seconds(result.files[0])
              let expected: Double =
                op == .trim ? 1.1 : op == .speed ? 2 / 1.5 : op == .join ? 4 : 0.4
              if abs(len - expected) > 0.12 { throw EditFailure("time \(len) vs \(expected)") }
            }
            print("PASS", kind, op, result.text ?? "", result.files.map(EditTask.bytes))
            passed += 1
          } catch {
            print("FAIL", kind, op, error)
            failed += 1
          }
        }
      }
      let masks = try EditTask.autoMask(source)
      print("masks", masks.count)
      print("TOTAL", passed, "passed", failed, "failed")
      if failed > 0 || masks.count != 2 { exit(1) }
    }
  }
#endif
