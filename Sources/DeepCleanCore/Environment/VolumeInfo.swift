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
        current(home: home, applicationsDirs: [URL(filePath: "/Applications", directoryHint: .isDirectory),
                                               home.appending(path: "Applications", directoryHint: .isDirectory)])
    }

    /// 测试家目录（DEEPCLEAN_HOME）：装着的应用只看它自己的 Applications。正在运行的程序和最后使用时间和应用一样问系统
    /// （扫描前 AppEnvironment.refreshedScanEnvironment 也是这样刷新的）。
    public static func fixture(home: URL, runningApps: any RunningAppsProviding = WorkspaceRunningApps()) -> ScanEnvironment {
        current(home: home, applicationsDirs: [home.appending(path: "Applications", directoryHint: .isDirectory)],
                runningApps: runningApps)
    }

    private static func current(home: URL, applicationsDirs: [URL],
                                runningApps: any RunningAppsProviding = WorkspaceRunningApps()) -> ScanEnvironment {
        ScanEnvironment(home: home, applicationsDirs: applicationsDirs, installedApps: InstalledApps.scan(dirs: applicationsDirs),
                        hasFullDiskAccess: Permissions.hasFullDiskAccess(probes: Permissions.liveProbes(home: home)),
                        commandRunner: ProcessCommandRunner(), now: Date(),
                        runningBundleIDs: runningApps.runningBundleIDs(),
                        lastUsed: { InstalledApps.lastUsedDate($0) })
    }
}

extension Scanner {
    /// 顺序就是认领优先级：具体规则在前，按文件夹兜底的缓存规则在最后。
    public static func live(includeCommands: Bool = true) -> Scanner {
        make(includeCommands: includeCommands, jetBrains: JetBrainsProvider(), leftovers: UninstalledLeftoversProvider())
    }

    /// 测试家目录（DEEPCLEAN_HOME）：不跑 brew、simctl 这类动整台机器的命令；"装没装"只看这个家目录：
    /// 应用看它的 Applications（不问 LaunchServices），命令看它里面的命令文件夹和 PATH 里在它里面的文件夹，
    /// 输入法、设置面板不看系统的。结果不受这台 Mac 装了什么影响。
    public static func fixture(home: URL, searchPath: String? = ProcessInfo.processInfo.environment["PATH"]) -> Scanner {
        // 两边都按内核的方式解析（.. 、符号链接、/var 和 /private/var）再比："<家目录>/../外面" 不算在家目录里
        let homeParts = ProtectionPolicy.resolved(home, keepingLast: false)
        let pathDirs = (searchPath ?? "").split(separator: ":").compactMap { entry -> String? in
            let parts = ProtectionPolicy.resolved(URL(filePath: String(entry), directoryHint: .isDirectory), keepingLast: false)
            guard parts.count > homeParts.count, Array(parts.prefix(homeParts.count)) == homeParts else { return nil }
            return "/" + parts.dropFirst().joined(separator: "/")
        }
        let leftovers = UninstalledLeftoversProvider(
            ownName: home.lastPathComponent, isRegistered: { _ in false },
            commandExists: { UninstalledLeftoversProvider.commandInstalled($0, home: $1, systemDirs: pathDirs) },
            systemBundleDirs: false)
        return make(includeCommands: false, jetBrains: JetBrainsProvider(isRegistered: { _ in false }), leftovers: leftovers)
    }

    private static func make(includeCommands: Bool, jetBrains: JetBrainsProvider, leftovers: UninstalledLeftoversProvider) -> Scanner {
        var providers: [any ItemProvider] = [jetBrains, StaticRuleProvider(rules: BuiltInRules.all)]
        if includeCommands { providers.append(SimulatorProvider()) }
        providers += [DeviceSupportProvider(), DownloadsInstallersProvider(), LibraryCachesProvider(), AppDataCachesProvider(), leftovers,
                      ProjectArtifactsProvider()]
        // brew / conda / docker 清的是整台机器，测试家目录里不能有
        if includeCommands { providers.append(DevToolCommandsProvider()) }
        providers.append(OldToolVersionsProvider())
        return Scanner(providers: providers)
    }
}
