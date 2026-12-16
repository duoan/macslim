import Foundation
import Testing
@testable import DeepCleanCore

/// 不再有"需判断"：每一项都由应用给出"建议清理"或"不建议清理"，并说明理由。
@Suite struct VerdictTests {
    let day: TimeInterval = 86_400
    let now = Date()

    @Test func safetyNamesAreRecommendations() {
        #expect(Safety.safe.displayName == "建议清理")
        #expect(Safety.review.displayName == "不建议清理")
    }

    // MARK: 缓存

    @Test func unknownCachesFoldIntoOneRecommendedItem() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/com.apple.helpd/x", bytes: 1_000)
        try h.file("Library/Caches/GeoServices/x", bytes: 1_000)
        try h.file("Library/Caches/com.zotero.zotero/x", bytes: 1_000)
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h))
        let other = try #require(out.items.first { $0.ruleID == "caches.other" })
        #expect(other.safety == .safe)
        #expect(other.title == "系统和其他程序的缓存")
        #expect(other.paths.count == 3)
        #expect(other.ownerBundleIDs.isEmpty)
        #expect(!out.items.contains { $0.title.hasPrefix("com.") })
    }

    @Test func knownAppCacheKeepsAppName() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/org.zotero.zotero/x", bytes: 1_000)
        let zotero = InstalledApp(url: h.url("Applications/Zotero.app"), bundleID: "org.zotero.zotero", name: "Zotero")
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h, apps: [zotero]))
        #expect(out.items.map(\.title) == ["Zotero"])
        #expect(out.items.first?.safety == .safe)
    }

    @Test func runningProgramsCachesAreLeftOut() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/com.apple.Spotlight/x", bytes: 1_000)
        try h.file("Library/Caches/com.apple.helpd/x", bytes: 1_000)
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h, running: ["com.apple.Spotlight"]))
        let other = try #require(out.items.first { $0.ruleID == "caches.other" })
        #expect(other.paths.map(\.lastPathComponent) == ["com.apple.helpd"])
    }

    /// iCloud 同步、账户、后台下载这些后台服务不在"运行中的应用"里，它们的缓存里有同步状态，不动。
    @Test func syncAndAccountServiceCachesAreLeftOut() async throws {
        let h = try TempHome()
        for name in ["com.apple.bird", "CloudKit", "com.apple.nsurlsessiond", "com.apple.akd", "PassKit",
                     "com.apple.helpd"] {
            try h.file("Library/Caches/\(name)/x", bytes: 1_000)
        }
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h))
        let other = try #require(out.items.first { $0.ruleID == "caches.other" })
        #expect(other.paths.map(\.lastPathComponent) == ["com.apple.helpd"])
    }

    @Test func smallDotCachesFoldIntoOneItem() async throws {
        let h = try TempHome()
        try h.file(".cache/gh/x", bytes: 1_000)
        try h.file(".cache/zsh/x", bytes: 1_000)
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h))
        let tools = try #require(out.items.first { $0.ruleID == "dotcache.other" })
        #expect(tools.title == "命令行工具缓存")
        #expect(tools.safety == .safe)
        #expect(tools.paths.count == 2)
    }

    @Test func bigDotCacheDecidedByRecentUse() async throws {
        let h = try TempHome()
        try h.file(".cache/huggingface/model.bin", bytes: 1_100_000_000 / 1_000, modified: now)
        try h.file(".cache/old-tool/blob", bytes: 1_100_000_000 / 1_000, modified: now - 90 * day)
        try FileManager.default.setAttributes([.modificationDate: now - 90 * day], ofItemAtPath: h.url(".cache/old-tool").path)
        let out = try await LibraryCachesProvider(bigCacheBytes: 1_000_000).items(in: testEnvironment(h, now: now))
        let hf = try #require(out.items.first { $0.ruleID == "dotcache.huggingface" })
        #expect(hf.safety == .review)
        #expect(hf.consequence.contains("还在用"))
        let old = try #require(out.items.first { $0.ruleID == "dotcache.old-tool" })
        #expect(old.safety == .safe)
        #expect(old.consequence.contains("90 天"))
    }

    // MARK: 静态规则的建议

    private func scanRules(_ h: TempHome, now: Date) async -> [CleanItem] {
        await Scanner(providers: [StaticRuleProvider(rules: BuiltInRules.all)])
            .scan(env: testEnvironment(h, now: now), basePolicy: testPolicy(h)).items
    }

    @Test func claudeVMDecidedByRecentUse() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img", bytes: 10_000, modified: now)
        #expect(await scanRules(h, now: now).first { $0.ruleID == "claude.vmBundles" }?.safety == .review)
        #expect(await scanRules(h, now: now + 60 * day).first { $0.ruleID == "claude.vmBundles" }?.safety == .safe)
    }

    @Test func chromeModelRecommendedOnlyWhenChromeWontRedownload() async throws {
        let h = try TempHome()
        let chrome = "Library/Application Support/Google/Chrome"
        try h.file("\(chrome)/OptGuideOnDeviceModel/weights.bin", bytes: 10_000)
        let on = try #require(await scanRules(h, now: now).first { $0.ruleID == "chrome.onDeviceModel" })
        #expect(on.safety == .review)
        #expect(on.consequence.contains("系统数据"))

        try Data(#"{"optimization_guide":{"on_device_foundational_model_user_settings":false}}"#.utf8)
            .write(to: h.url("\(chrome)/Local State"))
        #expect(await scanRules(h, now: now).first { $0.ruleID == "chrome.onDeviceModel" }?.safety == .safe)
    }

    @Test func serviceWorkerHasChineseTitle() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Google/Chrome/Default/Service Worker/CacheStorage/a/1", bytes: 1_000)
        #expect(await scanRules(h, now: now).first { $0.ruleID == "chrome.serviceWorker" }?.title == "Chrome · 网站离线数据")
    }

    // MARK: 模拟器、下载、IDE

    @Test func simulatorDecidedByLastBoot() async throws {
        let h = try TempHome()
        let f = ISO8601DateFormatter()
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[
          {"udid":"RECENT","name":"iPhone A","state":"Shutdown","isAvailable":true,"lastBootedAt":"\(f.string(from: now - 2 * day))"},
          {"udid":"OLD","name":"iPhone B","state":"Shutdown","isAvailable":true,"lastBootedAt":"\(f.string(from: now - 100 * day))"},
          {"udid":"NEVER","name":"iPhone C","state":"Shutdown","isAvailable":true}
        ]}}
        """
        let runner = FakeCommandRunner()
        runner.responses[["simctl", "list", "devices", "--json"]] = CommandOutput(status: 0, stdout: Data(json.utf8), stderr: Data())
        let out = try await SimulatorProvider().items(in: testEnvironment(h, runner: runner, now: now))
        let safety = Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0.safety) })
        #expect(safety == ["simulator.device.RECENT": .review, "simulator.device.OLD": .safe, "simulator.device.NEVER": .safe])
    }

    @Test func downloadsOnlyOffersInstallers() async throws {
        let h = try TempHome()
        try h.file("Downloads/App.dmg", bytes: 1_000, modified: now - 30 * day)
        try h.file("Downloads/Tool.pkg", bytes: 1_000, modified: now - 30 * day)
        try h.file("Downloads/photos.zip", bytes: 1_000, modified: now - 30 * day)
        let out = try await DownloadsInstallersProvider().items(in: testEnvironment(h, now: now))
        let item = try #require(out.items.first)
        #expect(item.paths.map(\.lastPathComponent).sorted() == ["App.dmg", "Tool.pkg"])
        #expect(item.safety == .safe)
    }

    @Test func idleIDECacheIsRecommended() async throws {
        let h = try TempHome()
        try h.dir("Library/Caches/JetBrains/PyCharm2026.3")
        let lastUsed: @Sendable (URL) -> Date? = { _ in Date() - 60 * 86_400 }
        let recent: @Sendable (URL) -> Date? = { _ in Date() - 86_400 }
        let idle = try await JetBrainsProvider().items(in: testEnvironment(h, lastUsed: lastUsed))
        #expect(idle.items.first { $0.ruleID == "jetbrains.current.PyCharm2026.3" }?.safety == .safe)
        let busy = try await JetBrainsProvider().items(in: testEnvironment(h, lastUsed: recent))
        #expect(busy.items.first { $0.ruleID == "jetbrains.current.PyCharm2026.3" }?.safety == .review)
    }
}
