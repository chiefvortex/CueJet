import ApplicationServices
import Foundation

public enum ControlAccess {
  public static var displayName: String {
    ProcessInfo.processInfo.isOperatingSystemAtLeast(
      .init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
      ? "System & App Protection Override" : "Accessibility"
  }

  // Check the specific bundle on new systems. Older SDKs can only provide the
  // general check. Each AX operation must still handle a target declining it.
  public static func granted(for target: Client) -> Bool {
    guard !target.protected else { return false }
    #if compiler(>=6.4.4)
      if #available(macOS 27.3, *) {
        let options = [kAXTrustedCheckOptionTargetBundleIdentifier as String: target.bundle]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
      }
    #endif
    return AXIsProcessTrusted()
  }

  public static func require(_ target: Client) throws {
    guard granted(for: target) else {
      throw CueError.message("Allow CueJet to control \(target.name) under \(displayName).")
    }
  }
}
