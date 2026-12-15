import Foundation

/// 应用用到的全部依赖。设置了 DEEPCLEAN_HOME 时，一切都指向那个假家目录：
/// 废纸篓是 <假家目录>/.Trash，不跑 simctl 命令，绝不碰真实数据。
public struct AppEnvironment: Sendable {
    public var home: URL
    public var scanEnvironment: ScanEnvironment
    public var policy: ProtectionPolicy
    public var scanner: Scanner
    public var trasher: any Trasher
    public var trashDirectory: URL
    public var history: HistoryStore
    public var commandRunner: any CommandRunning
    public var runningApps: any RunningAppsProviding
    public var isFixture: Bool

    public static func make(processEnvironment: [String: String] = ProcessInfo.processInfo.environment) -> AppEnvironment {
        let runner = ProcessCommandRunner()
        if let fixture = processEnvironment["DEEPCLEAN_HOME"], !fixture.isEmpty {
            let home = URL(filePath: fixture, directoryHint: .isDirectory).resolvingSymlinksInPath()
            let appDirs = [home.appending(path: "Applications", directoryHint: .isDirectory)]
            let trash = home.appending(path: ".Trash", directoryHint: .isDirectory)
            let scanEnv = ScanEnvironment(home: home, applicationsDirs: appDirs, installedApps: InstalledApps.scan(dirs: appDirs),
                                          hasFullDiskAccess: Permissions.hasFullDiskAccess(probes: Permissions.liveProbes(home: home)),
                                          commandRunner: runner, now: Date())
            return AppEnvironment(home: home, scanEnvironment: scanEnv,
                                  policy: ProtectionPolicy(home: home, applicationsDirs: appDirs),
                                  scanner: .live(includeCommands: false), trasher: DirectoryTrasher(trashDirectory: trash),
                                  trashDirectory: trash, history: HistoryStore(fileURL: HistoryStore.defaultURL(home: home)),
                                  commandRunner: runner, runningApps: WorkspaceRunningApps(), isFixture: true)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let scanEnv = ScanEnvironment.live(home: home)
        return AppEnvironment(home: home, scanEnvironment: scanEnv,
                              policy: ProtectionPolicy(home: home, applicationsDirs: scanEnv.applicationsDirs),
                              scanner: .live(), trasher: SystemTrasher(),
                              trashDirectory: home.appending(path: ".Trash", directoryHint: .isDirectory),
                              history: HistoryStore(fileURL: HistoryStore.defaultURL(home: home)),
                              commandRunner: runner, runningApps: WorkspaceRunningApps(), isFixture: false)
    }

    /// 重新读取已安装应用、FDA 状态和当前时间（每次扫描前调用）。
    public func refreshedScanEnvironment() -> ScanEnvironment {
        var env = scanEnvironment
        env.installedApps = InstalledApps.scan(dirs: env.applicationsDirs)
        env.hasFullDiskAccess = Permissions.hasFullDiskAccess(probes: Permissions.liveProbes(home: home))
        env.now = Date()
        return env
    }

    public func makeCleaner(extraSoftPaths: [URL]) -> Cleaner {
        Cleaner(policy: policy.adding(softPaths: extraSoftPaths), trasher: trasher, history: history,
                runningApps: runningApps, commandRunner: commandRunner)
    }

    public var trashManager: TrashManager {
        TrashManager(history: history, trashDirectory: trashDirectory)
    }
}
