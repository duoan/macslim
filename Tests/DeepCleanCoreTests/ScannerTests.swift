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
        // 认领走的只是旧版本那一个文件夹：JetBrains 文件夹里别的日志还是用户日志
        #expect(Set(paths(logs.paths)) == [h.url("Library/Logs/Other").path, h.url("Library/Logs/JetBrains/PyCharm2026.3").path])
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
        #expect(result.skipped == [SkippedPath(url: h.url("Library/Caches/thing/locked"), reason: "无权限，已跳过", category: .apps)])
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

    /// QA B4：每一页只列自己类别里跳过的位置。跳过的位置记下是哪一类的项目量到的；整个 provider 失败的不属于哪一类，
    /// 只在一键瘦身（所有类别）那页列。
    @Test func skippedPathsCarryTheirCategory() async throws {
        let h = try TempHome()
        let dev = try h.dir("Library/Caches/dev")
        try h.file("Library/Caches/dev/ok", bytes: 10_000)
        try h.file("Library/Caches/dev/locked/x", bytes: 10_000)
        let logs = try h.dir("Library/Logs/app")
        try h.file("Library/Logs/app/ok.log", bytes: 10_000)
        try h.file("Library/Logs/app/locked/x.log", bytes: 10_000)
        for locked in ["Library/Caches/dev/locked", "Library/Logs/app/locked"] { try h.chmod(locked, 0o000) }
        defer { for locked in ["Library/Caches/dev/locked", "Library/Logs/app/locked"] { try? h.chmod(locked, 0o755) } }
        let p = FakeProvider(id: "p", output: ProviderOutput(
            items: [item("d", [dev], category: .developer), item("l", [logs], category: .logs)], softPaths: []))
        let bad = FakeProvider(id: "bad", fails: true)
        let result = await Scanner(providers: [p, bad]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))

        let devSkip = try #require(result.skipped.first { $0.url == h.url("Library/Caches/dev/locked") })
        #expect(devSkip.category == .developer)
        let logSkip = try #require(result.skipped.first { $0.url == h.url("Library/Logs/app/locked") })
        #expect(logSkip.category == .logs)
        let failed = try #require(result.skipped.first { $0.reason == "扫描失败：bad" })
        #expect(failed.category == nil)

        // 开发者页只看到开发者的；一键瘦身页（不限类别）看到全部，包括不属于哪一类的
        #expect(result.skipped(in: [.developer]) == [devSkip])
        #expect(result.skipped(in: [.browser, .apps, .systemCache]).isEmpty)
        #expect(Set(result.skipped(in: nil)) == [devSkip, logSkip, failed])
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

    /// 读不到的是一个文件（不是文件夹）：fts 不算它"读不到"，缓存整个列出、整个清掉。
    @Test func unreadableFileDoesNotBlockTheCache() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/com.qa.file/ok", bytes: 10_000)
        try h.file("Library/Caches/com.qa.file/locked.bin", bytes: 10_000)
        try h.chmod("Library/Caches/com.qa.file/locked.bin", 0o000)
        defer { try? h.chmod("Library/Caches/com.qa.file/locked.bin", 0o644) }
        let result = await scanItems(h, [item("c", [h.url("Library/Caches/com.qa.file")])])
        #expect(result.items.flatMap(\.paths) == [h.url("Library/Caches/com.qa.file")])
        let report = await testCleaner(h).clean(result.items, origin: .rule)
        #expect(report.outcomes.first?.status.freedBytes ?? 0 >= 20_000)
        #expect(!FileSystem.lexists(h.url("Library/Caches/com.qa.file")))
    }

    /// 缓存里指向别处读不到的文件夹的符号链接：不跟过去，缓存照样列出，清的时候只移走链接本身。
    @Test func symlinkToLockedFolderOnlyMovesTheLink() async throws {
        let h = try TempHome()
        try h.file("outside/locked/secret", bytes: 10_000)
        try h.chmod("outside/locked", 0o000)
        defer { try? h.chmod("outside/locked", 0o755) }
        try h.file("Library/Caches/com.qa.link/ok", bytes: 10_000)
        try h.symlink("Library/Caches/com.qa.link/link", to: h.url("outside/locked"))
        let result = await scanItems(h, [item("c", [h.url("Library/Caches/com.qa.link")])])
        #expect(result.items.flatMap(\.paths) == [h.url("Library/Caches/com.qa.link")])
        _ = await testCleaner(h).clean(result.items, origin: .rule)
        try h.chmod("outside/locked", 0o755)
        #expect(FileSystem.lexists(h.url("outside/locked/secret")))
    }

    /// r-- 的文件夹（能读名字、不能进去）：列不出它的内容，就把它整个当成读不到的一块，它旁边读得到的照样列。
    @Test func readOnlyUnsearchableFolderKeepsReadableSiblings() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/com.qa.rdonly/a", bytes: 10_000)
        try h.file("Library/Caches/com.qa.rdonly/noexec/x", bytes: 10_000)
        try h.chmod("Library/Caches/com.qa.rdonly/noexec", 0o444)
        defer { try? h.chmod("Library/Caches/com.qa.rdonly/noexec", 0o755) }
        let result = await scanItems(h, [item("c", [h.url("Library/Caches/com.qa.rdonly")])])
        #expect(paths(result.items.flatMap(\.paths)) == [h.url("Library/Caches/com.qa.rdonly/a").path])
    }

    /// 一个读不到的文件夹旁边有六百个文件（以前超过 500 块整个缓存就悄悄不见了）：读得到的照样列，只报那个读不到的。
    @Test func manySiblingsOfALockedFolderAreStillOffered() async throws {
        let h = try TempHome()
        for i in 0..<600 { try h.file("Library/Caches/com.qa.flat/f\(i)", bytes: 8192) }
        try h.file("Library/Caches/com.qa.flat/locked/x", bytes: 100)
        try h.chmod("Library/Caches/com.qa.flat/locked", 0o000)
        defer { try? h.chmod("Library/Caches/com.qa.flat/locked", 0o755) }
        let result = await scanItems(h, [item("c", [h.url("Library/Caches/com.qa.flat")])])
        #expect((result.items.first?.bytes ?? 0) >= 4_000_000, "readable part of the cache is not offered at all")
        #expect(result.skipped.map(\.url.lastPathComponent) == ["locked"])
    }

    /// 拆出来的块太多、整个没列的文件夹要报出来，说清楚为什么。
    @Test func foldersTooFineToSplitAreReportedAsSkipped() async throws {
        let h = try TempHome()
        for i in 0..<(DiskUsage.pieceLimit + 1) { try h.dir("Library/Caches/com.qa.huge/d\(i)") }
        try h.file("Library/Caches/com.qa.huge/d0/x", bytes: 100)
        try h.file("Library/Caches/com.qa.huge/locked/x", bytes: 100)
        try h.chmod("Library/Caches/com.qa.huge/locked", 0o000)
        defer { try? h.chmod("Library/Caches/com.qa.huge/locked", 0o755) }
        let result = await scanItems(h, [item("c", [h.url("Library/Caches/com.qa.huge")])])
        #expect(result.items.isEmpty)
        #expect(result.skipped.contains(SkippedPath(url: h.url("Library/Caches/com.qa.huge"), reason: SkippedPath.tooManyPieces,
                                                    category: .apps)),
                "\(result.skipped)")
    }

    /// 一个文件硬链接进拆出来的两块：文件夹只算它一次，这一项（几块加起来）也只算一次，不会比文件夹实际占的大。
    @Test func hardLinkAcrossPiecesIsCountedOnce() async throws {
        let h = try TempHome()
        let a = try h.file("Library/Caches/com.qa.hl/a/blob", bytes: 2_000_000)
        try h.dir("Library/Caches/com.qa.hl/b")
        try FileManager.default.linkItem(at: a, to: h.url("Library/Caches/com.qa.hl/b/blob"))
        try h.file("Library/Caches/com.qa.hl/locked/x", bytes: 100)
        try h.chmod("Library/Caches/com.qa.hl/locked", 0o000)
        defer { try? h.chmod("Library/Caches/com.qa.hl/locked", 0o755) }
        let parent = DiskUsage.allocatedSize(of: h.url("Library/Caches/com.qa.hl")).bytes
        let result = await scanItems(h, [item("c", [h.url("Library/Caches/com.qa.hl")])])
        let offered = try #require(result.items.first)
        #expect(paths(offered.paths) == ["a", "b"].map { h.url("Library/Caches/com.qa.hl/\($0)").path })
        #expect(offered.bytes >= 2_000_000 && offered.bytes <= parent, "item shows \(offered.bytes) bytes, the folder only holds \(parent)")
    }

    /// r-- 的文件夹（能读名字、不能进去）整个不列，报成跳过的一条（这个文件夹，说明原因），不是里面每个文件各一条。
    /// 跳过的按路径排好。
    @Test func unsearchableFolderIsOneSkippedEntry() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/com.qa.rdo/a", bytes: 10_000)
        for name in ["noexec", "b-noexec"] {
            for i in 0..<5 { try h.file("Library/Caches/com.qa.rdo/\(name)/f\(i)", bytes: 100) }
            try h.chmod("Library/Caches/com.qa.rdo/\(name)", 0o444)
        }
        try h.file("Library/Caches/com.qa.rdo/a-locked/x", bytes: 100)
        try h.chmod("Library/Caches/com.qa.rdo/a-locked", 0o000)
        defer {
            for name in ["noexec", "b-noexec", "a-locked"] { try? h.chmod("Library/Caches/com.qa.rdo/\(name)", 0o755) }
        }
        let result = await scanItems(h, [item("c", [h.url("Library/Caches/com.qa.rdo")])])
        #expect(paths(result.items.flatMap(\.paths)) == [h.url("Library/Caches/com.qa.rdo/a").path])
        #expect(result.skipped.map(\.url.lastPathComponent) == ["a-locked", "b-noexec", "noexec"],
                "\(result.skipped.map(\.url.lastPathComponent))")
        #expect(result.skipped.allSatisfy { $0.reason == SkippedPath.noPermission })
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
        // 装着的是 2026.3（测试家目录里的假 PyCharm）：不靠这台 Mac 装没装 PyCharm。没装的话整个 PyCharm 都是残留
        let info = try h.dir("Applications/PyCharm.app/Contents/Resources").appending(path: "product-info.json")
        try Data(#"{"dataDirectoryName":"PyCharm2026.3"}"#.utf8).write(to: info)
        let pycharm = InstalledApp(url: h.url("Applications/PyCharm.app"), bundleID: "com.jetbrains.pycharm", name: "PyCharm")
        let result = await Scanner.live(includeCommands: false).scan(env: testEnvironment(h, apps: [pycharm]), basePolicy: testPolicy(h))
        let old = try #require(result.items.first { $0.ruleID == "jetbrains.old.PyCharm2026.2" })
        #expect(paths(old.paths).contains(h.url("Library/Logs/JetBrains/PyCharm2026.2").path))
        let logs = try #require(result.items.first { $0.ruleID == "user.logs" })
        // 正在用的版本的日志和别的应用的一样是用户日志
        #expect(Set(paths(logs.paths)) == [h.url("Library/Logs/Other").path, h.url("Library/Logs/JetBrains/PyCharm2026.3").path])
    }
}
