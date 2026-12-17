import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct ScannerTests {
    @Test func earlierProviderClaimsPath() async throws {
        let h = try TempHome()
        let old = try h.file("Library/Logs/JetBrains/PyCharm2026.2/idea.log", bytes: 10_000)
        try h.file("Library/Logs/JetBrains/PyCharm2026.3/idea.log", bytes: 10_000)
        try h.file("Library/Logs/Other/x.log", bytes: 10_000)
        let claimer = FakeProvider(id: "jb", output: ProviderOutput(
            items: [item("jetbrains.old", [old.deletingLastPathComponent()], category: .developer)], softPaths: []))
        let logsRule = BuiltInRules.all.filter { $0.id == "user.logs" }
        let result = await Scanner(providers: [claimer, StaticRuleProvider(rules: logsRule)])
            .scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        let logs = try #require(result.items.first { $0.ruleID == "user.logs" })
        #expect(paths(logs.paths) == [h.url("Library/Logs/Other").path])
        #expect(result.items.contains { $0.ruleID == "jetbrains.old" })
    }

    @Test func protectedPathsDropped() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Google/Chrome/Default/Cookies", bytes: 10_000)
        let bad = StaticRule(id: "bad", title: "bad", category: .browser, safety: .safe,
                             patterns: ["~/Library/Application Support/Google/Chrome/*/Cookies"], target: .matched,
                             ownerBundleIDs: [], consequence: "")
        let result = await Scanner(providers: [StaticRuleProvider(rules: [bad])])
            .scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.items.isEmpty)
    }

    @Test func pathsContainingProtectedDataDropped() async throws {
        let h = try TempHome()
        let lark = try h.file("Library/Application Support/LarkShell/sdk_storage/chat.db", bytes: 10_000)
            .deletingLastPathComponent().deletingLastPathComponent()
        let p = FakeProvider(id: "p", output: ProviderOutput(items: [item("p", [lark])], softPaths: []))
        let result = await Scanner(providers: [p]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.items.isEmpty)
    }

    @Test func providerSoftPathsRespected() async throws {
        let h = try TempHome()
        let x = try h.file("Library/Application Support/JetBrains/PyCharm2026.3/options/ide.xml", bytes: 10_000)
        let a = FakeProvider(id: "a", output: ProviderOutput(items: [], softPaths: [x.deletingLastPathComponent()]))
        let b = FakeProvider(id: "b", output: ProviderOutput(items: [item("b", [x])], softPaths: []))
        let result = await Scanner(providers: [a, b]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.items.isEmpty)
        #expect(paths(result.softPaths) == [x.deletingLastPathComponent().path])
    }

    @Test func zeroByteItemsDropped() async throws {
        let h = try TempHome()
        let empty = try h.dir("Library/Caches/empty")
        let p = FakeProvider(id: "p", output: ProviderOutput(items: [item("e", [empty])], softPaths: []))
        let result = await Scanner(providers: [p]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.items.isEmpty)
    }

    @Test func unreadablePathIsReportedSkipped() async throws {
        let h = try TempHome()
        let dir = try h.dir("Library/Caches/thing")
        try h.file("Library/Caches/thing/ok", bytes: 10_000)
        try h.file("Library/Caches/thing/locked/secret", bytes: 10_000)
        try h.chmod("Library/Caches/thing/locked", 0o000)
        let p = FakeProvider(id: "p", output: ProviderOutput(items: [item("t", [dir])], softPaths: []))
        let result = await Scanner(providers: [p]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.skipped == [SkippedPath(url: h.url("Library/Caches/thing/locked"), reason: "无权限，已跳过")])
        #expect((result.items.first?.bytes ?? 0) >= 10_000)
    }

    @Test func failingProviderDoesNotAbortScan() async throws {
        let h = try TempHome()
        let f = try h.file("Library/Caches/ok/x", bytes: 10_000)
        let good = FakeProvider(id: "good", output: ProviderOutput(items: [item("ok", [f])], softPaths: []))
        let bad = FakeProvider(id: "bad", fails: true)
        let result = await Scanner(providers: [bad, good]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.items.map(\.ruleID) == ["ok"])
        #expect(result.skipped.map(\.reason) == ["扫描失败：bad"])
    }

    @Test func resultsSortedByCategoryThenSize() async throws {
        let h = try TempHome()
        let small = try h.file("Library/Caches/small/x", bytes: 10_000)
        let big = try h.file("Library/Caches/big/x", bytes: 50_000)
        let browser = try h.file("Library/Caches/browser/x", bytes: 5_000)
        let p = FakeProvider(id: "p", output: ProviderOutput(items: [
            item("small", [small], category: .systemCache),
            item("big", [big], category: .systemCache),
            item("browser", [browser], category: .browser),
        ], softPaths: []))
        let result = await Scanner(providers: [p]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.items.map(\.ruleID) == ["browser", "big", "small"])
    }

    /// 缓存里有个读不到的子文件夹：只列读得到的部分（拆成几个子路径，照样预勾），读不到的那块和通往它的文件夹不动。
    /// 一个没权限的子文件夹不会让整个缓存都不列。
    @Test func unreadableFolderStaysAndTheRestIsOffered() async throws {
        let h = try TempHome()
        let dir = try h.dir("Library/Caches/thing")
        try h.file("Library/Caches/thing/ok", bytes: 10_000)
        try h.file("Library/Caches/thing/sub/also-ok", bytes: 10_000)
        try h.file("Library/Caches/thing/sub/locked/secret", bytes: 10_000)
        try h.file("Library/Caches/other/x", bytes: 10_000)
        try h.chmod("Library/Caches/thing/sub/locked", 0o000)
        defer { try? h.chmod("Library/Caches/thing/sub/locked", 0o755) }
        let p = FakeProvider(id: "p", output: ProviderOutput(items: [item("t", [dir, h.url("Library/Caches/other")])], softPaths: []))
        let result = await Scanner(providers: [p]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        let offered = try #require(result.items.first)
        #expect(paths(offered.paths) == [h.url("Library/Caches/thing/ok").path, h.url("Library/Caches/thing/sub/also-ok").path,
                                         h.url("Library/Caches/other").path])
        #expect(offered.isDefaultSelected(running: []))
        #expect(offered.bytes >= 30_000 && offered.bytes < 40_000, "\(offered.bytes)")
        #expect(result.skipped.map(\.url) == [h.url("Library/Caches/thing/sub/locked")])
    }

    /// 整个读不到的路径：看不到里面，不列。
    @Test func whollyUnreadablePathIsNotOffered() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/locked/x", bytes: 10_000)
        try h.file("Library/Caches/open/x", bytes: 10_000)
        try h.chmod("Library/Caches/locked", 0o000)
        defer { try? h.chmod("Library/Caches/locked", 0o755) }
        let p = FakeProvider(id: "p", output: ProviderOutput(
            items: [item("t", [h.url("Library/Caches/locked"), h.url("Library/Caches/open")])], softPaths: []))
        let result = await Scanner(providers: [p]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.items.flatMap(\.paths) == [h.url("Library/Caches/open")])
    }
}

@Suite struct LiveScannerOrderTests {
    @Test func jetBrainsClaimsItsLogsBeforeGenericLogsRule() async throws {
        let h = try TempHome()
        for v in ["PyCharm2026.2", "PyCharm2026.3"] {
            try h.file("Library/Caches/JetBrains/\(v)/x", bytes: 10_000)
            try h.file("Library/Logs/JetBrains/\(v)/idea.log", bytes: 10_000)
        }
        try h.file("Library/Logs/Other/x.log", bytes: 10_000)
        let result = await Scanner.live(includeCommands: false).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        let old = try #require(result.items.first { $0.ruleID == "jetbrains.old.PyCharm2026.2" })
        #expect(paths(old.paths).contains(h.url("Library/Logs/JetBrains/PyCharm2026.2").path))
        let logs = try #require(result.items.first { $0.ruleID == "user.logs" })
        #expect(paths(logs.paths) == [h.url("Library/Logs/Other").path])
    }
}
