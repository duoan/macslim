import Foundation
import Testing
@testable import DeepCleanCore

/// 临时目录的另一种写法：/var/… 和 /private/var/… 是同一个地方。
func otherSpelling(of path: String) -> String {
    path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : "/private" + path
}

@Suite struct AppEnvironmentTests {
    /// 改名成 MacSlim 以后：旧的"Deep Clean"数据文件夹（清理记录、备份）原样搬过来，恢复功能还能用。
    @Test func oldDataFolderMovesToNewName() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Deep Clean/history.jsonl", bytes: 10)
        AppEnvironment.migrateSupportDirectory(home: h.root)
        #expect(FileManager.default.fileExists(atPath: h.url("Library/Application Support/MacSlim/history.jsonl").path))
        #expect(!FileManager.default.fileExists(atPath: h.url("Library/Application Support/Deep Clean").path))
        #expect(try AppEnvironment.make(processEnvironment: ["DEEPCLEAN_HOME": h.root.path]).supportDirectory.lastPathComponent == "MacSlim")
    }

    /// 新文件夹已经有了：旧的不动，绝不覆盖。
    @Test func existingNewDataFolderIsNeverOverwritten() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Deep Clean/history.jsonl", bytes: 10)
        try h.file("Library/Application Support/MacSlim/history.jsonl", bytes: 20)
        AppEnvironment.migrateSupportDirectory(home: h.root)
        #expect(FileManager.default.fileExists(atPath: h.url("Library/Application Support/Deep Clean/history.jsonl").path))
        #expect((try? Data(contentsOf: h.url("Library/Application Support/MacSlim/history.jsonl")))?.count == 20)
    }

    /// 拍截图用的演示家目录（scripts/make-demo-home.sh 造的，有 .macslim-demo 标记）：界面上不显示"测试家目录"，
    /// 其他照旧是测试家目录（假的废纸篓、不跑命令）。
    @Test func demoHomeIsStillAFixture() throws {
        let h = try TempHome()
        try h.file("Library/.macslim-demo")
        let env = try AppEnvironment.make(processEnvironment: ["DEEPCLEAN_HOME": h.root.path])
        #expect(env.isFixture)
        #expect(env.isDemo)
        #expect(env.trasher is DirectoryTrasher)
        // 演示要和真的一样：大文件用真实的标准（测试家目录为了小文件把标准调低了）
        #expect(env.largeFileCriteria.minBytes == LargeFileCriteria().minBytes)
    }

    /// 界面上的路径：家目录里的写成 ~/…（演示和测试家目录也一样），别的原样。
    @Test func displayPathShortensTheHomeFolder() throws {
        let h = try TempHome()
        let env = try AppEnvironment.make(processEnvironment: ["DEEPCLEAN_HOME": h.root.path])
        #expect(env.displayPath(h.url("Applications/Code.app")) == "~/Applications/Code.app")
        #expect(env.displayPath(URL(filePath: "/Applications/Code.app")) == "/Applications/Code.app")
    }

    /// 符号链接显示它自己的路径（移到废纸篓的是它），不是它指向的地方；
    /// 家目录写成 /var/… 还是 /private/var/… 都缩成 ~。
    @Test func displayPathShowsTheSymlinkItself() throws {
        let h = try TempHome()
        let link = try h.symlink("Library/Caches/thesis-link", to: try h.dir("Documents/Thesis"))
        let env = try AppEnvironment.make(processEnvironment: ["DEEPCLEAN_HOME": h.root.path])
        #expect(env.displayPath(link) == "~/Library/Caches/thesis-link")
        #expect(env.displayPath(h.url("Documents/Thesis")) == "~/Documents/Thesis")
        let other = URL(filePath: otherSpelling(of: h.root.path) + "/Library/Caches/thesis-link")
        #expect(env.displayPath(other) == "~/Library/Caches/thesis-link")
    }

    @Test func fixtureHomeUsesDirectoryTrasherAndNoCommands() async throws {
        let h = try TempHome()
        let env = try AppEnvironment.make(processEnvironment: ["DEEPCLEAN_HOME": h.root.path])
        #expect(env.isFixture)
        #expect(env.home.path == h.root.path)
        #expect(env.trashDirectory.path == h.url(".Trash").path)
        #expect(env.trasher is DirectoryTrasher)
        #expect(await env.history.fileURL.path.hasPrefix(h.root.path))
        #expect(paths(env.scanEnvironment.applicationsDirs) == [h.url("Applications").path])
        #expect(!env.scanner.providerIDs.contains("simulators"))
        // 测试家目录里绝不跑 brew / conda / docker：它们清的是真实系统
        #expect(!env.scanner.providerIDs.contains("devToolCommands"))
        #expect(!env.isDemo)
        #expect(env.policy.permits(h.url("Applications/Foo.app"), origin: .uninstall))
        #expect(!env.policy.permits(URL(filePath: "/Applications/Safari.app"), origin: .uninstall))
        #expect(env.largeFileCriteria.minBytes == 1_000_000)
        #expect(env.largeFileCriteria.staleMinBytes == 500_000)
    }

    @Test func liveUsesRealHomeAndSystemTrash() async throws {
        // 不迁移：测试不能动真实家目录里的文件夹（其余只是读）
        let env = try AppEnvironment.make(processEnvironment: [:], migrate: { _ in })
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(!env.isFixture)
        #expect(env.home.path == home.path)
        #expect(env.trashDirectory.path == home.appending(path: ".Trash").path)
        #expect(env.trasher is SystemTrasher)
        #expect(env.scanner.providerIDs.contains("simulators"))
        #expect(await env.history.fileURL.path == HistoryStore.defaultURL(home: home).path)
        #expect(env.largeFileCriteria.minBytes == 500_000_000)
    }

    /// 空间地图从整个磁盘开始；测试家目录还是从家目录开始，免得量到真实磁盘。
    @Test func diskMapStartsAtTheDiskRoot() throws {
        let h = try TempHome()
        let fixture = try AppEnvironment.make(processEnvironment: ["DEEPCLEAN_HOME": h.root.path])
        #expect(fixture.diskMapRoot == fixture.home)
        // 真实环境不在测试里构造（会碰真实家目录），只测规则本身
        #expect(AppEnvironment.diskMapRoot(home: h.root, isFixture: false).path == "/")
    }
}
