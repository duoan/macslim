import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct StaticRulesTests {
    let chrome = "Library/Application Support/Google/Chrome"

    private func scan(_ h: TempHome) async -> ScanResult {
        await Scanner(providers: [StaticRuleProvider(rules: BuiltInRules.all)])
            .scan(env: testEnvironment(h), basePolicy: testPolicy(h))
    }

    @Test func chromeRuleCoversAllProfiles() async throws {
        let h = try TempHome()
        try h.file("\(chrome)/Default/Cache/data_1", bytes: 10_000)
        try h.file("\(chrome)/Profile 1/Cache/data_1", bytes: 10_000)
        try h.file("\(chrome)/Default/Cookies", bytes: 10_000)
        let result = await scan(h)
        let cache = try #require(result.items.first { $0.ruleID == "chrome.cache" })
        #expect(cache.paths.count == 2)
        #expect(cache.bytes >= 20_000)
        #expect(cache.safety == .safe)
        #expect(cache.ownerBundleIDs == ["com.google.Chrome"])
        #expect(!result.items.contains { $0.paths.contains { $0.lastPathComponent == "Cookies" } })
    }

    /// 开发工具的下载缓存（Mole 的清单）：每条规则都能认出它的典型位置，而且都建议清。
    @Test func developerToolCachesAreRecognized() async throws {
        let h = try TempHome()
        let dev = BuiltInRules.all.filter { $0.id.hasPrefix("dev.") }
        #expect(dev.count >= 25)
        for rule in dev {
            let sample = try #require(rule.patterns.first { !$0.contains("*") }, "\(rule.id)")
            try h.file(String(sample.dropFirst(2)) + "/x", bytes: 1_000)
        }
        let result = await scan(h)
        let found = Set(result.items.map(\.ruleID))
        for rule in dev {
            #expect(found.contains(rule.id), "\(rule.id)")
        }
        #expect(result.items.filter { $0.ruleID.hasPrefix("dev.") }.allSatisfy { $0.safety == .safe && $0.category == .developer })
    }

    /// 邮件里打开过的附件副本、播客下载的节目：都能重新得到；邮件本身、聊天记录、自己导入的歌不碰。
    @Test func mailAttachmentCopiesAndPodcastDownloads() async throws {
        let h = try TempHome()
        let mail = "Library/Containers/com.apple.mail/Data/Library/Mail Downloads"
        let pods = "Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Library/Cache"
        try h.file("\(mail)/A1B2/report.pdf", bytes: 10_000)
        try h.file("\(pods)/E1.mp3", bytes: 10_000)
        try h.file("\(pods)/E2.m4a", bytes: 10_000)
        try h.file("\(pods)/../Documents/MTLibrary.sqlite", bytes: 10_000)
        try h.file("Library/Mail/V10/INBOX.mbox/1.emlx", bytes: 10_000)
        try h.file("Music/Music/Media.localized/Music/A/song.mp3", bytes: 10_000)
        let result = await scan(h)
        let m = try #require(result.items.first { $0.ruleID == "mail.downloads" })
        #expect(m.paths.map(\.lastPathComponent) == ["A1B2"])
        #expect(m.safety == .safe)
        #expect(m.ownerBundleIDs == ["com.apple.mail"])
        let p = try #require(result.items.first { $0.ruleID == "podcasts.downloads" })
        #expect(p.paths.map(\.lastPathComponent).sorted() == ["E1.mp3", "E2.m4a"])
        #expect(p.ownerBundleIDs == ["com.apple.podcasts"])
        #expect(!result.items.contains { $0.paths.contains { $0.pathExtension == "emlx" || $0.path.contains("/Music/Music/") } })
    }

    @Test func serviceWorkerCacheIsItsOwnItem() async throws {
        let h = try TempHome()
        try h.file("\(chrome)/Default/Service Worker/CacheStorage/abc/1", bytes: 10_000)
        try h.file("\(chrome)/Default/Service Worker/Database/LOG", bytes: 10_000)
        let sw = try #require(await scan(h).items.first { $0.ruleID == "chrome.serviceWorker" })
        #expect(paths(sw.paths) == [h.url("\(chrome)/Default/Service Worker/CacheStorage").path])
    }

    @Test func contentsTargetListsChildren() async throws {
        let h = try TempHome()
        try h.file("Library/Developer/Xcode/DerivedData/A/x", bytes: 10_000)
        try h.file("Library/Developer/Xcode/DerivedData/B/x", bytes: 10_000)
        let dd = try #require(await scan(h).items.first { $0.ruleID == "xcode.derivedData" })
        #expect(paths(dd.paths) == [h.url("Library/Developer/Xcode/DerivedData/A").path,
                                    h.url("Library/Developer/Xcode/DerivedData/B").path])
    }

    @Test func reviewRulesAreNotSafe() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img", bytes: 10_000)
        try h.file("\(chrome)/OptGuideOnDeviceModel/weights.bin", bytes: 10_000)
        let items = await scan(h).items
        #expect(items.first { $0.ruleID == "claude.vmBundles" }?.safety == .review)
        #expect(items.first { $0.ruleID == "chrome.onDeviceModel" }?.safety == .review)
    }

    @Test func ruleIDsAreUnique() {
        let ids = BuiltInRules.all.map(\.id)
        #expect(Set(ids).count == ids.count)
    }
}

@Suite struct CommandRunnerTests {
    @Test func capturesStdoutAndStatus() async throws {
        let out = try await ProcessCommandRunner().run(ShellCommand(executable: "/bin/echo", arguments: ["hi"]))
        #expect(out.status == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "hi\n")
    }

    @Test func capturesStderrAndFailureStatus() async throws {
        let out = try await ProcessCommandRunner().run(
            ShellCommand(executable: "/bin/sh", arguments: ["-c", "echo oops >&2; exit 3"]))
        #expect(out.status == 3)
        #expect(String(decoding: out.stderr, as: UTF8.self) == "oops\n")
    }
}

/// 审查 I6：造测试家目录的脚本不能把随便一个文件夹整个删掉。
@Suite struct FixtureScriptTests {
    private let script = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "scripts/make-fixture-home.sh").path

    private func run(_ dir: URL) async throws -> Int32 {
        try await ProcessCommandRunner().run(ShellCommand(executable: "/bin/bash", arguments: [script, dir.path])).status
    }

    @Test func refusesFolderItDidNotMake() async throws {
        let h = try TempHome()
        let precious = try h.file("Desktop/precious.txt", bytes: 100)
        #expect(try await run(h.url("Desktop")) != 0)
        #expect(FileSystem.lexists(precious))
    }

    @Test func rebuildsItsOwnFixture() async throws {
        let h = try TempHome()
        let dir = h.url("fixture")
        #expect(try await run(dir) == 0)
        #expect(try await run(dir) == 0)
        #expect(FileSystem.lexists(dir.appending(path: "Library")))
    }
}
