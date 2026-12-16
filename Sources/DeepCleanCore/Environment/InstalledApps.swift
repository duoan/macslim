import AppKit
import CoreServices
import Foundation

public enum InstalledApps {
    /// 每个目录往下看两层（覆盖 /Applications/Utilities），不进入 .app 内部。读不到 bundle ID 的跳过。
    public static func scan(dirs: [URL]) -> [InstalledApp] {
        var apps: [InstalledApp] = []
        for dir in dirs {
            for name in LibraryCachesProvider.children(of: dir) {
                let url = dir.appending(path: name, directoryHint: .inferFromPath)
                if name.hasSuffix(".app") {
                    if let app = read(url) { apps.append(app) }
                } else if FileSystem.isRealDirectory(url) {
                    for inner in LibraryCachesProvider.children(of: url) where inner.hasSuffix(".app") {
                        if let app = read(url.appending(path: inner, directoryHint: .inferFromPath)) { apps.append(app) }
                    }
                }
            }
        }
        return apps
    }

    private static func read(_ url: URL) -> InstalledApp? {
        let plistURL = url.appending(path: "Contents/Info.plist", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = plist["CFBundleIdentifier"] as? String, !id.isEmpty else { return nil }
        let fileName = url.deletingPathExtension().lastPathComponent
        let name = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String) ?? fileName
        return InstalledApp(url: url, bundleID: id, name: name.isEmpty ? fileName : name, displayName: displayName(of: url))
    }

    /// Finder 里显示的名字（会按系统语言换成本地化的名字），不带 .app。
    static func displayName(of url: URL) -> String {
        let shown = FileManager.default.displayName(atPath: url.path)
        let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
        return name.isEmpty ? url.deletingPathExtension().lastPathComponent : name
    }

    /// Spotlight 记录的最后使用时间；没有索引时返回 nil。
    public static func lastUsedDate(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

public struct WorkspaceRunningApps: RunningAppsProviding {
    public init() {}

    public func runningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
}
