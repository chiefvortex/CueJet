import Foundation
import ScreenCaptureKit
import Vision

public enum OpticalReader {
  // OCR is only for locating a label. Pixels never become click targets.
  @concurrent public static func read(_ client: Client) async throws -> [Candidate] {
    guard !client.protected, CGPreflightScreenCaptureAccess() else {
      throw CueError.message("Window reading needs Screen Recording permission.")
    }
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    let matches = content.windows.filter {
      $0.owningApplication?.processID == client.pid && $0.windowLayer == 0 && $0.isOnScreen
        && $0.frame.width > 60 && $0.frame.height > 60
    }
    guard let window = matches.first else { throw CueError.message("No visible app window.") }
    guard matches.count == 1 else {
      throw CueError.message("Leave one window visible in this app to use optical reading.")
    }
    let filter = SCContentFilter(desktopIndependentWindow: window)
    let config = SCStreamConfiguration()
    let frame = window.frame
    let scale = min(2, 2048 / frame.width)
    config.width = Int(frame.width * scale)
    config.height = Int(frame.height * scale)
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    try Task.checkCancellation()
    let image = try await SCScreenshotManager.captureImage(
      contentFilter: filter, configuration: config)
    return try recognize(image, frame: frame)
  }

  public nonisolated static func recognize(_ image: CGImage, frame: CGRect) throws -> [Candidate] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).enumerated().compactMap { i, result -> Candidate? in
      guard let top = result.topCandidates(1).first, top.confidence > 0.65 else { return nil }
      let box = result.boundingBox
      let rect = CGRect(
        x: frame.minX + box.minX * frame.width,
        y: frame.minY + (1 - box.maxY) * frame.height,
        width: box.width * frame.width, height: box.height * frame.height)
      return Candidate(
        id: i, label: top.string, detail: "Visible text", frame: rect, clickable: false)
    }
  }
}
