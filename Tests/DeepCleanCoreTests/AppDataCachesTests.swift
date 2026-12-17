import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct AppDataCachesTests {
    let support = "Library/Application Support"
    let lark = InstalledApp(url: URL(filePath: "/Applications/Lark.app"), bundleID: "com.electron.lark", name: "Feishu")
    let code = InstalledApp(url: URL(filePath: "/Applications/Visual Studio Code.app"), bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")
    let zed = InstalledApp(url: URL(filePath: "/Applications/Zed.app"), bundleID: "dev.zed.Zed", name: "Zed")

    private func scan(_ h: TempHome, apps: [InstalledApp], fda: Bool = false) async throws -> [String: CleanItem] {
        let out = try await AppDataCachesProvider(minimumBytes: 0).items(in: testEnvironment(h, apps: apps, fda: fda))
        return Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
    }

    private func names(_ item: CleanItem?, under h: TempHome, _ root: String) -> [String] {
        (item?.paths ?? []).map { String($0.path.dropFirst(h.url(root).path.count + 1)) }.sorted()
    }

    /// 应用自己文件夹里的网页、图形、脚本缓存：按应用合成一项，聊天记录、Cookie、设置不动。
    @Test func findsChromiumCachesInsideAppFolders() async throws {
        let h = try TempHome()
        let lk = "\(support)/LarkShell"
        try h.file("\(lk)/GraphiteDawnCache/x")
        try h.file("\(lk)/aha/users/u1/profile_explorer/Service Worker/CacheStorage/x")
        try h.file("\(lk)/aha/users/u1/profile_explorer/Service Worker/Database/x")
        try h.file("\(lk)/aha/users/u1/profile_explorer/Cookies")
        try h.file("\(lk)/aha/users/u1/profile_explorer/Cache/Cache_Data/x")
        try h.file("\(lk)/sdk_storage/u1/messages.db")
        try h.file("\(support)/Code/WebStorage/2/CacheStorage/x")
        try h.file("\(support)/Code/CachedData/abc/x")
        try h.file("\(support)/Code/User/workspaceStorage/x/state.vscdb")
        try h.file("\(support)/Code/Partitions/p/Code Cache/js/x")
        try h.file("\(support)/Zed/node/cache/x")  // 不是 Chromium 缓存名字：不认

        let items = try await scan(h, apps: [lark, code, zed])
        let feishu = try #require(items["appcache.LarkShell"])
        #expect(names(feishu, under: h, lk) == ["GraphiteDawnCache", "aha/users/u1/profile_explorer/Cache",
                                                 "aha/users/u1/profile_explorer/Service Worker/CacheStorage"])
        #expect(feishu.title == "飞书 · 应用内缓存")
        #expect(feishu.ownerBundleIDs == ["com.electron.lark"])
        #expect(feishu.safety == .safe)
        let vscode = try #require(items["appcache.Code"])
        #expect(names(vscode, under: h, "\(support)/Code") == ["CachedData", "Partitions/p/Code Cache", "WebStorage/2/CacheStorage"])
        #expect(vscode.ownerBundleIDs == ["com.microsoft.VSCode"])
        #expect(items["appcache.Zed"] == nil)
    }

    /// Chrome 已有自己的规则；找不到应用的（已经卸载了）缓存没用了，也建议清。
    @Test func skipsChromeAndOwnerlessFolders() async throws {
        let h = try TempHome()
        try h.file("\(support)/Google/Chrome/Default/Cache/x")
        try h.file("\(support)/Mystery/GPUCache/x")
        try h.file("\(support)/baidunetdisk/Cache/x")
        let netdisk = InstalledApp(url: URL(filePath: "/Applications/BaiduNetdisk_mac.app"),
                                   bundleID: "com.baidu.BaiduNetdisk-mac", name: "BaiduNetdisk_mac")
        let items = try await scan(h, apps: [netdisk])
        #expect(items.keys.filter { $0.contains("Google") }.isEmpty)
        let mystery = try #require(items["appcache.Mystery"])
        #expect(mystery.safety == .safe)
        #expect(mystery.consequence.contains("卸载"))
        #expect(mystery.ownerBundleIDs.isEmpty)
        #expect(items["appcache.baidunetdisk"]?.ownerBundleIDs == ["com.baidu.BaiduNetdisk-mac"])
    }

    /// 沙盒应用（App Store 版 Teams 等）把同样的缓存放在自己的容器里，主人就是容器名。
    @Test func findsCachesInsideAppContainers() async throws {
        let h = try TempHome()
        let teams = "Library/Containers/UBF8T346G9.com.microsoft.teams/Data/Library/Application Support/Microsoft/Teams"
        try h.file("\(teams)/Cache/x")
        try h.file("\(teams)/IndexedDB/x")
        let items = try await scan(h, apps: [], fda: true)
        let item = try #require(items["appcache.UBF8T346G9.com.microsoft.teams"])
        #expect(item.paths.map(\.lastPathComponent) == ["Cache"])
        #expect(item.ownerBundleIDs == ["com.microsoft.teams"])
        #expect(item.safety == .safe)
        #expect(try await scan(h, apps: [], fda: false)["appcache.UBF8T346G9.com.microsoft.teams"] == nil)
    }

    /// 飞书的 aha 文件夹受保护（里面有登录信息），但它里面的浏览器缓存可以删。
    @Test func cacheFoldersInsideProtectedAppDataCanBeTrashed() throws {
        let h = try TempHome()
        let policy = testPolicy(h)
        let profile = "\(support)/LarkShell/aha/users/u1/profile_explorer"
        #expect(policy.protection(of: h.url("\(profile)/Service Worker/CacheStorage")) == .none)
        #expect(policy.protection(of: h.url("\(profile)/Cache")) == .none)
        #expect(policy.protection(of: h.url("\(profile)/Cookies")) == .soft)
        #expect(policy.protection(of: h.url("\(profile)/Service Worker/Database")) == .soft)
        #expect(policy.protection(of: h.url("\(support)/LarkShell/aha")) == .soft)
    }
}

final class SetQuitter: AppQuitting, @unchecked Sendable {
    var running: Set<String>
    var quitCalls: [String] = []
    var relaunched: [String] = []
    init(running: Set<String>) { self.running = running }
    func isRunning(_ bundleID: String) -> Bool { running.contains(bundleID) }
    func quit(_ bundleID: String) async -> Bool {
        quitCalls.append(bundleID)
        running.remove(bundleID)
        return true
    }
    func relaunch(_ bundleID: String) { relaunched.append(bundleID) }
}

@Suite struct AppCacheCleanupTests {
    /// 一键清理：退出飞书、清掉、再打开；Claude 正在用，不退出也不清。
    @Test func quitsOwnersCleansAndReopensButNeverQuitsClaude() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/LarkShell/GPUCache/x", bytes: 10_000)
        try h.file("Library/Application Support/Claude/GPUCache/x", bytes: 10_000)
        let apps = [InstalledApp(url: URL(filePath: "/Applications/Lark.app"), bundleID: "com.electron.lark", name: "Feishu")]
        let items = try await AppDataCachesProvider(minimumBytes: 0).items(in: testEnvironment(h, apps: apps)).items
        #expect(items.count == 2)
        let quitter = SetQuitter(running: ["com.electron.lark", "com.anthropic.claudefordesktop"])
        let cleaner = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: HistoryStore(fileURL: h.url("h.jsonl")), runningApps: FakeRunningApps(),
                              commandRunner: FakeCommandRunner())
        let result = await AppCacheCleanup(quitter: quitter, cleaner: cleaner).run(items)
        #expect(result.freed >= 10_000)
        #expect(result.skipped == ["Claude · 应用内缓存"])
        #expect(quitter.quitCalls == ["com.electron.lark"])
        #expect(quitter.relaunched == ["com.electron.lark"])
        #expect(!FileSystem.lexists(h.url("Library/Application Support/LarkShell/GPUCache")))
        #expect(FileSystem.lexists(h.url("Library/Application Support/Claude/GPUCache")))
    }

    /// 清了一部分的项目不能说成"还开着"：应用没开，只是有一条路径没移走。
    @Test func partlyCleanedItemIsNotReportedAsStillOpen() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Slack/Cache/x", bytes: 10_000)
        try h.file("Library/Keychains/login.keychain-db", bytes: 100)
        let item = CleanItem(ruleID: "appcache.slack", title: "Slack · 应用内缓存", category: .apps, safety: .safe,
                             action: .trash, paths: [h.url("Library/Application Support/Slack/Cache"),
                                                     h.url("Library/Keychains/login.keychain-db")],
                             ownerBundleIDs: ["com.tinyspeck.slackmacgap"], consequence: "")
        let cleaner = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: HistoryStore(fileURL: h.url("h.jsonl")), runningApps: FakeRunningApps(),
                              commandRunner: FakeCommandRunner())
        let result = await AppCacheCleanup(quitter: SetQuitter(running: []), cleaner: cleaner).run([item])
        #expect(result.freed >= 10_000)
        #expect(result.skipped.isEmpty)
    }

    private func obsidianCache(_ h: TempHome) throws -> CleanItem {
        try h.file("Library/Application Support/obsidian/Cache/x", bytes: 10_000)
        return CleanItem(ruleID: "appcache.obsidian", title: "Obsidian · 应用内缓存", category: .apps, safety: .safe,
                         action: .trash, paths: [h.url("Library/Application Support/obsidian/Cache")],
                         ownerBundleIDs: ["md.obsidian"], consequence: "")
    }

    /// 确认之前就说清楚：哪些应用会先退出再打开，哪些还开着、这次跳过（Claude，或者测试家目录里退出不了的真实应用）。
    @Test func planSaysWhichAppsQuitAndWhichAreSkipped() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/LarkShell/GPUCache/x", bytes: 10_000)
        try h.file("Library/Application Support/Claude/GPUCache/x", bytes: 10_000)
        let apps = [InstalledApp(url: URL(filePath: "/Applications/Lark.app"), bundleID: "com.electron.lark", name: "Feishu")]
        let items = try await AppDataCachesProvider(minimumBytes: 0).items(in: testEnvironment(h, apps: apps)).items
        let running: Set<String> = ["com.electron.lark", "com.anthropic.claudefordesktop"]
        let cleaner = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: HistoryStore(fileURL: h.url("h.jsonl")), runningApps: FakeRunningApps(),
                              commandRunner: FakeCommandRunner())
        let plan = AppCacheCleanup(quitter: SetQuitter(running: running), cleaner: cleaner).plan(items, running: running)
        #expect(plan.quit.map(\.title) == ["飞书 · 应用内缓存"])
        #expect(plan.skip.map(\.title) == ["Claude · 应用内缓存"])

        // 测试家目录：退出器是假的，开着的真实应用退不掉，只能跳过
        let obsidian = try obsidianCache(h)
        let fake = AppCacheCleanup(quitter: NoAppQuitter(), cleaner: cleaner).plan([obsidian], running: ["md.obsidian"])
        #expect(fake.quit.isEmpty)
        #expect(fake.skip.map(\.title) == ["Obsidian · 应用内缓存"])
        #expect(AppCacheCleanup(quitter: NoAppQuitter(), cleaner: cleaner).plan([obsidian], running: [])
                == .init(quit: [], skip: [], clean: [obsidian]))
    }

    private func cleaner(_ h: TempHome, running: Set<String> = []) -> Cleaner {
        Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                history: HistoryStore(fileURL: h.url("h.jsonl")), runningApps: FakeRunningApps(ids: running),
                commandRunner: FakeCommandRunner())
    }

    /// 只剩开着的 Obsidian 的缓存：确认框里不能给一个"清理 0 KB"，要说剩下什么、为什么。
    @Test func planWithOnlyAnOpenAppLeftHasNothingToClean() async throws {
        let h = try TempHome()
        let obsidian = try obsidianCache(h)
        let cleanup = AppCacheCleanup(quitter: NoAppQuitter(), cleaner: cleaner(h))
        let plan = cleanup.plan([obsidian], running: ["md.obsidian"])
        #expect(plan.clean.isEmpty)
        #expect(plan.nothingToClean == "只剩 Obsidian 的缓存，它还开着。退出后再清")

        try h.file("Library/Application Support/Slack/Cache/x", bytes: 10_000)
        let slack = CleanItem(ruleID: "appcache.slack", title: "Slack · 应用内缓存", category: .apps, safety: .safe,
                              action: .trash, paths: [h.url("Library/Application Support/Slack/Cache")],
                              ownerBundleIDs: ["com.tinyspeck.slackmacgap"], consequence: "")
        let both = cleanup.plan([obsidian, slack], running: ["md.obsidian"])
        #expect(both.clean == [slack])
        #expect(both.nothingToClean == nil)
    }

    /// 缓存文件夹在确认之后、清理之前就没了：什么都没移走，不能算清了一项，也不能报"0 KB 已移到废纸篓"。
    @Test func foldersGoneAtCleanTimeAreNotReportedAsCleaned() async throws {
        let h = try TempHome()
        let obsidian = try obsidianCache(h)
        let quitter = SetQuitter(running: ["md.obsidian"])
        let cleanup = AppCacheCleanup(quitter: quitter, cleaner: cleaner(h))
        let plan = cleanup.plan([obsidian], running: ["md.obsidian"])
        #expect(plan.quit == [obsidian])
        try FileManager.default.removeItem(at: h.url("Library/Application Support/obsidian"))
        let result = await cleanup.run([obsidian])
        #expect(result.cleaned == 0)
        #expect(result.freed == 0)
        #expect(result.tone == .neutral)
        #expect(result.message == "没有需要清理的：这些缓存已经不在了")
        // 没有东西要清，就不用退出它
        #expect(quitter.quitCalls.isEmpty)
        #expect(try await HistoryStore(fileURL: h.url("h.jsonl")).all().isEmpty)
        // 文件夹已经不在了，确认前再看一次也是什么都不能清
        #expect(cleanup.plan([obsidian], running: []).nothingToClean == "没有需要清理的：这些缓存已经不在了")
    }

    /// 确认框说"Obsidian 还开着，这次跳过 / 清理 VS Code 的"，确认之前 VS Code 的缓存在别处被删了：
    /// 要清的本来就不在了，不能怪到早就说了要跳过的 Obsidian 头上。
    @Test func expectedCachesGoneIsNotBlamedOnTheSkippedApp() async throws {
        let h = try TempHome()
        let obsidian = try obsidianCache(h)
        try h.file("Library/Application Support/Code/Cache/x", bytes: 10_000)
        let vscode = CleanItem(ruleID: "appcache.vscode", title: "VS Code · 应用内缓存", category: .apps, safety: .safe,
                               action: .trash, paths: [h.url("Library/Application Support/Code/Cache")],
                               ownerBundleIDs: ["com.microsoft.VSCode"], consequence: "")
        let cleanup = AppCacheCleanup(quitter: NoAppQuitter(), cleaner: cleaner(h, running: ["md.obsidian"]))
        let plan = cleanup.plan([vscode, obsidian], running: ["md.obsidian"])
        #expect(plan.clean == [vscode])
        #expect(plan.skip == [obsidian])

        try FileManager.default.removeItem(at: h.url("Library/Application Support/Code"))
        let result = await cleanup.run([vscode, obsidian])
        #expect(result.cleaned == 0)
        #expect(result.gone == ["VS Code · 应用内缓存"])
        #expect(result.skipped == ["Obsidian · 应用内缓存"])
        #expect(result.tone == .neutral)
        #expect(result.message == "没有需要清理的：这些缓存已经不在了（Obsidian 还开着，没动）")
        #expect(FileSystem.lexists(obsidian.paths[0]))
    }

    @Test func resultToneSaysWhetherAnythingWasCleaned() async throws {
        let h = try TempHome()
        let obsidian = try obsidianCache(h)
        let open = await AppCacheCleanup(quitter: NoAppQuitter(), cleaner: cleaner(h, running: ["md.obsidian"])).run([obsidian])
        #expect(open.tone == .warning)
        let done = await AppCacheCleanup(quitter: NoAppQuitter(), cleaner: cleaner(h)).run([obsidian])
        #expect(done.cleaned == 1)
        #expect(done.tone == .success)
    }

    /// 应用还开着、一项都没清：不能说"0 KB 已移到废纸篓"，要说没有清理、为什么。
    @Test func nothingCleanedBecauseTheAppIsOpenIsNotASuccess() async throws {
        let h = try TempHome()
        let obsidian = try obsidianCache(h)
        let cleaner = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: HistoryStore(fileURL: h.url("h.jsonl")),
                              runningApps: FakeRunningApps(ids: ["md.obsidian"]), commandRunner: FakeCommandRunner())
        let result = await AppCacheCleanup(quitter: NoAppQuitter(), cleaner: cleaner).run([obsidian])
        #expect(result.cleaned == 0)
        #expect(result.skipped == ["Obsidian · 应用内缓存"])
        #expect(result.message == "没有清理：Obsidian 还开着，退出后再试")
        #expect(FileSystem.lexists(obsidian.paths[0]))
    }

    @Test func partlySkippedCleanSaysWhatWasLeft() async throws {
        let h = try TempHome()
        let obsidian = try obsidianCache(h)
        try h.file("Library/Application Support/Slack/Cache/x", bytes: 10_000)
        let slack = CleanItem(ruleID: "appcache.slack", title: "Slack · 应用内缓存", category: .apps, safety: .safe,
                              action: .trash, paths: [h.url("Library/Application Support/Slack/Cache")],
                              ownerBundleIDs: ["com.tinyspeck.slackmacgap"], consequence: "")
        let cleaner = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: HistoryStore(fileURL: h.url("h.jsonl")),
                              runningApps: FakeRunningApps(ids: ["md.obsidian"]), commandRunner: FakeCommandRunner())
        let result = await AppCacheCleanup(quitter: NoAppQuitter(), cleaner: cleaner).run([obsidian, slack])
        #expect(result.cleaned == 1)
        #expect(result.message.hasPrefix("应用内缓存 \(formatBytes(result.freed)) 已移到废纸篓"))
        #expect(result.message.hasSuffix("（没清：Obsidian 还开着，退出后再试）"))
    }

    /// 缓存文件夹还在、但是空的（在别处清过了，0 字节）：没什么可清，不为它退出、重开应用。
    @Test func emptyCacheFoldersDoNotQuitTheApp() async throws {
        let h = try TempHome()
        let cache = try h.dir("Library/Application Support/obsidian/Cache")
        try h.dir("Library/Application Support/obsidian/Cache/Cache_Data")
        let quitter = SetQuitter(running: ["md.obsidian"])
        let cleanup = AppCacheCleanup(quitter: quitter, cleaner: cleaner(h))
        let obsidian = item("appcache.obsidian", [cache], owners: ["md.obsidian"])
        let plan = cleanup.plan([obsidian], running: ["md.obsidian"])
        #expect(plan.quit.isEmpty, "quits Obsidian to clean an empty folder")
        #expect(plan.nothingToClean != nil)
        let result = await cleanup.run([obsidian])
        #expect(quitter.quitCalls.isEmpty)
        #expect(result.tone == .neutral)
    }

    /// 只有占了磁盘块的才算有东西要清：0 字节的文件、符号链接不算，一个真的字节就算。
    @Test func onlyAllocatedBytesMakeACacheWorthQuittingFor() async throws {
        let h = try TempHome()
        let cache = try h.dir("Library/Application Support/obsidian/Cache")
        try h.file("Library/Application Support/obsidian/Cache/zero", bytes: 0)
        try h.symlink("Library/Application Support/obsidian/Cache/link", to: h.url("elsewhere"))
        let cleanup = AppCacheCleanup(quitter: SetQuitter(running: ["md.obsidian"]), cleaner: cleaner(h))
        let obsidian = item("appcache.obsidian", [cache], owners: ["md.obsidian"])
        #expect(cleanup.plan([obsidian], running: ["md.obsidian"]).quit.isEmpty)
        try h.file("Library/Application Support/obsidian/Cache/real", bytes: 1)
        #expect(cleanup.plan([obsidian], running: ["md.obsidian"]).quit.map(\.ruleID) == ["appcache.obsidian"])
    }
}
