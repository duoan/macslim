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

    @Test func appleAndUnknownCachesAreReview() async throws {
        let h = try TempHome()
        try h.dir("Library/Caches/com.apple.helpd")
        try h.dir("Library/Caches/randomthing")
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h, apps: [helpd]))
        #expect(out.items.count == 2)
        for i in out.items {
            #expect(i.safety == .review)
            #expect(i.consequence == "无法确定属于哪个应用，请自行判断")
        }
        #expect(Set(out.items.map(\.title)) == ["com.apple.helpd", "randomthing"])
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

    @Test func dotCacheFoldersAreReview() async throws {
        let h = try TempHome()
        try h.dir(".cache/codex-runtimes")
        try h.file(".cache/.DS_Store")
        let out = try await LibraryCachesProvider().items(in: testEnvironment(h))
        let i = try #require(out.items.first { $0.ruleID == "dotcache.codex-runtimes" })
        #expect(out.items.count == 1)
        #expect(i.safety == .review)
        #expect(i.category == .developer)
        #expect(i.title == "~/.cache/codex-runtimes")
        #expect(i.consequence == "通常是工具的下载缓存或模型，删除后会重新下载")
    }
}
