import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct LibraryCachesProviderTests {
    let bar = InstalledApp(url: URL(filePath: "/Applications/Bar.app"), bundleID: "com.foo.Bar", name: "Bar")
    let helpd = InstalledApp(url: URL(filePath: "/System/Applications/Help.app"), bundleID: "com.apple.helpd", name: "Help")

    @Test func mappedCacheIsSafe() async throws {
        let h = try TempHome()
        try h.dir("Library/Caches/com.foo.bar")
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h, apps: [bar]))
        let i = try #require(out.items.first)
        #expect(i.ruleID == "caches.com.foo.bar")
        #expect(i.safety == .safe)
        #expect(i.title == "Bar")
        #expect(i.category == .systemCache)
        #expect(i.ownerBundleIDs == ["com.foo.bar"])
        #expect(i.consequence == "应用会按需重建缓存")
        #expect(paths(i.paths) == [h.url("Library/Caches/com.foo.bar").path])
    }

    @Test func appleAndUnknownCachesFoldTogether() async throws {
        let h = try TempHome()
        try h.dir("Library/Caches/com.apple.helpd")
        try h.dir("Library/Caches/randomthing")
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h, apps: [helpd]))
        #expect(out.items.map(\.ruleID) == ["caches.other"])
        #expect(out.items.first?.safety == .safe)
        #expect(out.items.first?.paths.map(\.lastPathComponent) == ["com.apple.helpd", "randomthing"])
    }

    @Test func containerCachesOnlyWithFDA() async throws {
        let h = try TempHome()
        try h.file("Library/Containers/com.foo.Bar/Data/Library/Caches/a", bytes: 100)
        try h.file("Library/Containers/com.foo.Bar/Data/Library/Caches/b", bytes: 100)
        let without = try await LibraryCachesProvider().items(in: testEnvironment(h, apps: [bar], fda: false))
        #expect(!without.items.contains { $0.ruleID.hasPrefix("containerCaches.") })

        let with = try await LibraryCachesProvider().items(in: testEnvironment(h, apps: [bar], fda: true))
        let c = try #require(with.items.first { $0.ruleID == "containerCaches.com.foo.Bar" })
        #expect(c.safety == .safe)
        #expect(paths(c.paths) == [h.url("Library/Containers/com.foo.Bar/Data/Library/Caches/a").path,
                                   h.url("Library/Containers/com.foo.Bar/Data/Library/Caches/b").path])
    }

    /// QA #2：Android Studio（Caches/Google/AndroidStudio*）和老版本 IDE（直接在 Caches 下）的 Local History、workspace 不进"其他缓存"。
    @Test func ideLocalHistoryIsNeverInOtherCaches() async throws {
        let h = try TempHome()
        let kept = try [h.file("Library/Caches/Google/AndroidStudio2025.1/LocalHistory/changes.storageData", bytes: 50_000),
                        h.file("Library/Caches/Google/AndroidStudio2025.1/workspace/2abc.xml"),
                        h.file("Library/Caches/AndroidStudio4.0/LocalHistory/changes.storageData"),
                        h.file("Library/Caches/IntelliJIdea2019.3/workspace/2abc.xml")]
        try h.file("Library/Caches/Google/AndroidStudio2025.1/caches/x", bytes: 50_000)
        try h.file("Library/Caches/Google/Earth/x")
        try h.file("Library/Caches/AndroidStudio4.0/caches/x")
        try h.file("Library/Caches/com.apple.helpd/x")
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h))
        let other = try #require(out.items.first { $0.ruleID == "caches.other" })
        for file in kept {
            #expect(!other.paths.contains { file.path.hasPrefix($0.path + "/") }, "\(file.path) is in caches.other")
        }
        #expect(other.paths.map { String($0.path.dropFirst(h.url("Library/Caches").path.count + 1)) }.sorted()
                == ["AndroidStudio4.0/caches", "Google/AndroidStudio2025.1/caches", "Google/Earth", "com.apple.helpd"])
    }

    /// 别家的 IntelliJ 系 IDE（华为 DevEco Studio……）一样把 Local History 放在 Caches/<公司>/<IDE>/LocalHistory：
    /// 不能跟着 Caches/Huawei 整个进预勾的"系统和其他程序的缓存"，其余的照样列出来。
    @Test func localHistoryOfOtherIntelliJVendorsIsKept() async throws {
        let h = try TempHome()
        let histories = try [
            h.file("Library/Caches/Huawei/DevEcoStudio5.0/LocalHistory/changes.storageData", bytes: 50_000),
            h.file("Library/Caches/DevEcoStudio3.1/LocalHistory/changes.storageData", bytes: 50_000),
            h.file("Library/Containers/com.acme.ide/Data/Library/Caches/Acme/AcmeIDE2025.1/LocalHistory/c", bytes: 50_000),
        ]
        try h.file("Library/Caches/Huawei/DevEcoStudio5.0/caches/x", bytes: 50_000)
        try h.file("Library/Caches/DevEcoStudio3.1/caches/x", bytes: 50_000)
        try h.file("Library/Containers/com.acme.ide/Data/Library/Caches/Acme/AcmeIDE2025.1/caches/x", bytes: 50_000)
        let scanner = Scanner(providers: [JetBrainsProvider(isRegistered: { _ in false }),
                                          StaticRuleProvider(rules: BuiltInRules.all), LibraryCachesProvider()])
        let result = await scanner.scan(env: testEnvironment(h, fda: true), basePolicy: testPolicy(h))
        let ticked = tickedPaths(result.items)
        for history in histories {
            #expect(!ticked.contains { isInside(history, $0) }, "Local History is inside a ticked item: \(paths(ticked))")
        }
        #expect(ticked.contains { $0.path == h.url("Library/Caches/Huawei/DevEcoStudio5.0/caches").path }, "\(paths(ticked))")
    }

    /// ~/.cache 里的大文件夹：恢复过里面的东西（文件夹的修改时间变成现在）不等于还在用，按文件的修改时间说。
    @Test func restoredDotCacheIsJudgedByItsFiles() async throws {
        let h = try TempHome()
        let hf = h.url(".cache/huggingface")
        try h.file(".cache/huggingface/hub/models--x/blob", bytes: 50_000)
        try h.file(".cache/huggingface/token")
        try backdateFilesOnly(hf, to: Date() - 40 * 86_400)
        let out = try await LibraryCachesProvider(bigCacheBytes: 10_000).items(in: testEnvironment(h, lastUsed: spotlightLikeLastUsed))
        let item = try #require(out.items.first { $0.ruleID == "dotcache.huggingface" })
        #expect(item.consequence.contains("40 天"), "\(item.consequence)")
    }

    /// 正在运行的程序的缓存不列（清了马上又生成）。<bundle ID>.<后缀> 也是它的：Claude 开着时
    /// com.anthropic.claudefordesktop.ShipIt（更新程序的下载）不能被"系统和其他程序的缓存"勾上。
    @Test func cachesOfRunningAppsIncludeSuffixedFolders() async throws {
        let h = try TempHome()
        for name in ["com.anthropic.claudefordesktop", "com.anthropic.claudefordesktop.ShipIt", "com.anthropic.claudefordesktopx",
                     "com.other.tool"] {
            try h.file("Library/Caches/\(name)/x")
        }
        try h.file("Library/Containers/com.anthropic.claudefordesktop.Helper/Data/Library/Caches/x")
        try h.file("Library/Containers/com.other.tool/Data/Library/Caches/y")
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h, fda: true, running: ["com.anthropic.claudefordesktop"]))
        let other = try #require(out.items.first { $0.ruleID == "caches.other" })
        #expect(other.paths.map(\.lastPathComponent).sorted() == ["com.anthropic.claudefordesktopx", "com.other.tool", "y"])

        // 扫描以后才打开的：清理前从这一项里去掉
        let dropped = other.droppingCachesOfRunningApps(bundleIDs: ["COM.OTHER.TOOL"], names: [])
        #expect(dropped.paths.map(\.lastPathComponent).sorted() == ["com.anthropic.claudefordesktopx", "y"])
        let all = CleanItem(ruleID: "caches.other", title: "", category: .systemCache, safety: .safe, action: .trash,
                            paths: [h.url("Library/Caches/com.anthropic.claudefordesktop.ShipIt")], consequence: "")
        #expect(all.droppingCachesOfRunningApps(bundleIDs: ["com.anthropic.claudefordesktop"], names: []).paths.isEmpty)
    }

    @Test func smallDotCacheFoldersFold() async throws {
        let h = try TempHome()
        try h.dir(".cache/codex-runtimes")
        try h.file(".cache/.DS_Store")
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h))
        let i = try #require(out.items.first { $0.ruleID == "dotcache.other" })
        #expect(out.items.count == 1)
        #expect(i.safety == .review)
        #expect(i.category == .developer)
        #expect(i.title == "命令行工具缓存")
    }
}
