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

    @Test func nothingIsDeletedWhenTheAppWontQuit() async throws {
        let h = try TempHome()
        try fill(h)
        let mail = try #require(AppleApps.scan(home: h.root).first { $0.id == "com.apple.mail" })
        let result = await AppleApps.remove(mail, quitter: StubbornQuitter(), cleaner: cleaner(h))
        guard case .stillRunning = result else { Issue.record("应该什么都不删：\(result)"); return }
        #expect(FileSystem.lexists(h.url("Library/Mail/V10")))
    }
}
