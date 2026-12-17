import Foundation
import Testing
@testable import DeepCleanCore

/// 不肯退出的应用（比如邮件里有没发完的邮件）。
final class StubbornQuitter: AppQuitting, @unchecked Sendable {
    func isRunning(_ bundleID: String) -> Bool { true }
    func quit(_ bundleID: String) async -> Bool { false }
    func relaunch(_ bundleID: String) {}
}

/// 苹果自带应用（邮件、信息、音乐、播客、视频）删不掉，但它们在这台 Mac 上的数据可以一键删掉。
@Suite struct AppleAppDataTests {
    let podcasts = "Library/Group Containers/243LU875E5.groups.com.apple.podcasts"

    private func cleaner(_ h: TempHome) -> Cleaner {
        Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                history: HistoryStore(fileURL: h.url("h.jsonl")), runningApps: FakeRunningApps(),
                commandRunner: FakeCommandRunner())
    }

    private func fill(_ h: TempHome) throws {
        try h.file("Library/Mail/V10/ACCOUNT/INBOX.mbox/1.emlx", bytes: 40_000)
        try h.file("Library/Mail/V10/MailData/Envelope Index", bytes: 10_000)
        try h.file("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/A/report.pdf", bytes: 10_000)
        try h.file("Library/Messages/chat.db", bytes: 20_000)
        try h.file("Library/Messages/Attachments/0a/IMG.HEIC", bytes: 20_000)
        try h.file("Music/Music/Media.localized/Music/Me/song.mp3", bytes: 30_000)
        try h.file("\(podcasts)/Documents/MTLibrary.sqlite", bytes: 10_000)
        try h.file("\(podcasts)/Library/Cache/E1.mp3", bytes: 10_000)
        try h.file("\(podcasts)/.com.apple.containermanagerd.metadata.plist", bytes: 1_000)
        try h.file("Library/Keychains/login.keychain-db", bytes: 10_000)
    }

    @Test func listsEachAppleAppWithItsData() throws {
        let h = try TempHome()
        try fill(h)
        let apps = AppleApps.scan(home: h.root)
        #expect(apps.map(\.id) == ["com.apple.mail", "com.apple.MobileSMS", "com.apple.Music", "com.apple.podcasts"])
        let mail = try #require(apps.first)
        #expect(mail.bytes >= 60_000)
        #expect(mail.paths.contains(h.url("Library/Mail/V10")))
        let pods = try #require(apps.first { $0.id == "com.apple.podcasts" })
        // 容器的元数据（隐藏文件）留着，系统靠它认出这个容器
        #expect(!pods.paths.contains { $0.lastPathComponent.hasPrefix(".") })
        // 没有数据的应用（视频）不列
        #expect(!apps.contains { $0.id == "com.apple.TV" })
    }

    /// 用户明确点了"删除邮件的数据"才能删邮件；手动选、扫描规则都还是删不掉；钥匙串什么时候都删不掉。
    @Test func onlyAnExplicitAppDataDeleteMayTouchMail() throws {
        let h = try TempHome()
        let policy = testPolicy(h)
        #expect(policy.permits(h.url("Library/Mail/V10"), origin: .appData))
        #expect(policy.permits(h.url("Library/Messages/chat.db"), origin: .appData))
        #expect(!policy.permits(h.url("Library/Mail/V10"), origin: .manual))
        #expect(!policy.permits(h.url("Library/Mail"), origin: .appData))
        #expect(!policy.permits(h.url("Library/Keychains/login.keychain-db"), origin: .appData))
        #expect(policy.protection(of: h.url("Library/Mail/V10")) == .hard)
    }

    @Test func quitsTheAppThenMovesItsDataToTheTrash() async throws {
        let h = try TempHome()
        try fill(h)
        let mail = try #require(AppleApps.scan(home: h.root).first { $0.id == "com.apple.mail" })
        let quitter = SetQuitter(running: ["com.apple.mail"])
        let result = await AppleApps.remove(mail, quitter: quitter, cleaner: cleaner(h))
        guard case .done(let freed, let failed) = result else { Issue.record("没删：\(result)"); return }
        #expect(freed >= 60_000)
        #expect(failed.isEmpty)
        #expect(quitter.quitCalls == ["com.apple.mail"])
        // 删完不重新打开邮件，不然它马上又开始下载
        #expect(quitter.relaunched.isEmpty)
        #expect(!FileSystem.lexists(h.url("Library/Mail/V10")))
        #expect(FileSystem.lexists(h.url("Library/Mail")))
        #expect(FileSystem.lexists(h.url("Library/Messages/chat.db")))
        #expect(FileSystem.lexists(h.url("Library/Keychains/login.keychain-db")))
    }

    /// QA #2：有一部分路径没能移到废纸篓（没权限），要把这些路径报出来，不能当作全删了。
    @Test func pathsThatCouldNotBeMovedAreReported() async throws {
        let h = try TempHome()
        try h.file("Music/Music/Media.localized/Music/a.m4a", bytes: 20_000)
        let stuck = try h.file("Library/Caches/com.apple.Music/SubscriptionPlayCache/blob", bytes: 20_000)
        try h.chmod("Library/Caches/com.apple.Music", 0o555)
        let music = try #require(AppleApps.scan(home: h.root).first { $0.id == "com.apple.Music" })
        let result = await AppleApps.remove(music, quitter: SetQuitter(running: []), cleaner: cleaner(h))
        guard case .done(let freed, let failed) = result else { Issue.record("没删：\(result)"); return }
        #expect(FileSystem.lexists(stuck))
        #expect(!FileSystem.lexists(h.url("Music/Music")))
        #expect(freed >= 20_000)
        #expect(failed.count == 1)
        #expect(failed.first?.contains("com.apple.Music/SubscriptionPlayCache") == true)
    }

    /// QA #2：退出应用的和清理时检查的不是同一个来源（假家目录里退出是空操作），应用还开着就说还开着，不说"受保护"。
    @Test func aRunningAppIsNotReportedAsProtected() async throws {
        let h = try TempHome()
        try fill(h)
        let mail = try #require(AppleApps.scan(home: h.root).first { $0.id == "com.apple.mail" })
        let running = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: HistoryStore(fileURL: h.url("h.jsonl")),
                              runningApps: FakeRunningApps(ids: ["com.apple.mail"]), commandRunner: FakeCommandRunner())
        let result = await AppleApps.remove(mail, quitter: SetQuitter(running: []), cleaner: running)
        guard case .done(let freed, let failed) = result else { Issue.record("\(result)"); return }
        #expect(freed == 0)
        #expect(failed == ["邮件正在运行，没有删"])
        #expect(FileSystem.lexists(h.url("Library/Mail/V10")))
    }

    @Test func nothingIsDeletedWhenTheAppWontQuit() async throws {
        let h = try TempHome()
        try fill(h)
        let mail = try #require(AppleApps.scan(home: h.root).first { $0.id == "com.apple.mail" })
        let result = await AppleApps.remove(mail, quitter: StubbornQuitter(), cleaner: cleaner(h))
        guard case .stillRunning = result else { Issue.record("应该什么都不删：\(result)"); return }
        #expect(FileSystem.lexists(h.url("Library/Mail/V10")))
    }

    /// 清理记录里的标题和横幅一样写"音乐的数据"，中间没有空格。
    @Test func itemTitleHasNoStraySpace() throws {
        let h = try TempHome()
        try fill(h)
        let music = try #require(AppleApps.scan(home: h.root).first { $0.id == "com.apple.Music" })
        #expect(music.item.title == "音乐的数据")
    }
}
