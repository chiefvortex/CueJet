import Foundation

// Enumerate app metadata once at startup. No recursive search, no document indexing.
public enum AppInventory {
  @concurrent public static func catalog() async -> CommandParser {
    let manager = FileManager.default
    let roots = [
      URL(filePath: "/Applications"), URL(filePath: "/System/Applications"),
      URL.homeDirectory.appending(path: "Applications"),
    ]
    var items = LaunchItem.defaults
    var seen = Set(items.flatMap(\.bundleIDs))
    for root in roots {
      let apps =
        (try? manager.contentsOfDirectory(
          at: root, includingPropertiesForKeys: nil,
          options: [.skipsHiddenFiles])) ?? []
      for path in apps where path.pathExtension == "app" {
        if Task.isCancelled { return .standard }
        let title = path.deletingPathExtension().lastPathComponent
        guard let bundle = Bundle(url: path), let id = bundle.bundleIdentifier, !seen.contains(id),
          (bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool) != true,
          !Client(pid: 1, bundle: id, name: title).protected,
          !title.lowercased().contains("uninstall"), title.count <= 70
        else { continue }
        seen.insert(id)
        items.append(LaunchItem(id, title, [id]))
      }
    }
    return CommandParser(items: items)
  }
}
