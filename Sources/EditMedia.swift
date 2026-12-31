import AVFoundation
import ImageIO
import UniformTypeIdentifiers

// Older SDKs don't mark AVAssetExportSession Sendable. Keep start, cancellation
// and status reads on one actor while AVFoundation performs the actual export.
private actor MediaExport {
  private let session: AVAssetExportSession
  init(_ session: AVAssetExportSession) { self.session = session }

  private func cancel() { session.cancelExport() }

  func run() async throws {
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      await withCheckedContinuation { done in
        session.exportAsynchronously { done.resume() }
      }
    } onCancel: {
      Task { await self.cancel() }
    }
    try Task.checkCancellation()
    guard session.status == .completed else {
      throw EditFailure(
        session.error?.localizedDescription ?? PF("导出失败。", "Could not export this file."))
    }
  }
}

extension EditTask {
  static func clock(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 60000) }
  static func seconds(_ url: URL) async throws -> Double {
    let time = try await AVURLAsset(url: url).load(.duration).seconds
    guard time.isFinite, time > 0.001 else {
      throw EditFailure(PF("文件没有可用的播放时长。", "Could not read the duration."))
    }
    return time
  }
  private func stills(_ asset: AVAsset, _ span: Double) async throws -> [URL] {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    if op == .gif {
      let length = c.end - c.start
      guard c.start >= 0, c.end <= span + 0.01, length > 0, length <= 30 else {
        throw EditFailure(PF("请选择 30 秒以内的有效片段。", "Select a clip of up to 30 seconds."))
      }
      let out = output("gif")
      let fps = 10.0
      let n = max(1, Int(ceil(fps * length)))
      generator.maximumSize = CGSize(width: 640, height: 640)
      generator.requestedTimeToleranceBefore = Self.clock(0.04)
      generator.requestedTimeToleranceAfter = Self.clock(0.04)
      guard
        let writer = CGImageDestinationCreateWithURL(
          out as CFURL, UTType.gif.identifier as CFString, n, nil)
      else { throw EditFailure(PF("无法写入动图。", "Could not write this GIF.")) }
      CGImageDestinationSetProperties(
        writer, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
      for i in 0..<n {
        try Task.checkCancellation()
        let frame = try await generator.image(at: Self.clock(c.start + Double(i) / fps)).image
        CGImageDestinationAddImage(
          writer, frame,
          [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary)
      }
      guard CGImageDestinationFinalize(writer) else {
        throw EditFailure(PF("无法生成动图。", "Could not create this GIF."))
      }
      return [out]
    }
    let n = c.selection == 0 ? 10 : Int(ceil(span))
    guard n <= 600 else {
      throw EditFailure(
        PF(
          "每秒导出会超过 600 张图片，请选择均匀取 10 张。",
          "This would produce over 600 images. Choose 10 frames instead."))
    }
    var products = [URL]()
    for i in 0..<n {
      try Task.checkCancellation()
      let t = c.selection == 0 ? span * Double(i) / 10 : Double(i)
      let frame = try await generator.image(at: Self.clock(t)).image
      let out = output("png", String(format: " %03d", i + 1))
      try Self.saveImage(frame, out)
      products.append(out)
    }
    return products
  }
  private func encodeAudio(_ file: URL, to out: URL, wav: Bool) throws {
    let reader = try AVAudioFile(forReading: file)
    let format = reader.processingFormat
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
      throw EditFailure(PF("无法读取音频。", "Could not read the audio track."))
    }
    var settings: [String: Any] = [
      AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
    ]
    if wav {
      settings[AVFormatIDKey] = kAudioFormatLinearPCM
      settings[AVLinearPCMBitDepthKey] = 16
      settings[AVLinearPCMIsFloatKey] = false
      settings[AVLinearPCMIsBigEndianKey] = false
    } else {
      settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
      settings[AVEncoderBitRateKey] = [64000, 96000, 128000][c.selection]
    }
    let writer = try AVAudioFile(forWriting: out, settings: settings)
    while reader.framePosition < reader.length {
      try Task.checkCancellation()
      try reader.read(into: buffer)
      guard buffer.frameLength > 0 else { break }
      try writer.write(from: buffer)
    }
  }
  func media() async throws -> [URL] {
    let asset = AVURLAsset(url: source)
    let span = try await Self.seconds(source)
    if [.gif, .frames].contains(op) { return try await stills(asset, span) }
    if kind == .audio && (op == .smaller || op == .convert && c.selection == 1) {
      let out = output(op == .convert ? "wav" : "m4a")
      try encodeAudio(source, to: out, wav: op == .convert)
      return [out]
    }
    let audioOnly = kind == .audio || op == .sound
    let composition = AVMutableComposition()
    let v =
      audioOnly
      ? nil
      : composition.addMutableTrack(
        withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
    let a =
      op == .mute
      ? nil
      : composition.addMutableTrack(
        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
    var clock = CMTime.zero
    var render = CGSize.zero
    var steps = [AVMutableVideoCompositionInstruction]()
    var fps: Float = 0
    for file in files {
      try Task.checkCancellation()
      let input = AVURLAsset(url: file)
      let video = try await input.loadTracks(withMediaType: .video).first
      let audio = try await input.loadTracks(withMediaType: .audio).first
      let full = try await input.load(.duration)
      guard full.seconds.isFinite, full.seconds > 0 else {
        throw EditFailure(PF("无效的播放时长。", "Invalid duration."))
      }
      if audioOnly && audio == nil { throw EditFailure(PF("没有可提取的音轨。", "No audio track found.")) }
      if !audioOnly && (video == nil || v == nil) {
        throw EditFailure(PF("视频轨道不可用。", "Video track unavailable."))
      }
      if let v, let video {
        let duration = try await video.load(.timeRange)
        try v.insertTimeRange(duration, of: video, at: clock)
        let natural = try await video.load(.naturalSize)
        let rotation = try await video.load(.preferredTransform)
        fps = max(fps, try await video.load(.nominalFrameRate))
        let raw = CGRect(origin: .zero, size: natural).applying(rotation)
        guard raw.width > 0, raw.height > 0 else {
          throw EditFailure(PF("无效的视频尺寸。", "Invalid video dimensions."))
        }
        let region = op == .crop ? c.crop : CGRect(x: 0, y: 0, width: 1, height: 1)
        let px = region.applying(CGAffineTransform(scaleX: raw.width, y: raw.height))
        guard px.width >= 2, px.height >= 2 else {
          throw EditFailure(PF("裁剪区域太小。", "The crop is too small."))
        }
        if render == .zero {
          render = CGSize(width: floor(px.width / 2) * 2, height: floor(px.height / 2) * 2)
        }
        let scale = min(render.width / px.width, render.height / px.height)
        let t = rotation.concatenating(
          CGAffineTransform(translationX: -raw.minX - px.minX, y: -raw.minY - px.minY)
        )
        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        .concatenating(
          CGAffineTransform(
            translationX: (render.width - px.width * scale) / 2,
            y: (render.height - px.height * scale) / 2))
        if op == .join || op == .crop {
          let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: v)
          layer.setTransform(t, at: clock)
          let instruction = AVMutableVideoCompositionInstruction()
          instruction.timeRange = CMTimeRange(start: clock, duration: full)
          instruction.layerInstructions = [layer]
          steps.append(instruction)
        } else {
          v.preferredTransform = rotation
        }
      }
      if let a, let audio {
        let range = try await audio.load(.timeRange)
        let used = CMTimeRange(start: range.start, duration: CMTimeMinimum(range.duration, full))
        try a.insertTimeRange(used, of: audio, at: clock)
      }
      clock = CMTimeAdd(clock, full)
    }
    if let a, a.segments.isEmpty { composition.removeTrack(a) }
    if op == .speed {
      guard c.speed > 0 else { throw EditFailure(PF("请选择有效的倍速。", "Choose a valid speed.")) }
      composition.scaleTimeRange(
        CMTimeRange(start: .zero, duration: composition.duration),
        toDuration: CMTimeMultiplyByFloat64(composition.duration, multiplier: 1 / c.speed))
    }
    var ranges = [CMTimeRange(start: .zero, duration: composition.duration)]
    if op == .trim {
      guard c.end > c.start, c.start >= 0, c.end <= span + 0.01 else {
        throw EditFailure(PF("终点需要晚于起点。", "The end must be after the start."))
      }
      ranges = [
        CMTimeRange(
          start: Self.clock(c.start), end: CMTimeMinimum(Self.clock(c.end), composition.duration))
      ]
    } else if op == .split {
      guard c.start > 0, c.start < composition.duration.seconds else {
        throw EditFailure(PF("请在片段中间选择拆分位置。", "Choose a split point within the clip."))
      }
      ranges = [
        CMTimeRange(start: .zero, end: Self.clock(c.start)),
        CMTimeRange(start: Self.clock(c.start), end: composition.duration),
      ]
    }
    var products = [URL]()
    for (i, range) in ranges.enumerated() {
      try Task.checkCancellation()
      let format: AVFileType = audioOnly ? .m4a : (op == .convert && c.selection == 1 ? .mov : .mp4)
      let out = output(
        audioOnly ? "m4a" : format == .mov ? "mov" : "mp4", ranges.count > 1 ? " \(i+1)" : "")
      let preset =
        audioOnly
        ? AVAssetExportPresetAppleM4A
        : (op == .smaller
          ? [
            AVAssetExportPresetMediumQuality, AVAssetExportPreset1280x720,
            AVAssetExportPreset1920x1080,
          ][c.selection] : AVAssetExportPresetHighestQuality)
      guard let session = AVAssetExportSession(asset: composition, presetName: preset),
        session.supportedFileTypes.contains(format)
      else {
        throw EditFailure(
          PF("该媒体不支持所选的导出格式。", "This file cannot be exported in the selected format."))
      }
      if !steps.isEmpty {
        let vc = AVMutableVideoComposition()
        vc.instructions = steps
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(min(60, max(1, fps.rounded()))))
        vc.renderSize = render
        session.videoComposition = vc
      }
      session.timeRange = range
      session.outputURL = out
      session.outputFileType = format
      session.shouldOptimizeForNetworkUse = true
      if op == .speed { session.audioTimePitchAlgorithm = .spectral }
      try await MediaExport(session).run()
      products.append(out)
    }
    return products
  }
}
