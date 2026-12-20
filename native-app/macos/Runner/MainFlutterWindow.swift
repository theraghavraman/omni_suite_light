import Cocoa
import FlutterMacOS
import Vision

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 720, height: 560)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Native services the Dart side calls: text recognition with Apple's Vision framework.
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
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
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
