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
        func rel(_ url: URL) -> String { String(url.path.dropFirst(h.url("Library/Caches").path.count + 1)) }
        #expect(other.paths.map(rel).sorted() == ["Google/Earth", "com.apple.helpd"])
        // 拆出来的 Android Studio 缓存归 Android Studio：它开着时不列，清理前也会检查
        let studio = out.items.filter { $0.ownerBundleIDs == ["com.google.android.studio"] }
        #expect(studio.flatMap(\.paths).map(rel).sorted() == ["AndroidStudio4.0/caches", "Google/AndroidStudio2025.1/caches"])
        #expect(studio.allSatisfy { $0.title == "Android Studio" })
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

        // 扫描以后才打开的：清理前从这一项里去掉。它容器里的缓存（y）也是它的：扫描时开着就不列，清理时一样
        let dropped = other.droppingCachesOfRunningApps(bundleIDs: ["COM.OTHER.TOOL"], names: [])
        #expect(dropped.paths.map(\.lastPathComponent).sorted() == ["com.anthropic.claudefordesktopx"])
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

    /// 整个扫描（JetBrains、静态规则、缓存、应用内缓存一起认领）。
    private func fullScan(_ h: TempHome, running: Set<String> = []) async -> ScanResult {
        let scanner = Scanner(providers: [JetBrainsProvider(isRegistered: { _ in false }), StaticRuleProvider(rules: BuiltInRules.all),
                                          LibraryCachesProvider(), AppDataCachesProvider(minimumBytes: 0)])
        return await scanner.scan(env: testEnvironment(h, fda: true, running: running), basePolicy: testPolicy(h))
    }

    /// 普通的工具缓存里有个大的 workspace 子文件夹（不是 IDE）：它也是缓存，照样列出来。
    /// 只有真是 IntelliJ 系 IDE 的目录（旁边有 LocalHistory，或者文件夹名是 IDE 的版本目录）才把 workspace 留下。
    @Test func ordinaryCacheWorkspaceFolderIsStillOffered() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/com.example.builder/workspace/blob1", bytes: 400_000)
        try h.file("Library/Caches/com.example.builder/workspace/blob2", bytes: 400_000)
        try h.file("Library/Caches/com.example.builder/http/x", bytes: 4_000)
        try h.file("Library/Caches/Google/AndroidStudio2025.1/workspace/2abc.xml")
        try h.file("Library/Caches/Google/AndroidStudio2025.1/caches/x", bytes: 4_000)
        let offered = await fullScan(h).items.flatMap(\.paths)
        #expect(offered.contains { isInside(h.url("Library/Caches/com.example.builder/workspace/blob1"), $0) }, "offered: \(paths(offered))")
        #expect(!offered.contains { isInside(h.url("Library/Caches/Google/AndroidStudio2025.1/workspace/2abc.xml"), $0) })
    }

    /// Android Studio 开着。它的缓存在 Caches/Google/AndroidStudio2025.1（里面有 LocalHistory，要拆开）：
    /// 拆出来的部分还是 Android Studio 的，它开着就不列、不勾，不能进没有主人、预勾的"其他缓存"。
    @Test func runningAndroidStudioCachesAreNotPreTicked() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/Google/Chrome/Default/Cache/Cache_Data/x", bytes: 10_000)
        try h.file("Library/Caches/Google/AndroidStudio2025.1/caches/content.dat", bytes: 50_000)
        try h.file("Library/Caches/Google/AndroidStudio2025.1/index/x", bytes: 50_000)
        try h.file("Library/Caches/Google/AndroidStudio2025.1/LocalHistory/changes.storageData", bytes: 10_000)
        let studio = h.url("Library/Caches/Google/AndroidStudio2025.1")
        let running: Set<String> = ["com.google.android.studio"]
        let result = await fullScan(h, running: running)
        let ticked = result.items.filter { $0.isDefaultSelected(running: running) }.flatMap(\.paths)
        #expect(!ticked.contains { isInside($0, studio) }, "pre-ticked while Android Studio runs: \(paths(ticked))")

        // 没开着：列出来，主人是 Android Studio（清理前会检查它开没开）
        let idle = await fullScan(h)
        let item = try #require(idle.items.first { $0.paths.contains { isInside($0, studio) } })
        #expect(item.ownerBundleIDs == ["com.google.android.studio"])
        #expect(item.ruleID != "caches.other")
    }

    /// JetBrains Toolbox 开着。Caches/JetBrains 要拆开（PyCharm 的目录里有 LocalHistory），
    /// 拆出来的 Caches/JetBrains/Toolbox 还是 Toolbox 的：它开着就不列。
    @Test func runningToolboxCacheIsNotOffered() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/JetBrains/PyCharm2025.1/LocalHistory/x", bytes: 1_000)
        try h.file("Library/Caches/JetBrains/PyCharm2025.1/caches/x", bytes: 10_000)
        try h.file("Library/Caches/JetBrains/Toolbox/download/ide.dmg", bytes: 50_000)
        let toolbox = h.url("Library/Caches/JetBrains/Toolbox")
        let result = await fullScan(h, running: ["com.jetbrains.toolbox"])
        #expect(!result.items.flatMap(\.paths).contains { isInside($0, toolbox) },
                "\(result.items.map { ($0.ruleID, paths($0.paths)) })")
        let idle = await fullScan(h)
        #expect(idle.items.first { $0.paths.contains(toolbox) }?.ownerBundleIDs == ["com.jetbrains.toolbox"])
    }

    /// 容器里的 IDE 缓存：往下一层的 LocalHistory 也留着。
    @Test func containerIDELocalHistoryStays() async throws {
        let h = try TempHome()
        let caches = "Library/Containers/com.example.ide/Data/Library/Caches"
        try h.file("\(caches)/ExampleIDE2025.1/LocalHistory/x", bytes: 10_000)
        try h.file("\(caches)/ExampleIDE2025.1/caches/x", bytes: 10_000)
        let offered = await fullScan(h).items.flatMap(\.paths)
        #expect(!offered.contains { isInside(h.url("\(caches)/ExampleIDE2025.1/LocalHistory/x"), $0) })
        #expect(offered.contains { isInside(h.url("\(caches)/ExampleIDE2025.1/caches/x"), $0) })
    }

    /// 扫描以后才打开的应用，它的缓存在清理前从"系统和其他程序的缓存"里去掉。缓存里有读不到的子文件夹、被拆成了几块
    /// （com.qa.late/ok）时也一样：按路径认主人，不只看最后一段的名字。
    @Test func splitPiecesOfALateOpenedAppAreDropped() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/com.qa.late/ok", bytes: 10_000)
        try h.file("Library/Caches/com.qa.late/locked/x", bytes: 100)
        try h.chmod("Library/Caches/com.qa.late/locked", 0o000)
        defer { try? h.chmod("Library/Caches/com.qa.late/locked", 0o755) }
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h))
        let result = await Scanner(providers: [FakeProvider(id: "lc", output: out)]).scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        let other = try #require(result.items.first { $0.ruleID == "caches.other" })
        #expect(paths(other.paths) == [h.url("Library/Caches/com.qa.late/ok").path])
        #expect(other.droppingCachesOfRunningApps(bundleIDs: ["com.qa.late"], names: []).paths.isEmpty)
        #expect(other.droppingCachesOfRunningApps(bundleIDs: ["com.qa.late.helper"], names: []).paths.count == 1)
    }

    /// 扫描以后才打开的应用的缓存按路径认：前缀碰巧一样的别的应用（com.foobar 之于 com.foo）不算，大小写不管。
    @Test func lateOpenedAppCachesMatchByPathNotByPrefix() {
        let home = "/Users/qa"
        func u(_ p: String) -> URL { URL(filePath: home + "/" + p) }
        let paths = [
            u("Library/Caches/com.foobar"),                              // 留着：别的应用
            u("Library/Caches/com.foobar/sub"),                          // 留着
            u("Library/Caches/com.foo.helper/x"),                        // 去掉：com.foo 的帮手程序
            u("Library/Caches/COM.FOO/ok"),                              // 去掉：大小写
            u("Library/Containers/com.foo/Data/Library/Caches/x"),       // 去掉：com.foo 的容器
            u("Library/Containers/com.foobar/Data/Library/Caches/x"),    // 留着
            u("Library/Caches/com.fo/x"),                                // 留着
            u("library/caches/Com.Foo/y"),                               // 去掉：Library/Caches 的大小写
        ]
        let item = CleanItem(ruleID: "caches.other", title: "t", category: .systemCache, safety: .safe, action: .trash,
                             paths: paths, consequence: "")
        let kept = item.droppingCachesOfRunningApps(bundleIDs: ["com.foo"], names: []).paths.map(\.path)
        #expect(kept == [u("Library/Caches/com.foobar"), u("Library/Caches/com.foobar/sub"),
                         u("Library/Containers/com.foobar/Data/Library/Caches/x"), u("Library/Caches/com.fo/x")].map(\.path))
    }

    /// 应用名只和最外面的 Library/Caches/<名字> 比：开着叫 "Code" 的应用（VS Code）不会让 com.other.tool 拆出来、
    /// 碰巧叫 Code 的一块被去掉；Caches/Code 本身和它拆出来的块照样去掉。认不出主人的路径拿不准，名字对得上就去掉。
    @Test func runningAppNameOnlyMatchesTheTopLevelCacheFolder() {
        let piece = URL(filePath: "/Users/qa/Library/Caches/com.other.tool/Code")
        let own = URL(filePath: "/Users/qa/Library/Caches/Code")
        let ownPiece = URL(filePath: "/Users/qa/Library/Caches/Code/ok")
        let inContainer = URL(filePath: "/Users/qa/Library/Containers/com.other.tool/Data/Library/Caches/Code")
        let unowned = URL(filePath: "/Users/qa/.cache/Code")
        let item = CleanItem(ruleID: "caches.other", title: "t", category: .systemCache, safety: .safe, action: .trash,
                             paths: [piece, own, ownPiece, inContainer, unowned], consequence: "")
        let kept = item.droppingCachesOfRunningApps(bundleIDs: ["com.microsoft.VSCode"], names: ["Code"]).paths
        #expect(kept == [piece, inContainer], "\(kept.map(\.path))")
    }
}
