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
        // 装着的 PyCharm 用 PyCharm2026.3（不知道装的是哪个版本时旧版本不预勾，见 oldVersionsAreNotPreTickedWhenTheInstalledVersionIsUnknown）
        try Data(#"{"dataDirectoryName":"PyCharm2026.3"}"#.utf8)
            .write(to: try h.file("Applications/PyCharm.app/Contents/Resources/product-info.json", bytes: 0))
        let pycharm = InstalledApp(url: h.url("Applications/PyCharm.app"), bundleID: "com.jetbrains.pycharm", name: "PyCharm")

        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h, apps: [pycharm]))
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
        // 比它新的社区版文件夹按社区版自己算：社区版已经卸载了。可不知道装着的 IntelliJ IDEA 是哪个版本，
        // 它可能还要从这里导入设置：不预勾
        let community = try #require(out.items.first { $0.ruleID == "jetbrains.old.IdeaIC2025.1" })
        #expect(community.consequence.contains("卸载"), "\(community.consequence)")
        #expect(community.safety == .review)
    }

    /// 系统认得 PyCharm，却找不到装在哪儿（读不到它用哪个数据目录）：正在用的版本是猜的，旧版本照样列出来，但不替用户勾。
    @Test func oldVersionsAreNotPreTickedWhenTheInstalledVersionIsUnknown() async throws {
        let h = try TempHome()
        for v in ["PyCharm2025.1", "PyCharm2025.3"] {
            try h.file("\(caches)/\(v)/caches/x", bytes: 1_000)
            try h.file("\(support)/\(v)/options/x.xml", bytes: 100)
        }
        let out = try await JetBrainsProvider(isRegistered: { $0 == "com.jetbrains.pycharm" }).items(in: testEnvironment(h))
        let old = try #require(out.items.first { $0.ruleID == "jetbrains.old.PyCharm2025.1" })
        #expect(old.safety == .review, "\(old.consequence)")
        #expect(tickedPaths(out.items).isEmpty, "\(out.items.map { ($0.ruleID, $0.safety) })")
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

    /// 统一的 IntelliJ IDEA 刚装好、还没打开过（IntelliJIdea2025.3 文件夹还没有）：第一次打开时会导入社区版的设置
    /// （IdeaIC2025.2），这时社区版的设置不能预勾，也不能说"已经卸载了"。
    @Test func communitySettingsAreNotPreTickedBeforeTheUnifiedIdeaFirstRuns() async throws {
        let h = try TempHome()
        let idea = try ide(h, "IntelliJ IDEA", bundleID: "com.jetbrains.intellij", dataDir: "IntelliJIdea2025.3")
        try h.file("\(caches)/IdeaIC2025.2/caches/x", bytes: 10_000)
        try h.file("\(support)/IdeaIC2025.2/options/ide.general.xml", bytes: 1000)
        let out = try await JetBrainsProvider(isRegistered: { _ in false }).items(in: testEnvironment(h, apps: [idea]))
        let settings = h.url("\(support)/IdeaIC2025.2")
        #expect(!tickedPaths(out.items).contains(settings), "\(out.items.map { ($0.ruleID, $0.consequence) })")
        let old = try #require(out.items.first { $0.paths.contains(settings) })
        #expect(!old.consequence.contains("卸载"), "\(old.consequence)")

        // 打开过以后（有了自己的设置文件夹）社区版的设置就是旧版本，照常预勾
        try h.file("\(support)/IntelliJIdea2025.3/options/ide.general.xml", bytes: 1000)
        let later = try await JetBrainsProvider(isRegistered: { _ in false }).items(in: testEnvironment(h, apps: [idea]))
        #expect(tickedPaths(later.items).contains(settings), "\(later.items.map { ($0.ruleID, $0.safety) })")
    }

    /// 每个产品各算各的：装着的 PyCharm 不会让 GoLand 最新的文件夹变成"旧版本"；比正在用的 IntelliJ IDEA 新的 IdeaIC
    /// 不并进去，按 IdeaIC 自己算。
    @Test func familiesAreJudgedSeparately() async throws {
        let h = try TempHome()
        let idea = try ide(h, "IntelliJ IDEA", bundleID: "com.jetbrains.intellij", dataDir: "IntelliJIdea2025.1")
        let goland = try ide(h, "GoLand", bundleID: "com.jetbrains.goland", dataDir: "GoLand2024.3")
        for v in ["IntelliJIdea2025.1", "IdeaIC2024.3", "IdeaIC2025.2", "GoLand2024.3", "GoLand2024.2"] {
            try h.file("\(caches)/\(v)/caches/x", bytes: 1000)
            try h.file("\(support)/\(v)/options/x.xml", bytes: 100)
        }
        let out = try await JetBrainsProvider(isRegistered: { _ in false }).items(in: testEnvironment(h, apps: [idea, goland]))
        let ids = Set(out.items.map(\.ruleID))
        #expect(ids.contains("jetbrains.old.IdeaIC2024.3"))
        #expect(ids.contains("jetbrains.old.GoLand2024.2"))
        #expect(!ids.contains("jetbrains.old.IntelliJIdea2025.1"))
        #expect(!ids.contains("jetbrains.old.GoLand2024.3"))
        let newer = out.items.first { $0.ruleID == "jetbrains.old.IdeaIC2025.2" }
        #expect(newer?.consequence.contains("IdeaIC") == true)
    }

    /// 老版本 Toolbox 装的 PyCharm（Application Support/JetBrains/Toolbox/apps/…/PyCharm.app，用 PyCharm2024.1），
    /// 旁边还有试用留下的更新的 PyCharm2024.3：装着的那个版本才是正在用的，它的设置和缓存不能当旧版本勾上。
    @Test func toolboxInstalledIDEVersionIsCurrent() async throws {
        let h = try TempHome()
        let contents = "Library/Application Support/JetBrains/Toolbox/apps/PyCharm-P/ch-0/241.1/PyCharm.app/Contents"
        let plist = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.jetbrains.pycharm</string></dict></plist>"#
        try Data(plist.utf8).write(to: try h.file("\(contents)/Info.plist", bytes: 0))
        try Data(#"{"dataDirectoryName":"PyCharm2024.1"}"#.utf8).write(to: try h.file("\(contents)/Resources/product-info.json", bytes: 0))
        for v in ["PyCharm2024.1", "PyCharm2024.3"] {
            try h.file("\(caches)/\(v)/caches/x", bytes: 1000)
            try h.file("\(support)/\(v)/options/x.xml", bytes: 100)
        }
        let out = try await JetBrainsProvider(isRegistered: { $0 == "com.jetbrains.pycharm" }).items(in: testEnvironment(h))
        let ticked = out.items.filter { $0.isDefaultSelected(running: []) }.map(\.ruleID)
        #expect(!ticked.contains("jetbrains.old.PyCharm2024.1"), "\(ticked)")
        #expect(out.items.contains { $0.ruleID == "jetbrains.current.PyCharm2024.1" })
        #expect(paths(out.softPaths) == [h.url("\(support)/PyCharm2024.1").path])
    }

    /// 新版本 Toolbox 装在 ~/Applications/JetBrains Toolbox 里；没有 product-info.json 时按 Info.plist 的版本号认。
    @Test func toolboxAppVersionComesFromInfoPlist() async throws {
        let h = try TempHome()
        let plist = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.jetbrains.goland</string><key>CFBundleShortVersionString</key><string>2024.2.3</string></dict></plist>"#
        try Data(plist.utf8).write(to: try h.file("Applications/JetBrains Toolbox/GoLand.app/Contents/Info.plist", bytes: 0))
        for v in ["GoLand2024.2", "GoLand2024.3"] { try h.file("\(caches)/\(v)/caches/x", bytes: 1000) }
        let out = try await JetBrainsProvider(isRegistered: { _ in false }).items(in: testEnvironment(h))
        #expect(Set(out.items.map(\.ruleID)) == ["jetbrains.current.GoLand2024.2", "jetbrains.old.GoLand2024.3"])
    }

    /// 老版本 Toolbox 装的 IDE，Info.plist 里只有构建号 CFBundleVersion "PC-241.18034.82"：算装着的 PyCharm2024.1。
    @Test func toolboxAppVersionComesFromTheBuildNumber() async throws {
        let h = try TempHome()
        let contents = "Library/Application Support/JetBrains/Toolbox/apps/PyCharm-P/ch-0/241.18034.82/PyCharm.app/Contents"
        let plist = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.jetbrains.pycharm</string><key>CFBundleVersion</key><string>PC-241.18034.82</string></dict></plist>"#
        try Data(plist.utf8).write(to: try h.file("\(contents)/Info.plist", bytes: 0))
        for v in ["PyCharm2024.1", "PyCharm2024.3", "PyCharm2023.3"] {
            try h.file("\(caches)/\(v)/caches/x", bytes: 1000)
            try h.file("\(support)/\(v)/options/x.xml", bytes: 100)
        }
        let out = try await JetBrainsProvider(isRegistered: { _ in false }).items(in: testEnvironment(h))
        let ids = Set(out.items.map(\.ruleID))
        #expect(ids.contains("jetbrains.current.PyCharm2024.1"), "\(ids)")
        #expect(!ids.contains("jetbrains.old.PyCharm2024.1"))
        let ticked = out.items.filter { $0.isDefaultSelected(running: []) }.map(\.ruleID)
        #expect(ticked.contains("jetbrains.old.PyCharm2023.3"), "\(ticked)")
    }

    /// 统一的 IntelliJ IDEA 系统认得、却不知道装的是哪个版本（装在扫不到的地方），可能还没打开过；有一个很旧的
    /// IntelliJIdea2023.1 设置文件夹，IdeaIC2025.2 里是它第一次打开时会导入的设置。不知道版本：社区版的设置不预勾。
    @Test func communitySettingsAreNotPreTickedWhenTheIdeaVersionIsUnknown() async throws {
        let h = try TempHome()
        try h.file("\(support)/IntelliJIdea2023.1/options/x.xml", bytes: 100)
        try h.file("\(caches)/IdeaIC2025.2/caches/x", bytes: 10_000)
        try h.file("\(support)/IdeaIC2025.2/options/ide.general.xml", bytes: 1_000)
        let out = try await JetBrainsProvider(isRegistered: { $0 == "com.jetbrains.intellij" }).items(in: testEnvironment(h))
        let settings = h.url("\(support)/IdeaIC2025.2")
        #expect(!tickedPaths(out.items).contains(settings), "\(out.items.map { ($0.ruleID, $0.safety, $0.consequence) })")
        let community = try #require(out.items.first { $0.paths.contains(settings) })
        #expect(community.safety == .review)
        #expect(community.consequence.contains("导入"), "\(community.consequence)")
    }

    /// 只有装着的版本（或者更新的）的设置文件夹才算 IntelliJ IDEA 自己的：装着 2025.3、只有更旧的 IntelliJIdea2023.1
    /// （以前装过的版本留下的）时它还没打开过，社区版的设置不预勾；有了 2025.3 的设置文件夹以后才照常预勾。
    @Test func onlySettingsOfTheInstalledIdeaVersionCount() async throws {
        let h = try TempHome()
        let idea = try ide(h, "IntelliJ IDEA", bundleID: "com.jetbrains.intellij", dataDir: "IntelliJIdea2025.3")
        try h.file("\(support)/IntelliJIdea2023.1/options/x.xml", bytes: 100)
        // 更新的版本留下的（装过又换回旧版）也不算：装着的 2025.3 第一次打开时还是会从社区版导入
        try h.file("\(support)/IntelliJIdea2026.1/options/x.xml", bytes: 100)
        try h.file("\(caches)/IdeaIC2025.2/caches/x", bytes: 10_000)
        try h.file("\(support)/IdeaIC2025.2/options/ide.general.xml", bytes: 1_000)
        let settings = h.url("\(support)/IdeaIC2025.2")
        let before = try await JetBrainsProvider(isRegistered: { _ in false }).items(in: testEnvironment(h, apps: [idea]))
        #expect(!tickedPaths(before.items).contains(settings), "\(before.items.map { ($0.ruleID, $0.safety) })")

        try h.file("\(support)/IntelliJIdea2025.3/options/x.xml", bytes: 100)
        let after = try await JetBrainsProvider(isRegistered: { _ in false }).items(in: testEnvironment(h, apps: [idea]))
        #expect(tickedPaths(after.items).contains(settings), "\(after.items.map { ($0.ruleID, $0.safety) })")
    }
    /// QA B6：旧版本加上装着的 GoLand，一键瘦身清掉勾上的全部再扫一次，不能冒出第一次没给的"用户日志"。
    /// 正在用的版本的日志和别的应用的日志一样是用户日志：第一次就给；旧版本的日志归"旧版本数据"那一项。
    @Test func rescanAfterCleaningOffersNothingTheFirstScanDidNot() async throws {
        let h = try TempHome()
        let goland = try ide(h, "GoLand", bundleID: "com.jetbrains.goland", dataDir: "GoLand2025.3")
        try h.file("\(caches)/GoLand2024.1/caches/x", bytes: 50_000)
        let oldLog = try h.file("\(logs)/GoLand2024.1/idea.log", bytes: 50_000)
        try h.file("\(support)/GoLand2024.1/options/x.xml", bytes: 1_000)
        let currentLog = try h.file("\(logs)/GoLand2025.3/idea.log", bytes: 1_000_000)
        let toolboxLog = try h.file("\(logs)/Toolbox/toolbox.log", bytes: 10_000)
        try h.file("\(support)/GoLand2025.3/options/x.xml", bytes: 1_000)
        let scanner = Scanner.fixture(home: h.root, searchPath: "")
        let env = testEnvironment(h, apps: [goland])

        let first = await scanner.scan(env: env, basePolicy: testPolicy(h))
        let userLogs = first.items.first { $0.ruleID == "user.logs" }
        #expect(userLogs?.paths.contains { isInside(currentLog, $0) } == true, "\(first.items.map { ($0.ruleID, $0.paths) })")
        #expect(userLogs?.paths.contains { isInside(toolboxLog, $0) } == true)
        #expect(userLogs?.paths.contains { isInside(oldLog, $0) } == false)
        #expect(first.items.first { $0.ruleID == "jetbrains.old.GoLand2024.1" }?.paths.contains { isInside(oldLog, $0) } == true)

        let ticked = first.items.filter { $0.isDefaultSelected(running: []) }
        _ = await testCleaner(h).clean(ticked, origin: .rule)
        let second = await scanner.scan(env: env, basePolicy: testPolicy(h))
        let fresh = second.items.filter { $0.isDefaultSelected(running: []) }
        #expect(fresh.isEmpty, "rescan offers \(fresh.map { "\($0.title): \($0.paths.map(\.path))" })")
    }
    /// 没有旧版本时 JetBrains 日志文件夹整个是用户日志，里面的版本文件夹不再重复列、不重复算大小。
    @Test func withoutOldVersionsTheWholeJetBrainsLogsFolderIsOfferedOnce() async throws {
        let h = try TempHome()
        let goland = try ide(h, "GoLand", bundleID: "com.jetbrains.goland", dataDir: "GoLand2025.3")
        try h.file("\(logs)/GoLand2025.3/idea.log", bytes: 100_000)
        try h.file("\(logs)/Toolbox/toolbox.log", bytes: 100_000)
        let result = await Scanner.fixture(home: h.root, searchPath: "")
            .scan(env: testEnvironment(h, apps: [goland]), basePolicy: testPolicy(h))
        let userLogs = try #require(result.items.first { $0.ruleID == "user.logs" })
        #expect(paths(userLogs.paths) == [h.url(logs).path])
        #expect(userLogs.bytes == DiskUsage.allocatedSize(of: h.url(logs)).bytes)
    }
}
