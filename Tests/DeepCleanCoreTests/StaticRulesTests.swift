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
            let sample = rule.patterns[0].replacingOccurrences(of: "*", with: "x")
            try h.file(String(sample.dropFirst(2)) + "/x", bytes: 1_000)
        }
        let result = await scan(h)
        let found = Set(result.items.map(\.ruleID))
        for rule in dev {
            #expect(found.contains(rule.id), "\(rule.id)")
        }
        // 审查 I6：Maven 本地仓库里有 mvn install 装的自己的包、Yarn PnP 项目直接从全局缓存加载：不默认勾
        let notTicked: Set<String> = ["dev.maven", "dev.yarnBerry"]
        #expect(result.items.filter { $0.ruleID.hasPrefix("dev.") }
            .allSatisfy { $0.safety == (notTicked.contains($0.ruleID) ? .review : .safe) && $0.category == .developer })
    }

    /// 审查 小问题 5：Deno 的 location_data 里是 localStorage 和 Deno KV 数据库；Playwright MCP 的浏览器资料里是登录状态。
    @Test func developerDataInsideCachesStays() async throws {
        let h = try TempHome()
        try h.file("Library/Caches/deno/location_data/abc/local_storage", bytes: 1_000)
        try h.file("Library/Caches/deno/remote/https/x", bytes: 1_000)
        try h.file("Library/Caches/ms-playwright/mcp-chrome-profile/Cookies", bytes: 1_000)
        try h.file("Library/Caches/ms-playwright/chromium-1140/x", bytes: 1_000)
        // 用完整的扫描（包括按文件夹兜底的缓存规则），确认没有别的规则把整个文件夹拿走
        let result = await Scanner.live(includeCommands: false).scan(env: testEnvironment(h, fda: true), basePolicy: testPolicy(h))
        let paths = result.items.flatMap(\.paths).map { $0.path }
        #expect(paths.contains { $0.hasSuffix("deno/remote") })
        #expect(paths.contains { $0.hasSuffix("ms-playwright/chromium-1140") })
        #expect(!paths.contains { $0.contains("location_data") || $0.contains("mcp-chrome-profile") || $0.hasSuffix("/deno")
                                   || $0.hasSuffix("/ms-playwright") })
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
        // 审查 I4：在邮件里打开附件、改了再存，改过的版本只在这里：不默认勾
        #expect(m.safety == .review)
        #expect(m.ownerBundleIDs == ["com.apple.mail"])
        let p = try #require(result.items.first { $0.ruleID == "podcasts.downloads" })
        #expect(p.paths.map(\.lastPathComponent).sorted() == ["E1.mp3", "E2.m4a"])
        #expect(p.ownerBundleIDs == ["com.apple.podcasts"])
        #expect(!result.items.contains { $0.paths.contains { $0.pathExtension == "emlx" || $0.path.contains("/Music/Music/") } })
    }

    /// 信息的附件：聊天记录（chat.db）永远不动，附件可以清但不默认勾；预览缩略图放心清。
    @Test func messagesAttachmentsAreOfferedButChatsAreNot() async throws {
        let h = try TempHome()
        try h.file("Library/Messages/Attachments/0a/10/AB-CD/IMG_0001.HEIC", bytes: 10_000)
        try h.file("Library/Messages/Attachments/ff/02/EF-01/video.mov", bytes: 10_000)
        try h.file("Library/Messages/Caches/Previews/Attachments/0a/preview.png", bytes: 10_000)
        try h.file("Library/Messages/chat.db", bytes: 10_000)
        try h.file("Library/Messages/chat.db-wal", bytes: 10_000)
        let result = await scan(h)
        let a = try #require(result.items.first { $0.ruleID == "messages.attachments" })
        #expect(a.paths.map(\.lastPathComponent).sorted() == ["0a", "ff"])
        #expect(a.safety == .review)
        #expect(a.ownerBundleIDs == ["com.apple.MobileSMS"])
        let previews = try #require(result.items.first { $0.ruleID == "messages.previews" })
        #expect(previews.safety == .safe)
        #expect(!result.items.contains { $0.paths.contains { $0.lastPathComponent.hasPrefix("chat.db") } })
    }

    /// 音乐：Apple Music 离线下载的歌（订阅期间能重新下载）不默认勾；自己导入的歌永远不碰。
    /// iTunes 时代留下的旧资料库备份、同步过的 iOS 应用安装包放心清。
    @Test func musicDownloadsAndOldITunesLeftovers() async throws {
        let h = try TempHome()
        try h.file("Music/Music/Media.localized/Apple Music/Artist/Album/01 Song.m4p", bytes: 10_000)
        try h.file("Music/Music/Media.localized/Music/Me/Demo/01 Mine.mp3", bytes: 10_000)
        try h.file("Music/Music/Music Library.musiclibrary/Library.musicdb", bytes: 10_000)
        try h.file("Music/iTunes/Previous iTunes Libraries/iTunes Library 2019-01-01.itl", bytes: 10_000)
        try h.file("Music/iTunes/iTunes Media/Mobile Applications/Game 1.0.ipa", bytes: 10_000)
        let result = await scan(h)
        let am = try #require(result.items.first { $0.ruleID == "music.appleMusicDownloads" })
        #expect(am.paths.map(\.lastPathComponent) == ["Artist"])
        #expect(am.safety == .review)
        #expect(am.ownerBundleIDs == ["com.apple.Music"])
        #expect(try #require(result.items.first { $0.ruleID == "music.previousLibraries" }).safety == .safe)
        #expect(try #require(result.items.first { $0.ruleID == "music.oldIOSApps" }).safety == .safe)
        #expect(!result.items.contains { $0.paths.contains { $0.path.contains("Media.localized/Music") || $0.path.contains("musiclibrary") } })
    }

    /// iPhone、iPad：系统更新包（.ipsw）放心清；本地备份可能是唯一的一份，不默认勾。
    @Test func iPhoneFirmwareAndBackups() async throws {
        let h = try TempHome()
        try h.file("Library/iTunes/iPhone Software Updates/iPhone_18.2_Restore.ipsw", bytes: 10_000)
        try h.file("Library/iTunes/iPad Software Updates/iPad_18.2_Restore.ipsw", bytes: 10_000)
        try h.file("Library/Application Support/MobileSync/Backup/00008110-ABC/Manifest.db", bytes: 10_000)
        let result = await scan(h)
        let fw = try #require(result.items.first { $0.ruleID == "ios.firmware" })
        #expect(fw.paths.count == 2)
        #expect(fw.safety == .safe)
        let backups = try #require(result.items.first { $0.ruleID == "ios.backups" })
        #expect(backups.paths.map(\.lastPathComponent) == ["00008110-ABC"])
        #expect(backups.safety == .review)
    }

    @Test func podcastVideoEpisodesToo() async throws {
        let h = try TempHome()
        let pods = "Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Library/Cache"
        try h.file("\(pods)/E3.mp4", bytes: 10_000)
        try h.file("\(pods)/E4.m4v", bytes: 10_000)
        let p = try #require(await scan(h).items.first { $0.ruleID == "podcasts.downloads" })
        #expect(p.paths.map(\.lastPathComponent).sorted() == ["E3.mp4", "E4.m4v"])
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
