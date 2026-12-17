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
    /// 界面上显示的路径：家目录里的写成 ~/…。
    public func displayPath(_ url: URL) -> String { Self.displayPath(url, home: home) }

    /// 路径本身不解析符号链接：符号链接显示它自己（移到废纸篓的是它），不是它指向的地方。
    /// 只在和家目录比较时认几种写法：/var、/tmp 是 /private/var、/private/tmp 的符号链接，是同一个地方。
    static func displayPath(_ url: URL, home: URL) -> String {
        let path = url.path
        var homes = [home.path, home.resolvingSymlinksInPath().path]
        homes += homes.map { $0.hasPrefix("/private/") ? String($0.dropFirst("/private".count)) : "/private" + $0 }
        guard let home = homes.first(where: { path.hasPrefix($0 + "/") }) else { return path }
        return "~" + path.dropFirst(home.count)
    }

    /// 拍截图用的演示家目录（scripts/make-demo-home.sh 放了标记）：界面上不提"测试家目录"，
    /// 大文件用真实的标准；删东西、跑命令照旧按测试家目录（假的废纸篓、不跑 brew 之类）。
    public var isDemo: Bool { isFixture && Self.isDemoHome(home) }

    /// 空间地图从哪里开始：整个磁盘；测试家目录就从它自己开始，免得量到真实磁盘。
    public var diskMapRoot: URL { Self.diskMapRoot(home: home, isFixture: isFixture) }

    static func diskMapRoot(home: URL, isFixture: Bool) -> URL {
        isFixture ? home : URL(filePath: "/", directoryHint: .isDirectory)
    }
    static let demoMarker = "Library/.macslim-demo"
    static func isDemoHome(_ home: URL) -> Bool { FileManager.default.fileExists(atPath: home.appending(path: demoMarker).path) }
    /// 假家目录里的文件都很小，所以门槛降到 1 MB / 0.5 MB，免得为了测试写几百 MB 的文件。
    public var largeFileCriteria: LargeFileCriteria
    /// 一键关功能时退出、重开应用。测试家目录里是假的：绝不退出真实的应用。
    public var appQuitter: any AppQuitting = NoAppQuitter()

    /// MacSlim 自己的数据目录（清理记录、备份、系统数据快照）。
    public var supportDirectory: URL { Self.supportDirectory(home: home) }

    public static let supportFolderName = "MacSlim"
    /// 改名前的文件夹名。
    static let legacySupportFolderName = "Deep Clean"

    public static func supportDirectory(home: URL) -> URL {
        home.appending(path: "Library/Application Support/\(supportFolderName)", directoryHint: .isDirectory)
    }

    /// 改名前的数据（清理记录、备份）搬到新文件夹；新文件夹已经有了就什么都不做。
    public static func migrateSupportDirectory(home: URL) {
        let fm = FileManager.default
        let old = home.appending(path: "Library/Application Support/\(legacySupportFolderName)", directoryHint: .isDirectory)
        let new = supportDirectory(home: home)
        guard FileSystem.isRealDirectory(old), !FileSystem.lexists(new) else { return }
        try? fm.moveItem(at: old, to: new)
    }

    /// DEEPCLEAN_HOME（测试、演示用的假家目录），解析过符号链接。没设置是 nil：用真实的家目录。
    /// 设置了就是测试家目录，哪怕是空的（`DEEPCLEAN_HOME=$拼错的变量`）：空的、指向的不是文件夹都是错，
    /// 绝不当成没设置、退回去扫真实的家目录、往真的废纸篓里移东西。
    /// 真实的家目录、它上面的每一层（/、/Users）和它的资源库也不行：测试家目录里的规则（装着的应用只看
    /// <家目录>/Applications，真实的应用大多会被当成卸载了）会跑在真实数据上，东西会被移进真的 ~/.Trash。
    public static func testHome(processEnvironment: [String: String],
                                realHomes: [URL] = AppEnvironment.realHomes()) -> Result<URL, CommandLineTool.SetupError>? {
        guard let value = processEnvironment["DEEPCLEAN_HOME"] else { return nil }
        guard !value.isEmpty else { return .failure(.emptyTestHome) }
        let home = URL(filePath: value, directoryHint: .isDirectory).resolvingSymlinksInPath()
        guard FileSystem.isRealDirectory(home) else { return .failure(.missingTestHome(value)) }
        guard !isRealData(home, realHomes: realHomes) else { return .failure(.realHomeAsTestHome(value)) }
        return .success(home)
    }

    /// 这个用户真实的家目录（几种问法，HOME 环境变量可能被改过）。
    public static func realHomes() -> [URL] {
        var homes = [FileManager.default.homeDirectoryForCurrentUser, URL(filePath: NSHomeDirectory())]
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            homes.append(URL(filePath: String(cString: dir)))
        }
        return homes
    }

    /// 数据卷的根。/Users 之类经过 firmlink 也能写成 /System/Volumes/Data/Users，可这个根自己的 inode 和 / 不一样。
    static let dataVolumeRoot = "/System/Volumes/Data"

    /// 去掉 /System/Volumes/Data 前缀后的写法（它本身就是 /）；没有这个前缀是 nil。
    static func strippingDataVolumeRoot(_ path: String) -> String? {
        let root = dataVolumeRoot
        if path.caseInsensitiveCompare(root) == .orderedSame { return "/" }
        guard path.count > root.count, path.lowercased().hasPrefix(root.lowercased() + "/") else { return nil }
        return String(path.dropFirst(root.count))
    }

    /// dir 是真实的家目录、它上面的某一层（/、/Users）或者它的 Library。按文件的身份比（设备号和 inode）：
    /// 符号链接、大小写不同的写法都认得出来。/System/Volumes/Data 开头的写法先去掉这个前缀再比（路径和身份都比）：
    /// 数据卷的根是家目录上面的一层，可它的 inode 和 / 不一样，只比身份认不出来。
    static func isRealData(_ dir: URL, realHomes: [URL]) -> Bool {
        func spellings(_ url: URL) -> [String] {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            return [path] + [strippingDataVolumeRoot(path)].compactMap { $0 }
        }
        let candidates = spellings(dir)
        let targets = Set(candidates.compactMap { FileSystem.identity(URL(filePath: $0)) })
        guard !targets.isEmpty else { return false }
        var refused = ["/Users"]
        for home in realHomes {
            for spelling in spellings(home) {
                for path in [spelling, dataVolumeRoot + spelling] {
                    var ancestor = URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
                    refused.append(ancestor.appending(path: "Library", directoryHint: .isDirectory).path)
                    while true {
                        refused.append(ancestor.path)
                        guard ancestor.path != "/" else { break }
                        ancestor = ancestor.deletingLastPathComponent().standardizedFileURL
                    }
                }
            }
        }
        func key(_ path: String) -> String {
            let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
            return trimmed.lowercased()
        }
        let refusedKeys = Set(refused.map(key))
        if candidates.contains(where: { refusedKeys.contains(key($0)) }) { return true }
        return refused.contains { path in FileSystem.identity(URL(filePath: path)).map(targets.contains) ?? false }
    }

    /// DEEPCLEAN_HOME 设置了却不对（空的、文件夹不存在）时报错，调用的人要停下来，不能改用真实环境。
    /// migrate：启动时把旧名字的支持文件夹改成新名字。测试传一个什么都不做的，免得动到真实的家目录。
    public static func make(processEnvironment: [String: String] = ProcessInfo.processInfo.environment,
                            migrate: (URL) -> Void = { migrateSupportDirectory(home: $0) })
        throws(CommandLineTool.SetupError) -> AppEnvironment {
        let runner = ProcessCommandRunner()
        if let fixture = testHome(processEnvironment: processEnvironment) {
            let home = try fixture.get()
            migrate(home)
            let trash = home.appending(path: ".Trash", directoryHint: .isDirectory)
            // 和命令行 macslim 一样：装着的应用、命令只看这个家目录，结果不受这台 Mac 装了什么影响
            let scanEnv = ScanEnvironment.fixture(home: home)
            return AppEnvironment(home: home, scanEnvironment: scanEnv,
                                  policy: ProtectionPolicy(home: home, applicationsDirs: scanEnv.applicationsDirs),
                                  scanner: .fixture(home: home, searchPath: processEnvironment["PATH"]),
                                  trasher: DirectoryTrasher(trashDirectory: trash),
                                  trashDirectory: trash, history: HistoryStore(fileURL: HistoryStore.defaultURL(home: home)),
                                  commandRunner: runner, runningApps: WorkspaceRunningApps(), isFixture: true,
                                  largeFileCriteria: isDemoHome(home) ? LargeFileCriteria() : {
                                      var c = LargeFileCriteria()
                                      c.minBytes = 1_000_000
                                      c.staleMinBytes = 500_000
                                      return c
                                  }())
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        migrate(home)
        let scanEnv = ScanEnvironment.live(home: home)
        var env = AppEnvironment(home: home, scanEnvironment: scanEnv,
                              policy: ProtectionPolicy(home: home, applicationsDirs: scanEnv.applicationsDirs),
                              scanner: .live(), trasher: SystemTrasher(),
                              trashDirectory: home.appending(path: ".Trash", directoryHint: .isDirectory),
                              history: HistoryStore(fileURL: HistoryStore.defaultURL(home: home)),
                              commandRunner: runner, runningApps: WorkspaceRunningApps(), isFixture: false,
                              largeFileCriteria: LargeFileCriteria())
        env.appQuitter = WorkspaceQuitter()
        return env
    }

    /// 重新读取已安装应用、FDA 状态和当前时间（每次扫描前调用）。
    public func refreshedScanEnvironment() -> ScanEnvironment {
        var env = scanEnvironment
        env.installedApps = InstalledApps.scan(dirs: env.applicationsDirs)
        env.hasFullDiskAccess = Permissions.hasFullDiskAccess(probes: Permissions.liveProbes(home: home))
        env.now = Date()
        env.runningBundleIDs = WorkspaceRunningApps().runningBundleIDs()
        env.lastUsed = { InstalledApps.lastUsedDate($0) }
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
