import Foundation

public enum Permissions {
    /// 有任意一个探测路径存在并且能列出内容 → 有完全磁盘访问权限。全都读不了或都不存在 → 没有。
    public static func hasFullDiskAccess(probes: [URL]) -> Bool {
        probes.contains { url in
            FileSystem.isRealDirectory(url) && (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil
        }
    }

    public static func liveProbes(home: URL) -> [URL] {
        ["Library/Safari", "Library/Mail", "Library/Messages"].map {
            home.appending(path: $0, directoryHint: .isDirectory)
        }
    }

    public static let fullDiskAccessSettings =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    public static let appManagementSettings =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!
}
