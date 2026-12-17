import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct JetBrainsProviderTests {
    let caches = "Library/Caches/JetBrains"
    let logs = "Library/Logs/JetBrains"
    let support = "Library/Application Support/JetBrains"

    /// CLion 已经卸载（系统也不知道它）：它的所有版本都是残留，设置也不再保护。
    @Test func uninstalledProductIsAllLeftovers() async throws {
        let h = try TempHome()
        try h.file("\(support)/CLion2026.3/options/x")
        try h.file("\(caches)/CLion2026.3/caches/x")
        let out = try await JetBrainsProvider(isRegistered: { _ in false }).items(in: testEnvironment(h))
        #expect(out.items.map(\.ruleID) == ["jetbrains.old.CLion2026.3"])
        #expect(out.items.first?.consequence.contains("卸载") == true)
        #expect(out.items.first?.paths.count == 2)
        #expect(out.softPaths.isEmpty)
    }

    @Test func oldVersionsSafeAcrossAllRoots() async throws {
        let h = try TempHome()
        try h.dir("\(support)/PyCharm2025.2")
        for root in [caches, logs, support] { try h.dir("\(root)/PyCharm2026.2") }
        try h.file("\(caches)/PyCharm2026.3/caches/x")
        try h.dir("\(support)/PyCharm2026.3")
        try h.dir("\(support)/Daemon")
        try h.file("\(caches)/JetBrainsClient263.7307.206/caches/x")

        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h))
        let byID = Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
        #expect(Set(byID.keys) == ["jetbrains.old.PyCharm2025.2", "jetbrains.old.PyCharm2026.2",
                                   "jetbrains.current.PyCharm2026.3"])

        let older = try #require(byID["jetbrains.old.PyCharm2025.2"])
        #expect(older.paths.count == 1)
        let old = try #require(byID["jetbrains.old.PyCharm2026.2"])
        #expect(old.paths.count == 3)
        #expect(old.safety == .safe)
        #expect(old.category == .developer)
        #expect(old.ownerBundleIDs.isEmpty)
        #expect(old.title == "PyCharm 2026.2 旧版本数据")

        let current = try #require(byID["jetbrains.current.PyCharm2026.3"])
        #expect(current.safety == .review)
        #expect(paths(current.paths) == [h.url("\(caches)/PyCharm2026.3/caches").path])
        #expect(current.ownerBundleIDs == ["com.jetbrains.pycharm"])
        #expect(current.title == "PyCharm 2026.3 当前缓存")
        #expect(paths(out.softPaths) == [h.url("\(support)/PyCharm2026.3").path])
    }

    /// 旧版本、已卸载的 IDE 的设置文件夹里有用户自己写的草稿（scratches）和数据库控制台（consoles）：
    /// 和应用卸载页一样不预勾，单独列一项让用户自己决定；设置的其余部分照旧建议清。
    @Test func scratchesAndConsolesOfOldVersionsAreNotPreTicked() async throws {
        let h = try TempHome()
        let scratch = try h.file("\(support)/PyCharm2025.2/scratches/scratch.py")
        let console = try h.file("\(support)/CLion2026.1/consoles/db/1f2e/console.sql")
        try h.file("\(support)/PyCharm2025.2/options/x.xml")
        try h.file("\(caches)/PyCharm2025.2/caches/x", bytes: 50_000)
        try h.file("\(support)/PyCharm2026.3/scratches/new.py")
        try h.file("\(caches)/PyCharm2026.3/caches/x", bytes: 50_000)
        let out = try await JetBrainsProvider(isRegistered: { $0 == "com.jetbrains.pycharm" }).items(in: testEnvironment(h))
        let byID = Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
        #expect(!tickedPaths(out.items).contains { isInside(scratch, $0) || isInside(console, $0) },
                "\(out.items.map { ($0.ruleID, $0.safety, paths($0.paths)) })")
        let old = try #require(byID["jetbrains.old.PyCharm2025.2"])
        #expect(Set(paths(old.paths)) == [h.url("\(support)/PyCharm2025.2/options").path, h.url("\(caches)/PyCharm2025.2").path])
        let scratches = try #require(byID["jetbrains.scratches.PyCharm2025.2"])
        #expect(scratches.safety == .review)
        #expect(paths(scratches.paths) == [h.url("\(support)/PyCharm2025.2/scratches").path])
        let uninstalled = try #require(byID["jetbrains.scratches.CLion2026.1"])  // CLion 已经卸载
        #expect(uninstalled.safety == .review)
        #expect(paths(uninstalled.paths) == [h.url("\(support)/CLion2026.1/consoles").path])
        #expect(byID["jetbrains.old.CLion2026.1"] == nil)  // 设置文件夹里只有控制台
        // 正在用的版本的设置（草稿也在里面）照旧受保护，不列
        #expect(!out.items.contains { $0.paths.contains { isInside(h.url("\(support)/PyCharm2026.3/scratches"), $0) } })
    }

    /// JetBrains 把 IntelliJ IDEA 社区版（IdeaIC）并进了统一的 IntelliJ IDEA：装着 IntelliJ IDEA、社区版不在了的话，
    /// IdeaIC 的文件夹是 IntelliJ IDEA 的旧版本（不是"已经卸载了"），草稿和控制台一样不预勾。
    @Test func ideaCommunityDataIsAnOlderIntelliJIdea() async throws {
        let h = try TempHome()
        let scratch = try h.file("\(support)/IdeaIC2024.3/scratches/scratch.kts")
        let console = try h.file("\(support)/IdeaIC2024.3/consoles/db/1f2e/console.sql")
        try h.file("\(caches)/IdeaIC2024.3/caches/x", bytes: 50_000)
        try h.file("\(support)/IntelliJIdea2025.3/options/x.xml")
        try h.file("\(caches)/IntelliJIdea2025.3/caches/x", bytes: 50_000)
        let out = try await JetBrainsProvider(isRegistered: { $0 == "com.jetbrains.intellij" })
            .items(in: testEnvironment(h))
        #expect(!tickedPaths(out.items).contains { isInside(scratch, $0) || isInside(console, $0) },
                "\(out.items.map { ($0.ruleID, $0.safety, paths($0.paths)) })")
        let old = try #require(out.items.first { $0.ruleID == "jetbrains.old.IdeaIC2024.3" })
        #expect(!old.consequence.contains("卸载"), "\(old.consequence)")
        #expect(out.items.contains { $0.ruleID == "jetbrains.current.IntelliJIdea2025.3" })

        // 社区版还装着：两个都在用，IdeaIC 照旧按自己的版本算
        let both = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h))
        #expect(Set(both.items.map(\.ruleID)) == ["jetbrains.current.IdeaIC2024.3", "jetbrains.current.IntelliJIdea2025.3"])
    }

    /// GUI QA：清掉"PyCharm 当前缓存"再从清理记录里恢复，缓存文件夹自己的修改时间变成了现在（Spotlight 对没建索引的
    /// 文件夹就拿它当"最后使用时间"）。这不是在用 PyCharm：只看文件的修改时间和应用的最后使用时间，不看文件夹的。
    @Test func restoringTheCacheDoesNotMakeTheIDELookInUse() async throws {
        let h = try TempHome()
        let cache = h.url("\(caches)/PyCharm2026.3")
        try h.file("\(caches)/PyCharm2026.3/data_000", bytes: 50_000)
        try h.file("\(caches)/PyCharm2026.3/caches/x", bytes: 50_000)
        try h.file("\(caches)/PyCharm2026.3/LocalHistory/changes.storageData")
        try backdateFilesOnly(cache, to: Date() - 40 * 86_400, touching: [h.url("\(caches)/PyCharm2026.3/caches")])
        let out = try await JetBrainsProvider(isRegistered: { _ in true })
            .items(in: testEnvironment(h, lastUsed: spotlightLikeLastUsed))
        let current = try #require(out.items.first { $0.ruleID == "jetbrains.current.PyCharm2026.3" })
        #expect(current.safety == .safe, "\(current.consequence)")
        #expect(current.consequence.contains("40 天"), "\(current.consequence)")
    }

    @Test func versionOrderingIsNumeric() async throws {
        let h = try TempHome()
        try h.file("\(caches)/CLion2026.9/caches/x")
        try h.file("\(caches)/CLion2026.10/caches/x")
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h))
        #expect(Set(out.items.map(\.ruleID)) == ["jetbrains.old.CLion2026.9", "jetbrains.current.CLion2026.10"])
    }

    @Test func missingRootsYieldNothing() async throws {
        let h = try TempHome()
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h))
        #expect(out.items.isEmpty)
        #expect(out.softPaths.isEmpty)
    }

    /// IntelliJ IDEA 系统认得（装在扫不到的地方，比如老版本 Toolbox 装的），社区版卸载了。没有 product-info 说哪个版本在用，
    /// 只能猜最新的：IdeaIC2025.1 比 IntelliJIdea2024.3 新，也不能被当成 IntelliJ IDEA 正在用的版本，
    /// 让真正在用的 IntelliJIdea2024.3 的缓存和设置被当成"旧版本"勾上。IdeaIC 只会是更旧的 IntelliJ IDEA。
    @Test func mergedCommunityDataDoesNotMakeTheInstalledUltimateOld() async throws {
        let h = try TempHome()
        for v in ["IntelliJIdea2024.3", "IdeaIC2025.1"] {
            try h.file("\(caches)/\(v)/caches/x", bytes: 1_000)
            try h.file("\(support)/\(v)/options/ide.general.xml", bytes: 1_000)
        }
        let out = try await JetBrainsProvider(isRegistered: { $0 == "com.jetbrains.intellij" }).items(in: testEnvironment(h))
        #expect(!tickedPaths(out.items).contains { $0.path.contains("IntelliJIdea2024.3") },
                "\(out.items.map { ($0.ruleID, $0.safety, paths($0.paths)) })")
        #expect(out.items.contains { $0.ruleID == "jetbrains.current.IntelliJIdea2024.3" })
        #expect(paths(out.softPaths) == [h.url("\(support)/IntelliJIdea2024.3").path])
        // 比它新的社区版文件夹按社区版自己算：社区版已经卸载了
        let community = try #require(out.items.first { $0.ruleID == "jetbrains.old.IdeaIC2025.1" })
        #expect(community.consequence.contains("卸载"), "\(community.consequence)")
    }

    /// 旧版本的草稿单独列出来、不勾。
    @Test func oldScratchesAreUnticked() async throws {
        let h = try TempHome()
        try h.file("\(support)/PyCharm2024.1/scratches/s.py", bytes: 100)
        try h.file("\(support)/PyCharm2024.1/options/x", bytes: 100)
        try h.file("\(caches)/PyCharm2025.1/caches/x", bytes: 100)
        try h.file("\(support)/PyCharm2025.1/options/x", bytes: 100)
        let out = try await JetBrainsProvider(isRegistered: { $0 == "com.jetbrains.pycharm" }).items(in: testEnvironment(h))
        #expect(!tickedPaths(out.items).contains { $0.path.contains("scratches") })
        #expect(out.items.contains { $0.ruleID == "jetbrains.scratches.PyCharm2024.1" && $0.safety == .review })
    }
}

/// QA #2：Local History（代码的修改记录，没有别的备份）和 workspace 在缓存目录里，但哪一项都不能带上它们。
@Suite struct JetBrainsLocalHistoryTests {
    let caches = "Library/Caches/JetBrains"

    /// 和 Scanner.live 一样：JetBrains 先认领，按文件夹兜底的缓存规则在后。
    private func scan(_ h: TempHome, apps: [InstalledApp] = []) async -> ScanResult {
        await Scanner(providers: [JetBrainsProvider(isRegistered: { _ in true }), LibraryCachesProvider()])
            .scan(env: testEnvironment(h, apps: apps), basePolicy: testPolicy(h))
    }

    /// QA #2：清过一次后当前版本的缓存目录只剩 Local History 和 workspace，不能被"系统和其他程序的缓存"整个拿走。
    @Test func localHistoryOfCurrentVersionIsNeverSweptIntoOtherCaches() async throws {
        let h = try TempHome()
        try h.file("Applications/PyCharm.app/Contents/Resources/product-info.json")
        try Data(#"{"dataDirectoryName":"PyCharm2026.3"}"#.utf8)
            .write(to: h.url("Applications/PyCharm.app/Contents/Resources/product-info.json"))
        let pycharm = InstalledApp(url: h.url("Applications/PyCharm.app"), bundleID: "com.jetbrains.pycharm", name: "PyCharm")
        let history = try h.file("\(caches)/PyCharm2026.3/LocalHistory/changes.storageData", bytes: 50_000)
        let workspace = try h.file("\(caches)/PyCharm2026.3/workspace/2abc.xml")
        try h.file("Library/Application Support/JetBrains/PyCharm2026.3/options/ide.general.xml")
        let result = await scan(h, apps: [pycharm])
        for kept in [history, workspace] {
            let offenders = result.items.filter { $0.paths.contains { kept.path.hasPrefix($0.path + "/") } }
            #expect(offenders.isEmpty, "\(kept.lastPathComponent) would be trashed by: \(offenders.map(\.ruleID))")
        }
    }

    /// 旧版本、已卸载的 IDE 也一样：缓存、日志、设置照清，Local History 和 workspace 留着。
    @Test func localHistoryOfOldVersionsIsKept() async throws {
        let h = try TempHome()
        let history = try h.file("\(caches)/PyCharm2025.2/LocalHistory/changes.storageData", bytes: 50_000)
        try h.file("\(caches)/PyCharm2025.2/workspace/2abc.xml")
        try h.file("\(caches)/PyCharm2025.2/caches/x", bytes: 50_000)
        try h.file("\(caches)/PyCharm2026.3/caches/x")
        try h.file("Library/Logs/JetBrains/PyCharm2025.2/idea.log")
        let result = await scan(h)
        let old = try #require(result.items.first { $0.ruleID == "jetbrains.old.PyCharm2025.2" })
        #expect(old.paths.map { String($0.path.dropFirst(h.url("Library").path.count + 1)) }.sorted()
                == ["Caches/JetBrains/PyCharm2025.2/caches", "Logs/JetBrains/PyCharm2025.2"])
        #expect(!result.items.contains { $0.paths.contains { history.path.hasPrefix($0.path + "/") } })
    }

    /// JetBrains、Google 和老的平铺结构：所有会碰缓存的 provider 一起扫，哪一项（勾不勾都算）都不带 Local History。
    @Test func localHistoryIsNeverOfferedByAnyProvider() async throws {
        let h = try TempHome()
        let histories = try [
            h.file("Library/Caches/JetBrains/PyCharm2026.3/LocalHistory/changes.storageData", bytes: 50_000),
            h.file("Library/Caches/JetBrains/PyCharm2025.1/LocalHistory/changes.storageData", bytes: 50_000),
            h.file("Library/Caches/JetBrains/WebStorm2024.2/LocalHistory/changes.storageData", bytes: 50_000),
            h.file("Library/Caches/Google/AndroidStudio2025.1/LocalHistory/changes.storageData", bytes: 50_000),
            h.file("Library/Caches/IdeaIC2019.3/LocalHistory/changes.storageData", bytes: 50_000),
        ]
        for ide in ["JetBrains/PyCharm2026.3", "JetBrains/PyCharm2025.1", "JetBrains/WebStorm2024.2",
                    "Google/AndroidStudio2025.1", "IdeaIC2019.3"] {
            try h.file("Library/Caches/\(ide)/caches/x", bytes: 50_000)
        }
        try h.file("Library/Logs/JetBrains/PyCharm2025.1/idea.log")
        try h.file("Library/Application Support/JetBrains/PyCharm2025.1/options/x.xml")
        let scanner = Scanner(providers: [JetBrainsProvider(isRegistered: { _ in false }),
                                          StaticRuleProvider(rules: BuiltInRules.all), LibraryCachesProvider(),
                                          AppDataCachesProvider(minimumBytes: 0)])
        let result = await scanner.scan(env: testEnvironment(h, fda: true), basePolicy: testPolicy(h))
        let all = result.items.flatMap(\.paths)
        for history in histories {
            #expect(!all.contains { isInside(history, $0) }, "\(history.path) offered")
        }
    }
}

/// 审查 I5：当前版本看装着的 IDE，不看文件夹名字。
@Suite struct JetBrainsInstalledVersionTests {
    let caches = "Library/Caches/JetBrains"
    let logs = "Library/Logs/JetBrains"
    let support = "Library/Application Support/JetBrains"

    private func ide(_ h: TempHome, _ name: String, bundleID: String, dataDir: String) throws -> InstalledApp {
        let info = try h.dir("Applications/\(name).app/Contents/Resources").appending(path: "product-info.json")
        try Data(#"{"dataDirectoryName":"\#(dataDir)"}"#.utf8).write(to: info)
        return InstalledApp(url: h.url("Applications/\(name).app"), bundleID: bundleID, name: name)
    }

    @Test func installedIDEDecidesCurrentVersion() async throws {
        let h = try TempHome()
        let pycharm = try ide(h, "PyCharm", bundleID: "com.jetbrains.pycharm", dataDir: "PyCharm2026.3")
        try h.file("\(caches)/PyCharm2026.3/caches/x")
        try h.dir("\(support)/PyCharm2026.3")
        try h.file("\(caches)/PyCharm2026.4/caches/x")
        try h.dir("\(support)/PyCharm2026.4")
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h, apps: [pycharm]))
        #expect(Set(out.items.map(\.ruleID)) == ["jetbrains.old.PyCharm2026.4", "jetbrains.current.PyCharm2026.3"])
        #expect(paths(out.softPaths) == [h.url("\(support)/PyCharm2026.3").path])
    }

    @Test func logsOnlyVersionIsNeverCurrent() async throws {
        let h = try TempHome()
        try h.file("\(caches)/PyCharm2026.3/caches/x")
        try h.dir("\(support)/PyCharm2026.3")
        try h.dir("\(logs)/PyCharm2026.4")
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h))
        #expect(Set(out.items.map(\.ruleID)) == ["jetbrains.old.PyCharm2026.4", "jetbrains.current.PyCharm2026.3"])
    }

    @Test func ownerComesFromInstalledApp() async throws {
        let h = try TempHome()
        let idea = try ide(h, "IntelliJ IDEA", bundleID: "com.jetbrains.intellij", dataDir: "IntelliJIdea2026.3")
        try h.file("\(caches)/IntelliJIdea2026.3/caches/x")
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h, apps: [idea]))
        #expect(out.items.first { $0.ruleID == "jetbrains.current.IntelliJIdea2026.3" }?.ownerBundleIDs == ["com.jetbrains.intellij"])
    }
}
