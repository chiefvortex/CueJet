import AppKit
import CueCore
import Darwin
import Foundation

/// An explicit lab mode. The helper can only preview and confirm one identified test marker.
/// It receives session IDs, never voice input, an application name, code, or a user-supplied path.
@MainActor final class ResolveLab {
  private var worker: Process?
  private var input: FileHandle?
  private var output: FileHandle?
  private var busy = false
  private let interpreter = URL(
    filePath:
      "/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Applications/ResolvePython")

  func close() {
    try? input?.close()
    try? output?.close()
    if let worker, worker.isRunning { worker.terminate() }
    worker = nil
    input = nil
    output = nil
  }

  private func launch() throws {
    guard let source = Bundle.main.url(forResource: "ResolveMarker", withExtension: "py"),
      FileManager.default.isExecutableFile(atPath: interpreter.path)
    else { throw CueError.message("This test requires the packaged app and ResolvePython.") }
    let process = Process()
    let requests = Pipe()
    let replies = Pipe()
    process.executableURL = interpreter
    process.arguments = ["-I", "-B", "-u", source.path, "--stdio"]
    process.standardInput = requests
    process.standardOutput = replies
    process.standardError = FileHandle.nullDevice
    try process.run()
    worker = process
    input = requests.fileHandleForWriting
    output = replies.fileHandleForReading
    _ = fcntl(requests.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
  }

  private func reply(_ expected: String, timeoutMS: Double) async throws -> UInt64 {
    guard let output else { throw CueError.message("Open Resolve first.") }
    return try await Self.readReply(output, expecting: expected, timeoutMS: timeoutMS)
  }

  static func readReply(_ output: FileHandle, expecting expected: String, timeoutMS: Double)
    async throws -> UInt64
  {
    // Foundation's read(upToCount:) can wait for the buffer to fill even once a complete
    // line has arrived. Read only the bytes available on this persistent pipe.
    let fd = output.fileDescriptor
    let flags = fcntl(fd, F_GETFL)
    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
      throw CueError.message("The Resolve connection closed.")
    }
    let start = Tick.now
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 128)
    while Tick.ms(start) < timeoutMS {
      try Task.checkCancellation()
      let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
      if count < 0 && (errno == EAGAIN || errno == EINTR) {
        try await Task.sleep(for: .microseconds(450))
        continue
      }
      guard count > 0 else { break }
      data.append(contentsOf: buffer.prefix(count))
      if data.count > 128 { break }
      guard data.last == 10 else { continue }
      let fields = String(decoding: data.dropLast(), as: UTF8.self).split(separator: " ")
      guard fields.count == 2 else { break }
      if fields[0] == expected, let value = UInt64(fields[1]) { return value }
      if fields[0] == "error" {
        let message: String =
          switch fields[1] {
          case "scratch": "Open the empty Voice test timeline in CueJet Voice Lab on the Edit page."
          case "media": "The marker lab requires a timeline with no clips."
          case "rate": "Use a whole-number frame rate and non-drop timecode for this test."
          case "occupied": "That frame already has a marker. Move to an empty frame."
          case "changed", "expired": "The timeline or playhead changed, or the preview expired."
          case "declined": "Resolve declined the marker. Check the timeline."
          case "unverified": "Check Resolve. The new marker couldn’t be verified."
          default: "Open Resolve and check that local scripting is available."
          }
        throw CueError.message(message)
      }
      break
    }
    throw CueError.message("Resolve didn’t reply. Check the timeline before trying again.")
  }

  private func connect() async throws {
    if worker?.isRunning == true { return }
    close()
    try launch()
    _ = try await reply("ready", timeoutMS: 2500)
  }

  func warm() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    do { try await connect() } catch { close() }
  }

  func preview(id: UUID) async throws -> UInt64 {
    guard !busy else { throw CueError.message("Resolve is connecting. Try again shortly.") }
    busy = true
    defer { busy = false }
    do {
      try await connect()
      try Task.checkCancellation()
      guard let input else { throw CancellationError() }
      try input.write(contentsOf: Data("preview \(id.uuidString)\n".utf8))
      return try await reply("ready", timeoutMS: 1500)
    } catch {
      close()
      throw error
    }
  }

  func confirm(plan: Plan, approved: Bool, session: UUID, practice: Bool) async throws -> UInt64 {
    guard !busy, let input, worker?.isRunning == true, !Task.isCancelled,
      Policy.mayAddLabMarker(
        plan, enabled: Trial.markerLab, approved: approved, session: session,
        current: Desktop.frontmost(), practice: practice)
    else { throw CueError.message("The test preview changed. Ask again in Resolve.") }
    busy = true
    defer { busy = false }
    do {
      try input.write(contentsOf: Data("confirm \(session.uuidString)\n".utf8))
      return try await reply("observed", timeoutMS: 2000)
    } catch {
      close()
      throw error
    }
  }
}
