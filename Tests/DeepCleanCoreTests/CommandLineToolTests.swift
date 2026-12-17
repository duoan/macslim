import Foundation
import Testing
@testable import DeepCleanCore

/// 命令行工具 macslim：只扫描、只输出，不改动任何文件。
@Suite struct CommandLineToolTests {
    @Test func parsesArguments() {
        #expect(CommandLineTool.parse([]) == .scan(paths: false))
        #expect(CommandLineTool.parse(["--paths"]) == .scan(paths: true))
        #expect(CommandLineTool.parse(["-p"]) == .scan(paths: true))
        #expect(CommandLineTool.parse(["--help"]) == .help)
        #expect(CommandLineTool.parse(["-h"]) == .help)
        #expect(CommandLineTool.parse(["--version"]) == .version)
        #expect(CommandLineTool.parse(["-v"]) == .version)
        // 不认识的参数（比如以为能删东西的 --clean）：不扫描，告诉用户怎么用
        #expect(CommandLineTool.parse(["--clean"]) == .invalid("--clean"))
        #expect(CommandLineTool.parse(["--paths", "x"]) == .invalid("x"))
    }

    /// Homebrew 把 /opt/homebrew/bin/macslim 链接到 MacSlim.app/Contents/Helpers/macslim：
    /// 顺着链接找到应用，翻译和版本号都从应用里取。
    @Test func findsTheAppItShipsIn() throws {
        let h = try TempHome()
        try h.file("Applications/MacSlim.app/Contents/Helpers/macslim")
        try FileManager.default.createDirectory(at: h.url("bin"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: h.url("bin/macslim"),
                                                   withDestinationURL: h.url("Applications/MacSlim.app/Contents/Helpers/macslim"))
        let app = try #require(CommandLineTool.appBundle(containing: h.url("bin/macslim")))
        #expect(app.resolvingSymlinksInPath().path == h.url("Applications/MacSlim.app").resolvingSymlinksInPath().path)
        // swift run 的时候不在应用里
        try h.file(".build/release/macslim")
        #expect(CommandLineTool.appBundle(containing: h.url(".build/release/macslim")) == nil)
    }

    private func result(_ h: TempHome) -> ScanResult {
        let xcode = CleanItem(ruleID: "xcode.derivedData", title: "Xcode 编译缓存", category: .developer, safety: .safe,
                              action: .trash, paths: [h.url("Library/Developer/Xcode/DerivedData/A")], bytes: 7_000_000_000,
                              consequence: "")
        let maven = CleanItem(ruleID: "dev.maven", title: "Maven 本地仓库", category: .developer, safety: .review,
                              action: .trash, paths: [h.url(".m2/repository")], bytes: 1_000_000_000, consequence: "")
        let docker = CleanItem(ruleID: "docker.buildCache", title: "Docker 构建缓存", category: .developer, safety: .safe,
                               action: .run(ShellCommand(executable: "/usr/local/bin/docker", arguments: ["builder", "prune"])),
                               paths: [], bytes: 800_000_000, consequence: "")
        let chrome = CleanItem(ruleID: "chrome.cache", title: "Chrome · 网页缓存", category: .browser, safety: .safe,
                               action: .trash, paths: [h.url("Library/Caches/Google/Chrome/Default/Cache")], bytes: 2_000_000_000,
                               ownerBundleIDs: ["com.google.Chrome"], consequence: "")
        return ScanResult(items: [xcode, maven, docker, chrome], skipped: [], softPaths: [], duration: .milliseconds(1200))
    }

    @Test func reportMarksWhatTheAppWouldTick() throws {
        let h = try TempHome()
        let text = CommandLineTool.report(result(h), home: h.root, running: ["com.google.Chrome"],
                                          showPaths: false, hasFullDiskAccess: true)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.contains { $0.hasPrefix("  ✓") && $0.contains("Xcode 编译缓存") })
        #expect(lines.contains { $0.hasPrefix("   ") && $0.contains("Maven 本地仓库") && $0.contains("不建议清理") })
        #expect(lines.contains { $0.contains("Docker 构建缓存") && $0.contains("不能恢复") })
        // Chrome 开着：应用里不会勾，这里也不打勾，并说要先退出
        #expect(lines.contains { $0.hasPrefix("   ") && $0.contains("Chrome · 网页缓存") && $0.contains("需先退出") })
        #expect(!text.contains(h.root.path))
        #expect(text.contains("没有改动任何文件"))
    }

    /// --paths 列出每个路径，家目录写成 ~，贴到 issue 里不会带出用户名。
    @Test func pathsAreShownRelativeToHome() throws {
        let h = try TempHome()
        let text = CommandLineTool.report(result(h), home: h.root, running: [], showPaths: true, hasFullDiskAccess: false)
        #expect(text.contains("~/Library/Developer/Xcode/DerivedData/A"))
        #expect(!text.contains(h.root.path))
        #expect(text.contains("完全磁盘访问权限"))
    }

    /// --paths 显示的是会被移到废纸篓的那个路径：符号链接是它自己，不是它指向的地方（可能是"文稿"里的论文）。
    @Test func pathsShowTheSymlinkNotItsTarget() throws {
        let h = try TempHome()
        let link = try h.symlink("Library/Caches/thesis-link", to: try h.dir("Documents/Thesis"))
        let item = CleanItem(ruleID: "caches.other", title: "x", category: .systemCache, safety: .safe, action: .trash,
                             paths: [link], bytes: 4096, consequence: "")
        let result = ScanResult(items: [item], skipped: [], softPaths: [], duration: .zero)
        let text = CommandLineTool.report(result, home: h.root, running: [], showPaths: true, hasFullDiskAccess: true)
        #expect(text.contains("~/Library/Caches/thesis-link"))
        #expect(!text.contains("Documents/Thesis"))
        // 家目录换一种写法传进来（/var/… 和 /private/var/…）：照样缩成 ~
        let otherHome = URL(filePath: otherSpelling(of: h.root.path), directoryHint: .isDirectory)
        let other = CommandLineTool.report(result, home: otherHome, running: [], showPaths: true, hasFullDiskAccess: true)
        #expect(other.contains("~/Library/Caches/thesis-link"))
        #expect(!other.contains(h.root.path))
    }
}

@Suite struct CommandLineFixtureTests {
    /// 设置了 DEEPCLEAN_HOME 的话，命令行和应用一样只扫那个假家目录，不扫真的家目录。
    @Test func scansTheTestHomeWhenSet() throws {
        let h = try TempHome()
        let setup = try CommandLineTool.scanSetup(processEnvironment: ["DEEPCLEAN_HOME": h.root.path])
        #expect(setup.env.home.resolvingSymlinksInPath() == h.root.resolvingSymlinksInPath())
        #expect(setup.env.applicationsDirs.allSatisfy { $0.path.hasPrefix(setup.env.home.path) })
    }

    /// DEEPCLEAN_HOME 的各种写法都不会退回去扫真的家目录、/Applications，也不跑 brew、simctl；
    /// 指向的文件夹不存在时报错（以前会扫一个空的家目录，还说没有完全磁盘访问权限）。
    @Test func oddTestHomeValuesNeverScanTheRealHome() throws {
        let h = try TempHome()
        let realHome = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        for value in [h.root.path, h.root.path + "/", otherSpelling(of: h.root.path)] {
            let setup = try CommandLineTool.scanSetup(processEnvironment: ["DEEPCLEAN_HOME": value])
            #expect(setup.env.home.resolvingSymlinksInPath().path != realHome, "\(value)")
            #expect(!setup.env.applicationsDirs.contains { $0.path == "/Applications" }, "\(value)")
            #expect(!setup.scanner.providerIDs.contains("devToolCommands") && !setup.scanner.providerIDs.contains("simulators"),
                    "\(value): \(setup.scanner.providerIDs)")
        }
        try h.file("not-a-folder")
        for value in [h.root.path + "/missing", "relative-dir-that-does-not-exist", h.url("not-a-folder").path] {
            #expect(throws: CommandLineTool.SetupError.missingTestHome(value), "\(value)") {
                try CommandLineTool.scanSetup(processEnvironment: ["DEEPCLEAN_HOME": value])
            }
        }
        #expect(CommandLineTool.message(for: .missingTestHome("/tmp/x")).contains("/tmp/x"))
    }

    /// 和应用一样：正在运行的程序问系统（它们的缓存清了马上又生成，不列）。
    @Test func testHomeScanSkipsCachesOfRunningApps() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/com.example.Running/x", bytes: 10_000)
        try h.file("Library/Caches/com.example.Running.ShipIt/x", bytes: 10_000)
        try h.file("Library/Caches/com.example.Idle/x", bytes: 10_000)
        let setup = try CommandLineTool.scanSetup(processEnvironment: ["DEEPCLEAN_HOME": h.root.path],
                                                  runningApps: FakeRunningApps(ids: ["com.example.Running"]))
        #expect(setup.env.runningBundleIDs == ["com.example.Running"])
        let result = await setup.scanner.scan(env: setup.env, basePolicy: testPolicy(h))
        #expect(result.items.flatMap(\.paths).map(\.lastPathComponent) == ["com.example.Idle"])
    }

    /// 测试家目录的结果不受这台 Mac 装了什么影响：装没装某个应用只看它的 Applications（不问 LaunchServices），
    /// 某个命令在不在只看它里面的命令文件夹和 PATH 里在它里面的文件夹。命令行和应用（AppEnvironment.make）一样。
    @Test func testHomeInstallLookupsStayInsideIt() async throws {
        let h = try TempHome()
        try h.dir("Library/Safari")  // 有完全磁盘访问权限
        try h.file(".claude/projects/session.jsonl", bytes: 6_000_000)
        try h.file(".aider/caches/x", bytes: 6_000_000)
        try h.file("Library/Caches/JetBrains/PyCharm2026.3/caches/x", bytes: 50_000)
        try h.file("Library/Application Support/JetBrains/PyCharm2026.3/options/x.xml")
        let environment = ["DEEPCLEAN_HOME": h.root.path, "PATH": "\(h.root.path)/tools/bin:/usr/bin:/bin:/opt/homebrew/bin"]
        func scan() async throws -> (cli: Set<String>, app: Set<String>) {
            let setup = try CommandLineTool.scanSetup(processEnvironment: environment, runningApps: FakeRunningApps())
            let cli = await setup.scanner.scan(env: setup.env, basePolicy: testPolicy(h))
            let appEnv = try AppEnvironment.make(processEnvironment: environment)
            var scanEnv = appEnv.refreshedScanEnvironment()
            scanEnv.runningBundleIDs = []
            let app = await appEnv.scanner.scan(env: scanEnv, basePolicy: appEnv.policy)
            return (Set(cli.items.map(\.ruleID)), Set(app.items.map(\.ruleID)))
        }
        // 这台 Mac 装没装 Claude、PyCharm、aider 都一样：测试家目录里没有
        let before = try await scan()
        #expect(before.cli == before.app)
        #expect(before.cli.isSuperset(of: ["leftover.com.anthropic.claudefordesktop", "leftover.cli.aider",
                                           "jetbrains.old.PyCharm2026.3"]), "\(before.cli.sorted())")

        try writeApp(h, "Claude", id: "com.anthropic.claudefordesktop")
        try writeApp(h, "PyCharm", id: "com.jetbrains.pycharm")
        try Data(#"{"dataDirectoryName":"PyCharm2026.3"}"#.utf8)
            .write(to: h.url("Applications/PyCharm.app/Contents/Resources/product-info.json"))
        let aider = try h.file("tools/bin/aider")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: aider.path)
        let after = try await scan()
        #expect(after.cli == after.app)
        #expect(after.cli.isDisjoint(with: ["leftover.com.anthropic.claudefordesktop", "leftover.cli.aider",
                                            "jetbrains.old.PyCharm2026.3"]), "\(after.cli.sorted())")
        #expect(after.cli.contains("jetbrains.current.PyCharm2026.3"), "\(after.cli.sorted())")
    }

    private func writeApp(_ h: TempHome, _ name: String, id: String) throws {
        let plist = try h.file("Applications/\(name).app/Contents/Info.plist")
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": name], format: .xml, options: 0)
            .write(to: plist)
        try h.dir("Applications/\(name).app/Contents/Resources")
    }

    /// DEEPCLEAN_HOME 设置了但是空的（`DEEPCLEAN_HOME=$拼错的变量 macslim`）：以前当成没设置，命令行去扫真的 Mac，
    /// 应用用真的家目录和废纸篓。设置了就是测试家目录：空的是错，命令行报错退出，应用不启动。
    @Test func emptyTestHomeIsAnErrorNotTheRealHome() throws {
        let environment = ["DEEPCLEAN_HOME": ""]
        // 先确认认成了测试家目录（出错），才去调 make()：认错了的话 make() 会用真的家目录
        guard case .failure(.emptyTestHome) = AppEnvironment.testHome(processEnvironment: environment) else {
            Issue.record("an empty DEEPCLEAN_HOME is not treated as a test home"); return
        }
        #expect(throws: CommandLineTool.SetupError.emptyTestHome) {
            try CommandLineTool.scanSetup(processEnvironment: environment, runningApps: FakeRunningApps())
        }
        #expect(throws: CommandLineTool.SetupError.emptyTestHome) { try AppEnvironment.make(processEnvironment: environment) }
        let missing = ["DEEPCLEAN_HOME": "/nonexistent-\(UUID().uuidString)"]
        guard case .failure(.missingTestHome) = AppEnvironment.testHome(processEnvironment: missing) else {
            Issue.record("a missing DEEPCLEAN_HOME is not an error"); return
        }
        #expect(throws: CommandLineTool.SetupError.self) { try AppEnvironment.make(processEnvironment: missing) }
        #expect(!CommandLineTool.message(for: .emptyTestHome).isEmpty)
    }

    @Test func nonexistentTestHomeIsAnError() {
        #expect(throws: CommandLineTool.SetupError.self) {
            _ = try CommandLineTool.scanSetup(processEnvironment: ["DEEPCLEAN_HOME": "/nonexistent-\(UUID().uuidString)"],
                                              runningApps: FakeRunningApps())
        }
    }

    /// PATH 里的文件夹以前只要以家目录开头就算在家目录里："<家目录>/../外面" 跑到了外面，
    /// 装在测试家目录外面的命令会让残留不列出来。先按内核的方式解析再比。
    @Test func pathEntryThatEscapesTheHomeIsIgnored() async throws {
        let base = try TempHome()
        let home = try base.dir("home")
        try base.file("outside/codex", bytes: 10)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.url("outside/codex").path)
        try base.file("home/.codex/sessions/s.jsonl", bytes: 6_000_000)
        try base.dir("home/Library/Safari")
        let env = ScanEnvironment(home: home, applicationsDirs: [home.appending(path: "Applications")], installedApps: [],
                                  hasFullDiskAccess: true, commandRunner: FakeCommandRunner(), now: Date(),
                                  runningBundleIDs: [], lastUsed: { _ in nil })
        func offersCodex(_ path: String) async -> Bool {
            let result = await Scanner.fixture(home: home, searchPath: path)
                .scan(env: env, basePolicy: ProtectionPolicy(home: home, applicationsDirs: env.applicationsDirs))
            return result.items.contains { $0.paths.contains { $0.lastPathComponent == ".codex" } }
        }
        try #require(await offersCodex(""), "control: with no PATH the .codex leftover is listed")
        #expect(await offersCodex(home.path + "/../outside"), "a PATH entry outside the home counted as installed")
        #expect(await offersCodex(otherSpelling(of: home.path) + "/../outside"))
        try base.file("home/bin2/codex", bytes: 10)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.url("home/bin2/codex").path)
        #expect(!(await offersCodex(otherSpelling(of: home.path) + "/bin2")), "a PATH entry inside the home still counts")
    }

    /// 装着的应用只看 <家目录>/Applications；家目录外面的 PATH 不看。
    @Test func fixtureSeesOnlyItsOwnAppsAndCommands() throws {
        let h = try TempHome()
        try writeApp(h, "Foo", id: "com.example.foo")
        let (env, scanner) = try CommandLineTool.scanSetup(processEnvironment: ["DEEPCLEAN_HOME": h.root.path, "PATH": "/usr/bin:/bin"],
                                                           runningApps: FakeRunningApps(ids: ["com.example.running"]))
        #expect(env.installedApps.map(\.bundleID) == ["com.example.foo"])
        #expect(env.runningBundleIDs == ["com.example.running"])
        #expect(!scanner.providerIDs.contains("devToolCommands") && !scanner.providerIDs.contains("simulators"))
    }

    /// DEEPCLEAN_HOME 指向真实的家目录、它上面的文件夹（/、/Users）或者它的资源库：测试用的规则（装着的应用只看
    /// <家目录>/Applications）会跑在真实数据上，东西移进真的 ~/.Trash。和别的错一样报错，不启动、不扫描。
    @Test func testHomeRefusesTheRealHomeAndRoot() throws {
        let real = FileManager.default.homeDirectoryForCurrentUser.path
        for value in [real, real + "/", "/", "/Users", real + "/Library", real + "/Library/../"] {
            let result = AppEnvironment.testHome(processEnvironment: ["DEEPCLEAN_HOME": value])
            guard case .failure(.realHomeAsTestHome(value))? = result else {
                Issue.record("DEEPCLEAN_HOME=\(value) accepted as a fixture home: \(String(describing: result))")
                continue
            }
            #expect(throws: CommandLineTool.SetupError.realHomeAsTestHome(value)) {
                try CommandLineTool.scanSetup(processEnvironment: ["DEEPCLEAN_HOME": value], runningApps: FakeRunningApps())
            }
        }
        #expect(CommandLineTool.message(for: .realHomeAsTestHome("/x")).contains("/x"))
        // 家目录里面的文件夹（演示家目录）照样可以
        let h = try TempHome()
        let inside = AppEnvironment.testHome(processEnvironment: ["DEEPCLEAN_HOME": h.root.path], realHomes: [h.url("..")])
        guard case .success? = inside else { Issue.record("a folder below the home was refused"); return }
    }

    /// 真实的家目录、它上面的几层和它的资源库的别的写法也不行：符号链接、末尾的 / 和 .、..、大小写，
    /// 经过 firmlink 的 /System/Volumes/Data/…（数据卷的根自己的 inode 和 / 不一样）、/Volumes/Macintosh HD。
    /// 只调 AppEnvironment.testHome（只 stat），什么都不扫。
    @Test func testHomeRefusesOtherSpellingsOfTheRealHome() throws {
        let real = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        let h = try TempHome()
        let link = h.url("homelink")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: real)
        defer { unlink(link.path) }
        let values = [
            link.path, link.path + "/", real + "/./", real + "/Library/..", real + "/Library/./", real + "/Library/../Library",
            "/System/Volumes/Data" + real, "/System/Volumes/Data" + real + "/Library",
            "/System/Volumes/Data/Users", "/System/Volumes/Data", "/System/Volumes", "/System",
            real.uppercased(), "/Volumes/Macintosh HD",
        ]
        var accepted: [String] = []
        for value in values {
            guard FileManager.default.fileExists(atPath: value) else { continue }
            if case .success? = AppEnvironment.testHome(processEnvironment: ["DEEPCLEAN_HOME": value]) { accepted.append(value) }
        }
        #expect(accepted.isEmpty, "accepted as a fixture home: \(accepted)")
    }

    /// 去掉 /System/Volumes/Data 前缀再比只是认出同一个地方：经过数据卷写的测试家目录照样可以，
    /// 经过数据卷写的家目录（和它上面的一层）照样不行。家目录是假的，不碰真的。
    @Test func dataVolumeSpellingIsComparedWithoutThePrefix() throws {
        let h = try TempHome()
        let fakeHome = try h.dir("home")
        try h.dir("home/fixture")
        // 数据卷上的真实写法（/var 是系统卷上的符号链接，数据卷上是 /private/var）
        let resolved = try #require(realpath(h.root.path, nil))
        defer { free(resolved) }
        let root = String(cString: resolved)
        let data = "/System/Volumes/Data"
        try #require(FileManager.default.fileExists(atPath: data + root))
        guard case .success? = AppEnvironment.testHome(processEnvironment: ["DEEPCLEAN_HOME": data + root + "/home/fixture"],
                                                       realHomes: [fakeHome]) else {
            Issue.record("a fixture below the home spelled through the data volume was refused"); return
        }
        for value in [data + root + "/home", data + root + "/home/", data + root] {
            guard case .failure(.realHomeAsTestHome)? = AppEnvironment.testHome(processEnvironment: ["DEEPCLEAN_HOME": value],
                                                                               realHomes: [fakeHome]) else {
                Issue.record("\(value) accepted"); continue
            }
        }
    }
}
