import AVFoundation
import AppKit
import CueCore
import Foundation

/// A local, opt-in timing trace. Never include text, audio, project names or screen contents.
@MainActor enum Trial {
  static let standalone = Bundle.main.bundleIdentifier == "dev.cuejet.markerlab"
  static let markerLab = standalone || CommandLine.arguments.contains("--resolve-marker-lab")
  static let enabled = markerLab || CommandLine.arguments.contains("--resolve-trial")
  static let resolveID = "com.blackmagic-design.DaVinciResolve"
  static func event(
    _ name: String, _ session: UUID? = nil, at time: UInt64 = Tick.now,
    detail: String = "-"
  ) {
    guard enabled else { return }
    let row =
      ["CJ", String(time), session?.uuidString ?? "-", name, detail].joined(separator: "\t") + "\n"
    try? FileHandle.standardOutput.write(contentsOf: Data(row.utf8))
  }
  static func checkPermissions(onRequest: @escaping @MainActor (String) -> Void) {
    guard enabled else { return }
    let mic = AVCaptureDevice.authorizationStatus(for: .audio)
    event("microphone", detail: String(mic.rawValue))
    if markerLab {
      event("control", detail: "markerAPI")
    } else if let resolve = NSRunningApplication.runningApplications(
      withBundleIdentifier: resolveID
    ).first {
      let client = Client(
        pid: resolve.processIdentifier, bundle: resolveID,
        name: "DaVinci Resolve")
      event("appControl", detail: ControlAccess.granted(for: client) ? "yes" : "no")
      if CommandLine.arguments.contains("--request-resolve-access") && mic == .authorized {
        if ControlAccess.requestScopedAccess(for: client) {
          onRequest(client.bundle)
          event("controlRequested")
        }
      }
    }
    if mic == .notDetermined && CommandLine.arguments.contains("--prepare-microphone") {
      Task {
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        event("micPermission", detail: allowed ? "yes" : "no")
        if allowed { checkPermissions(onRequest: onRequest) }
      }
    }
  }
}
