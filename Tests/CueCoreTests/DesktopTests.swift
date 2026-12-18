import AVFoundation
import AppKit
import Foundation
import Testing

@testable import CueCore

struct DesktopTests {
  @MainActor @Test func plansBeforeExecution() async throws {
    let desktop = Desktop()
    let plan = try await desktop.plans(for: .folder(.downloads), in: nil, voice: true)
    #expect(plan.count == 1)
    #expect(plan.first?.review == true)
    let first = try #require(plan.first)
    await #expect(throws: CueError.self) { try await desktop.commit(first, approved: false) }
    let stopped = try await desktop.plans(for: .stop, in: nil)
    #expect(stopped.isEmpty)
    let missing = LaunchItem("missing", "Missing", ["invalid.example.cuejet"])
    await #expect(throws: CueError.self) { try await desktop.plans(for: .open(missing), in: nil) }
  }
  @MainActor @Test func neverActOnAbsentClient() async {
    let desktop = Desktop()
    for intent in [Intent.click("Export"), .show("Example"), .insert("Demo"), .key(.markOut)] {
      await #expect(throws: CueError.self) { try await desktop.plans(for: intent, in: nil) }
    }
  }
  @Test func neverSearchPrivateApps() async {
    let client = Client(pid: 88, bundle: "com.apple.Passwords", name: "Example")
    await #expect(throws: CueError.self) { try await DesktopReader().scan(client) }
    await #expect(throws: CueError.self) { try await OpticalReader.read(client) }
  }
  @Test func missingModelFailsLocally() async {
    let cache = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(
      path: "parakeet-tdt-0.6b-v3")
    let speech = ParakeetSession(directory: cache)
    await #expect(throws: CueError.self) { try await speech.prepare() }
    #expect(!FileManager.default.fileExists(atPath: cache.path))
  }
  @Test func detectsRepeatedAccessibilityElements() {
    let pid = ProcessInfo.processInfo.processIdentifier
    let first = AXUIElementCreateApplication(pid)
    let same = AXUIElementCreateApplication(pid)
    let seen: Set<ElementIdentity> = [.init(element: first), .init(element: same)]
    #expect(seen.count == 1)
  }
  @Test func audioUsesBoundedPCM() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    let collector = try SampleCollector(format: format)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
    buffer.frameLength = 4800
    let channel = try #require(buffer.floatChannelData?[0])
    for i in 0..<4800 { channel[i] = sin(Float(i) / 20) * 0.5 }
    for _ in 0..<4 { collector.push(buffer) }
    let samples = try collector.take()
    #expect((6200...6500).contains(samples.count))
    #expect(samples.contains { abs($0) > 0.2 })
    #expect(throws: CueError.self) { try collector.take() }
    for _ in 0..<202 { collector.push(buffer) }
    #expect(throws: CueError.self) { try collector.take() }
  }
}

struct OpticalGuideTests {
  @Test @MainActor func syntheticVisibleTextCanOnlyGuide() throws {
    let size = NSSize(width: 820, height: 260)
    let image = NSImage(size: size, flipped: false) { box in
      NSColor.white.setFill()
      box.fill()
      ("Preview" as NSString).draw(
        at: NSPoint(x: 110, y: 90),
        withAttributes: [
          .font: NSFont.systemFont(ofSize: 68, weight: .semibold),
          .foregroundColor: NSColor.black,
        ])
      return true
    }
    let bitmap = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let window = CGRect(x: 70, y: 120, width: size.width, height: size.height)
    let found = try OpticalReader.recognize(bitmap, frame: window)
    let label = try #require(Match(query: "Preview", candidates: found).exact)
    #expect(label.detail == "Visible text")
    #expect(!label.clickable)
    #expect(window.contains(label.frame))
    #expect(Match(query: "Preview", candidates: found.filter(\.clickable)).choices.isEmpty)
  }
}
