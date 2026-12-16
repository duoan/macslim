import Foundation

public struct InstalledApp: Hashable, Sendable {
    public var url: URL
    public var bundleID: String
    public var name: String

    public init(url: URL, bundleID: String, name: String) {
        self.url = url
        self.bundleID = bundleID
        self.name = name
    }

    public var isApple: Bool { bundleID.lowercased().hasPrefix("com.apple.") }
}

public protocol RunningAppsProviding: Sendable {
    func runningBundleIDs() -> Set<String>
}

public struct ScanEnvironment: Sendable {
    public var home: URL
    public var applicationsDirs: [URL]
    public var installedApps: [InstalledApp]
    public var hasFullDiskAccess: Bool
    public var commandRunner: any CommandRunning
    public var now: Date
    /// 扫描时正在运行的程序（bundle ID）。它们的缓存清了马上又会生成，所以不列出来。
    public var runningBundleIDs: Set<String>
    /// 某个应用或文件夹最后一次被使用的时间（实际环境里来自 Spotlight），用来决定建不建议清。
    public var lastUsed: @Sendable (URL) -> Date?

    public init(home: URL, applicationsDirs: [URL], installedApps: [InstalledApp], hasFullDiskAccess: Bool,
                commandRunner: any CommandRunning, now: Date, runningBundleIDs: Set<String> = [],
                lastUsed: @escaping @Sendable (URL) -> Date? = { _ in nil }) {
        self.home = home
        self.applicationsDirs = applicationsDirs
        self.installedApps = installedApps
        self.hasFullDiskAccess = hasFullDiskAccess
        self.commandRunner = commandRunner
        self.now = now
        self.runningBundleIDs = runningBundleIDs
        self.lastUsed = lastUsed
    }

    /// 已安装、非 Apple 应用的 bundle ID → 应用，键为小写。
    public var nonAppleAppsByBundleID: [String: InstalledApp] {
        var map: [String: InstalledApp] = [:]
        for app in installedApps where !app.isApple {
            map[app.bundleID.lowercased()] = app
        }
        return map
    }
}
