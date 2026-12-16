import Foundation

public struct VolumeInfo: Sendable, Equatable {
    public var total: Int64
    /// 用 ImportantUsage：包含系统可以随时清除的空间（purgeable）。
    public var available: Int64

    public var used: Int64 { max(0, total - available) }

    public init(total: Int64, available: Int64) {
        self.total = total
        self.available = available
    }

    public static func current() throws -> VolumeInfo {
        let values = try URL(filePath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                                    .volumeAvailableCapacityForImportantUsageKey])
        return VolumeInfo(total: Int64(values.volumeTotalCapacity ?? 0),
                          available: values.volumeAvailableCapacityForImportantUsage ?? 0)
    }
}

extension ScanEnvironment {
    public static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ScanEnvironment {
        let appDirs = [URL(filePath: "/Applications", directoryHint: .isDirectory),
                       home.appending(path: "Applications", directoryHint: .isDirectory)]
        return ScanEnvironment(home: home, applicationsDirs: appDirs, installedApps: InstalledApps.scan(dirs: appDirs),
                               hasFullDiskAccess: Permissions.hasFullDiskAccess(probes: Permissions.liveProbes(home: home)),
                               commandRunner: ProcessCommandRunner(), now: Date(),
                               runningBundleIDs: WorkspaceRunningApps().runningBundleIDs(),
                               lastUsed: { InstalledApps.lastUsedDate($0) })
    }
}

extension Scanner {
    /// 顺序就是认领优先级：具体规则在前，按文件夹兜底的缓存规则在最后。
    public static func live(includeCommands: Bool = true) -> Scanner {
        var providers: [any ItemProvider] = [JetBrainsProvider(), StaticRuleProvider(rules: BuiltInRules.all)]
        if includeCommands { providers.append(SimulatorProvider()) }
        providers += [DeviceSupportProvider(), DownloadsInstallersProvider(), LibraryCachesProvider(), AppDataCachesProvider(), UninstalledLeftoversProvider(),
                      ProjectArtifactsProvider()]
        // brew / conda / docker 清的是整台机器，测试家目录里不能有
        if includeCommands { providers.append(DevToolCommandsProvider()) }
        providers.append(OldToolVersionsProvider())
        return Scanner(providers: providers)
    }
}
