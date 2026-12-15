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

    public init(home: URL, applicationsDirs: [URL], installedApps: [InstalledApp], hasFullDiskAccess: Bool,
                commandRunner: any CommandRunning, now: Date) {
        self.home = home
        self.applicationsDirs = applicationsDirs
        self.installedApps = installedApps
        self.hasFullDiskAccess = hasFullDiskAccess
        self.commandRunner = commandRunner
        self.now = now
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
