import AVFoundation
import Cocoa
import FlutterMacOS
import Vision
import VideoToolbox

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 720, height: 560)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Native services the Dart side calls: text recognition with Apple's Vision framework,
    // and video encoding on the Mac's media engine through AVFoundation.
    let channel = FlutterMethodChannel(name: "omni/native", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "ocr":
        guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
          result(FlutterError(code: "bad_args", message: "No image path was given.", details: nil))
          return
        }
        let languages = args["languages"] as? [String] ?? ["en-US"]
        DispatchQueue.global(qos: .userInitiated).async {
          let outcome = MainFlutterWindow.recognizeText(path: path, languages: languages)
          DispatchQueue.main.async {
            switch outcome {
            case .success(let text): result(text)
            case .failure(let error): result(FlutterError(code: "ocr_failed", message: error.localizedDescription, details: nil))
            }
          }
        }
      case "barcodes":
        guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
          result(FlutterError(code: "bad_args", message: "No image path was given.", details: nil))
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let outcome = MainFlutterWindow.detectBarcodes(path: path)
          DispatchQueue.main.async {
            switch outcome {
            case .success(let codes): result(codes)
            case .failure(let error): result(FlutterError(code: "scan_failed", message: error.localizedDescription, details: nil))
            }
          }
        }
      case "videoReadable":
        guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
          result(false)
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let readable = AppleVideoEncoder.canRead(path: path)
          DispatchQueue.main.async { result(readable) }
        }
      case "encodeVideo":
        guard let args = call.arguments as? [String: Any] else {
          result(FlutterError(code: "bad_args", message: "No video settings were given.", details: nil))
          return
        }
        let encoder = AppleVideoEncoder()
        AppleVideoEncoder.current = encoder
        DispatchQueue.global(qos: .userInitiated).async {
          encoder.run(
            args: args,
            progress: { fraction in
              DispatchQueue.main.async { channel.invokeMethod("videoProgress", arguments: fraction) }
            },
            completion: { outcome in
              DispatchQueue.main.async {
                if AppleVideoEncoder.current === encoder { AppleVideoEncoder.current = nil }
                switch outcome {
                case .success(let info): result(info)
                case .failure(let error): result(FlutterError(code: "video_failed", message: error.localizedDescription, details: nil))
                }
              }
            })
        }
      case "cancelVideo":
        AppleVideoEncoder.current?.cancel()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }

  /// QR codes and barcodes in an image, found with Apple's Vision framework.
  static func detectBarcodes(path: String) -> Result<[[String: String]], Error> {
    let request = VNDetectBarcodesRequest()
    let handler = VNImageRequestHandler(url: URL(fileURLWithPath: path), options: [:])
    do {
      try handler.perform([request])
    } catch {
      return .failure(error)
    }
    var seen = Set<String>()
    var codes: [[String: String]] = []
    for observation in request.results ?? [] {
      guard let value = observation.payloadStringValue, !value.isEmpty else { continue }
      let format = observation.symbology.rawValue
      if seen.insert(format + "|" + value).inserted {
        codes.append(["value": value, "format": format])
      }
    }
    return .success(codes)
  }

  static func recognizeText(path: String, languages: [String]) -> Result<String, Error> {
    let url = URL(fileURLWithPath: path)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    if let supported = try? request.supportedRecognitionLanguages() {
      let wanted = languages.filter { supported.contains($0) }
      request.recognitionLanguages = wanted.isEmpty ? ["en-US"] : wanted
    }
    if #available(macOS 13.0, *) {
      request.automaticallyDetectsLanguage = languages.count > 1
    }
    let handler = VNImageRequestHandler(url: url, options: [:])
    do {
      try handler.perform([request])
    } catch {
      return .failure(error)
    }
    let observations = request.results ?? []
    // Reading order: top to bottom, then left to right (Vision's y axis points up).
    let lines = observations
      .sorted { a, b in
        if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.01 { return a.boundingBox.midY > b.boundingBox.midY }
        return a.boundingBox.minX < b.boundingBox.minX
      }
      .compactMap { $0.topCandidates(1).first?.string }
    return .success(lines.joined(separator: "\n"))
  }
}

/// Converts video with AVFoundation, which encodes H.264 on the Mac's media engine
/// (VideoToolbox). Cutting, speed changes and resizing happen in the same pass.
final class AppleVideoEncoder {
  enum EncodeError: LocalizedError {
    case message(String)
    var errorDescription: String? {
      switch self {
      case .message(let text): return text
      }
    }
  }

  static var current: AppleVideoEncoder?

  private let lock = NSLock()
  private var cancelled = false
  private var reader: AVAssetReader?
  private var writer: AVAssetWriter?

  private var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  func cancel() {
    lock.lock()
    cancelled = true
    let activeReader = reader
    lock.unlock()
    activeReader?.cancelReading()
  }

  /// True when macOS itself can open and decode the file's picture.
  static func canRead(path: String) -> Bool {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard asset.isReadable, let track = asset.tracks(withMediaType: .video).first else { return false }
    return track.isDecodable
  }

  /// True when this Mac has a hardware H.264 encoder.
  static func hasHardwareH264() -> Bool {
    var list: CFArray?
    guard VTCopyVideoEncoderList(nil, &list) == noErr, let encoders = list as? [[String: Any]] else { return false }
    return encoders.contains { entry in
      let codec = (entry[kVTVideoEncoderList_CodecType as String] as? NSNumber)?.uint32Value
      let hardware = (entry[kVTVideoEncoderList_IsHardwareAccelerated as String] as? NSNumber)?.boolValue ?? false
      return codec == kCMVideoCodecType_H264 && hardware
    }
  }

  private static func number(_ value: Any?) -> Double? {
    (value as? NSNumber)?.doubleValue
  }

  func run(
    args: [String: Any],
    progress: @escaping (Double) -> Void,
    completion: @escaping (Result<[String: Any], Error>) -> Void
  ) {
    do {
      try start(args: args, progress: progress, completion: completion)
    } catch {
      completion(.failure(error))
    }
  }

  private func start(
    args: [String: Any],
    progress: @escaping (Double) -> Void,
    completion: @escaping (Result<[String: Any], Error>) -> Void
  ) throws {
    guard let input = args["input"] as? String, let output = args["output"] as? String else {
      throw EncodeError.message("No input or output path was given.")
    }
    let startSeconds = max(0, AppleVideoEncoder.number(args["start"]) ?? 0)
    let endSeconds = AppleVideoEncoder.number(args["end"])
    let speed = AppleVideoEncoder.number(args["speed"]) ?? 1
    let mute = args["mute"] as? Bool ?? false
    let targetHeight = AppleVideoEncoder.number(args["height"])
    let bitrate = Int(AppleVideoEncoder.number(args["bitrate"]) ?? 4_000_000)
    let audioBitrate = Int(AppleVideoEncoder.number(args["audioBitrate"]) ?? 160_000)

    let asset = AVURLAsset(url: URL(fileURLWithPath: input))
    guard let sourceVideo = asset.tracks(withMediaType: .video).first else {
      throw EncodeError.message("macOS cannot read the picture in this file.")
    }
    let sourceAudio = mute ? nil : asset.tracks(withMediaType: .audio).first

    // The part of the clip to keep.
    let duration = asset.duration
    let startTime = CMTime(seconds: startSeconds, preferredTimescale: 600)
    var endTime = duration
    if let endSeconds = endSeconds {
      endTime = CMTimeMinimum(duration, CMTime(seconds: endSeconds, preferredTimescale: 600))
    }
    guard CMTimeCompare(endTime, startTime) > 0 else {
      throw EncodeError.message("The start time is past the end of the video.")
    }
    let range = CMTimeRange(start: startTime, end: endTime)

    let composition = AVMutableComposition()
    guard let compositionVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
      throw EncodeError.message("Could not prepare the video track.")
    }
    let videoRange = CMTimeRangeGetIntersection(range, otherRange: sourceVideo.timeRange)
    try compositionVideo.insertTimeRange(videoRange, of: sourceVideo, at: CMTimeSubtract(videoRange.start, range.start))
    var compositionAudio: AVMutableCompositionTrack?
    if let sourceAudio = sourceAudio {
      let audioRange = CMTimeRangeGetIntersection(range, otherRange: sourceAudio.timeRange)
      if audioRange.duration.seconds > 0,
         let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
        try track.insertTimeRange(audioRange, of: sourceAudio, at: CMTimeSubtract(audioRange.start, range.start))
        compositionAudio = track
      }
    }
    if abs(speed - 1) > 0.0001 {
      composition.scaleTimeRange(
        CMTimeRange(start: .zero, duration: range.duration),
        toDuration: CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / speed))
    }
    let total = composition.duration.seconds

    // Upright picture, scaled to the chosen height, with even sides.
    let natural = sourceVideo.naturalSize
    var transform = sourceVideo.preferredTransform
    let box = CGRect(origin: .zero, size: natural).applying(transform)
    transform = transform.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
    let shown = CGSize(width: abs(box.width), height: abs(box.height))
    var scale: CGFloat = 1
    if let targetHeight = targetHeight, CGFloat(targetHeight) < shown.height {
      scale = CGFloat(targetHeight) / shown.height
    }
    if scale != 1 {
      transform = transform.concatenating(CGAffineTransform(scaleX: scale, y: scale))
    }
    let width = max(2, Int(shown.width * scale / 2) * 2)
    let height = max(2, Int(shown.height * scale / 2) * 2)

    var fps = Double(sourceVideo.nominalFrameRate)
    if !fps.isFinite || fps <= 0 { fps = 30 }
    fps = min(60, max(1, fps * speed))

    let videoComposition = AVMutableVideoComposition()
    videoComposition.renderSize = CGSize(width: width, height: height)
    videoComposition.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: compositionVideo)
    layer.setTransform(transform, at: .zero)
    instruction.layerInstructions = [layer]
    videoComposition.instructions = [instruction]

    // Writer: H.264 through VideoToolbox, AAC sound.
    let outputURL = URL(fileURLWithPath: output)
    try? FileManager.default.removeItem(at: outputURL)
    let fileType: AVFileType = output.lowercased().hasSuffix(".mov") ? .mov : .mp4
    let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
    writer.shouldOptimizeForNetworkUse = true
    let compression: [String: Any] = [
      AVVideoAverageBitRateKey: bitrate,
      AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
      AVVideoMaxKeyFrameIntervalKey: max(1, Int((fps * 2).rounded())),
      AVVideoExpectedSourceFrameRateKey: max(1, Int(fps.rounded())),
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: compression,
    ])
    videoInput.expectsMediaDataInRealTime = false
    guard writer.canAdd(videoInput) else { throw EncodeError.message("The H.264 encoder refused this picture size.") }
    writer.add(videoInput)

    var audioInput: AVAssetWriterInput?
    if compositionAudio != nil {
      let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 48000,
        AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: audioBitrate,
      ])
      input.expectsMediaDataInRealTime = false
      if writer.canAdd(input) {
        writer.add(input)
        audioInput = input
      }
    }

    // Reader: frames drawn through the composition, sound mixed to 48 kHz stereo.
    let reader = try AVAssetReader(asset: composition)
    let videoOutput = AVAssetReaderVideoCompositionOutput(
      videoTracks: [compositionVideo],
      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
    videoOutput.videoComposition = videoComposition
    videoOutput.alwaysCopiesSampleData = false
    guard reader.canAdd(videoOutput) else { throw EncodeError.message("macOS cannot decode the picture in this file.") }
    reader.add(videoOutput)
    var audioOutput: AVAssetReaderAudioMixOutput?
    if let compositionAudio = compositionAudio, audioInput != nil {
      let out = AVAssetReaderAudioMixOutput(audioTracks: [compositionAudio], audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 48000,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ])
      out.audioTimePitchAlgorithm = .spectral
      out.alwaysCopiesSampleData = false
      if reader.canAdd(out) {
        reader.add(out)
        audioOutput = out
      }
    }

    lock.lock()
    self.reader = reader
    self.writer = writer
    lock.unlock()

    guard reader.startReading() else {
      throw reader.error ?? EncodeError.message("macOS could not start reading this file.")
    }
    guard writer.startWriting() else {
      reader.cancelReading()
      throw writer.error ?? EncodeError.message("macOS could not start writing the new file.")
    }
    writer.startSession(atSourceTime: .zero)

    let group = DispatchGroup()
    pump(videoOutput, into: videoInput, label: "video", group: group, total: total, progress: progress)
    if let audioOutput = audioOutput, let audioInput = audioInput {
      pump(audioOutput, into: audioInput, label: "audio", group: group, total: 0, progress: nil)
    }

    let hardware = AppleVideoEncoder.hasHardwareH264()
    group.notify(queue: .global(qos: .userInitiated)) { [self] in
      if isCancelled {
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: outputURL)
        completion(.failure(EncodeError.message("Cancelled.")))
        return
      }
      if reader.status == .failed || writer.status == .failed {
        writer.cancelWriting()
        reader.cancelReading()
        try? FileManager.default.removeItem(at: outputURL)
        let error = reader.error ?? writer.error ?? EncodeError.message("The conversion stopped.")
        completion(.failure(error))
        return
      }
      writer.finishWriting {
        if writer.status == .completed {
          completion(.success(["hardware": hardware, "width": width, "height": height]))
        } else {
          completion(.failure(writer.error ?? EncodeError.message("The new file could not be finished.")))
        }
      }
    }
  }

  private func pump(
    _ output: AVAssetReaderOutput,
    into input: AVAssetWriterInput,
    label: String,
    group: DispatchGroup,
    total: Double,
    progress: ((Double) -> Void)?
  ) {
    group.enter()
    let queue = DispatchQueue(label: "omni.video.\(label)")
    var finished = false
    var lastReported = 0.0
    func finish() {
      if finished { return }
      finished = true
      input.markAsFinished()
      group.leave()
    }
    input.requestMediaDataWhenReady(on: queue) { [weak self] in
      if finished { return }
      while input.isReadyForMoreMediaData {
        guard let self = self, !self.isCancelled, let sample = output.copyNextSampleBuffer() else {
          finish()
          return
        }
        if let progress = progress, total > 0 {
          let fraction = CMSampleBufferGetPresentationTimeStamp(sample).seconds / total
          if fraction.isFinite, fraction - lastReported >= 0.01 {
            lastReported = fraction
            progress(min(1, max(0, fraction)))
          }
        }
        if !input.append(sample) {
          finish()
          return
        }
      }
    }
  }
}
