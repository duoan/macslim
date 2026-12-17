import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct ProtectionPolicyTests {
    let h: TempHome
    let policy: ProtectionPolicy
    let chrome = "Library/Application Support/Google/Chrome"

    init() throws {
        h = try TempHome()
        policy = ProtectionPolicy(home: h.root, applicationsDirs: [h.url("Applications"), h.url("SysApps")])
    }

    @Test func hardSubtreesRefuseEvenManual() {
        let keychain = h.url("Library/Keychains/login.keychain-db")
        #expect(policy.protection(of: keychain) == .hard)
        #expect(!policy.permits(keychain, origin: .manual))
        #expect(!policy.permits(keychain, origin: .uninstall))
        #expect(policy.protection(of: h.url("Library/Mail/V10/x")) == .hard)
        #expect(policy.protection(of: h.url("Library/Messages/chat.db")) == .hard)
        #expect(policy.protection(of: h.url("Library/Mobile Documents/com~apple~CloudDocs/a.txt")) == .hard)
    }

    /// 信息：聊天记录和整个文件夹删不掉；附件和预览缩略图里面的东西可以清。
    @Test func messagesAttachmentsAreNotHard() {
        #expect(policy.protection(within: h.url("Library/Messages")) == .hard)
        #expect(policy.protection(of: h.url("Library/Messages/Attachments")) == .hard)
        #expect(policy.protection(of: h.url("Library/Messages/Archive/x")) == .hard)
        #expect(policy.protection(within: h.url("Library/Messages/Attachments/0a")) == .none)
        #expect(policy.protection(within: h.url("Library/Messages/Caches/Previews")) == .none)
        #expect(policy.permits(h.url("Library/Messages/Attachments/0a"), origin: .rule))
    }

    @Test func topLevelFolderItselfHardContentsNot() {
        #expect(policy.protection(of: h.root) == .hard)
        #expect(policy.protection(of: h.url("Documents")) == .hard)
        #expect(policy.protection(of: h.url("Documents/a.txt")) == .soft)
        #expect(policy.protection(of: h.url("Library")) == .hard)
        #expect(policy.protection(of: h.url("Library/Caches")) == .hard)
        #expect(policy.protection(of: h.url("Library/Caches/com.x")) == .none)
        #expect(policy.protection(of: h.url("Downloads")) == .hard)
        #expect(policy.protection(of: h.url("Downloads/old.dmg")) == .none)
        #expect(policy.protection(of: h.url(".Trash")) == .hard)
    }

    @Test func photosLibraryIsHard() {
        #expect(policy.protection(of: h.url("Pictures/Photos Library.photoslibrary/database/x")) == .hard)
        #expect(policy.protection(of: h.url("Pictures/Photos Library.photoslibrary")) == .hard)
        #expect(policy.protection(of: h.url("Pictures/holiday.jpg")) == .soft)
    }

    @Test func chromeUserDataSoftCacheNot() {
        #expect(policy.protection(of: h.url("\(chrome)/Profile 1/Cookies")) == .soft)
        #expect(policy.protection(of: h.url("\(chrome)/Default/History-journal")) == .soft)
        #expect(policy.protection(of: h.url("\(chrome)/Default/Local Storage/leveldb/1.log")) == .soft)
        #expect(policy.protection(of: h.url("\(chrome)/Default/Cache")) == .none)
        #expect(policy.protection(of: h.url("\(chrome)/OptGuideOnDeviceModel")) == .none)
        #expect(policy.protection(of: h.url("Library/Application Support/LarkShell/sdk_storage/db")) == .soft)
        #expect(policy.protection(of: h.url("Library/Application Support/LarkShell/aha")) == .soft)
        #expect(policy.protection(of: h.url("Library/Application Support/LarkShell/update/update.noindex")) == .none)
        #expect(policy.protection(of: h.url("Projects/app/main.swift")) == .soft)
    }

    @Test func softBlocksRuleAllowsManualUninstall() {
        let cookies = h.url("\(chrome)/Default/Cookies")
        #expect(!policy.permits(cookies, origin: .rule))
        #expect(policy.permits(cookies, origin: .manual))
        #expect(policy.permits(cookies, origin: .uninstall))
        let cache = h.url("\(chrome)/Default/Cache")
        #expect(policy.permits(cache, origin: .rule))
    }

    @Test func outsideAllowedRootsRefused() {
        let system = URL(filePath: "/System/Library/x")
        for origin in [DeleteOrigin.rule, .manual, .uninstall] {
            #expect(!policy.permits(system, origin: origin))
        }
        #expect(policy.permits(h.url("Applications/Foo.app"), origin: .uninstall))
        #expect(policy.permits(h.url("SysApps/Foo.app"), origin: .uninstall))
        #expect(!policy.permits(h.url("Applications"), origin: .uninstall))
        #expect(!policy.permits(h.url("SysApps"), origin: .uninstall))
        #expect(!policy.isWithinAllowedRoots(h.root))
        #expect(policy.isWithinAllowedRoots(h.url("Library/Caches/x")))
    }

    @Test func extraSoftPathsApply() {
        let current = h.url("Library/Application Support/JetBrains/PyCharm2026.3")
        #expect(policy.protection(of: current.appending(path: "options")) == .none)
        let p = policy.adding(softPaths: [current])
        #expect(p.protection(of: current) == .soft)
        #expect(p.protection(of: current.appending(path: "options/ide.xml")) == .soft)
        #expect(!p.permits(current, origin: .rule))
    }

    /// 保护名单是"家目录 + 相对路径"拼出来的，带 * 的段按通配符比。家目录名字里有 [、*、? 时（测试用的
    /// DEEPCLEAN_HOME=/tmp/qa[1]）要按字面比，不能变成通配符，否则钥匙串、文稿就不受保护了。
    @Test func homeWithGlobCharactersKeepsProtection() throws {
        for name in ["qa[1]", "a*b", "what?", "x[!a]\\y"] {
            let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appending(path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: base) }
            try FileManager.default.createDirectory(at: base.appending(path: "Library/Keychains"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: base.appending(path: "Library/Application Support/Google/Chrome/Default/History"),
                                                    withIntermediateDirectories: true)
            let policy = ProtectionPolicy(home: base, applicationsDirs: [base.appending(path: "Applications")],
                                          extraSoftPaths: [base.appending(path: "Library/Application Support/JetBrains/PyCharm2026.3")])
            #expect(policy.protection(of: base.appending(path: "Library/Keychains/login.keychain-db")) == .hard, "\(name)")
            #expect(!policy.permits(base.appending(path: "Library/Keychains"), origin: .manual), "\(name)")
            #expect(!policy.permits(base.appending(path: "Documents"), origin: .manual), "\(name)")
            #expect(!policy.permits(base.appending(path: "Applications"), origin: .manual), "\(name)")
            #expect(policy.protection(within: base.appending(path: "Library/Application Support/Google")) == .soft, "\(name)")
            #expect(policy.protection(of: base.appending(path: "Library/Application Support/JetBrains/PyCharm2026.3/x")) == .soft,
                    "\(name)")
            #expect(policy.protection(of: base.appending(path: "Library/Caches/x")) == .none, "\(name)")
        }
    }

    @Test func dotDotIsNormalized() {
        #expect(policy.protection(of: h.url("Library/Caches/../Keychains/x")) == .hard)
        #expect(!policy.permits(h.url("Library/Caches/../../Library"), origin: .manual))
    }

    /// 家目录的路径里有 [ ] * ? \ 这些通配符：按字面比，名单里的东西照样受保护，长得像的别的文件夹不受影响。
    @Test func homeWithGlobCharactersIsMatchedLiterally() throws {
        let base = try TempHome()
        let home = try base.dir("we[ir]d*h?me\\x")
        let policy = ProtectionPolicy(home: home, applicationsDirs: [home.appending(path: "Applications")])
        try FileManager.default.createDirectory(at: home.appending(path: "Library/Keychains"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appending(path: "Documents/notes"), withIntermediateDirectories: true)
        #expect(policy.protection(of: home.appending(path: "Library/Keychains/login.keychain-db")) == .hard)
        #expect(policy.protection(of: home.appending(path: "Library")) == .hard)
        #expect(policy.protection(of: home.appending(path: "Documents/notes")) == .soft)
        #expect(policy.protection(within: base.root) == .hard)
        #expect(policy.isWithinAllowedRoots(home.appending(path: "Library/Caches/x")))
        // 没转义的 "we[ir]d*h?me\x" 会匹配上的兄弟文件夹不能当成家目录
        let sibling = try base.dir("wedXXhome\\x")
        try FileManager.default.createDirectory(at: sibling.appending(path: "Library/Keychains"), withIntermediateDirectories: true)
        #expect(policy.protection(of: sibling.appending(path: "Library/Keychains/login.keychain-db")) == .none)
        #expect(policy.protectedChildren(within: home.appending(path: "Library")).contains("Keychains"))
    }

    /// 能重建的产物不受保护只算项目里的：放代码的地方（~/Projects/<项目>/…）或者旁边有项目标记文件（package.json）的。
    /// Chrome 扩展的数据受保护（Chrome/*/Extensions），扩展自带的 node_modules 照旧受保护，规则不能清；
    /// 桌面上没有项目标记的 node_modules 也一样。
    @Test func artifactExemptionOnlyAppliesInsideProjects() throws {
        let h = try TempHome()
        let ext = "Library/Application Support/Google/Chrome/Default/Extensions/abcdef/1.0"
        try h.file("\(ext)/manifest.json")
        try h.file("\(ext)/node_modules/lib/index.js", bytes: 1000)
        try h.file("Desktop/app/package.json")
        try h.file("Desktop/app/node_modules/lib/index.js")
        try h.file("Desktop/loose/node_modules/lib/index.js")
        try h.file("Projects/app/src/__pycache__/m.pyc")
        let policy = testPolicy(h)
        #expect(policy.protection(of: h.url("\(ext)/manifest.json")) == .soft)
        #expect(!policy.permits(h.url("\(ext)/node_modules/lib"), origin: .rule), "extension files permitted for rules")
        #expect(!policy.permits(h.url("\(ext)/node_modules"), origin: .rule))
        #expect(policy.permits(h.url("Desktop/app/node_modules/lib"), origin: .rule))
        #expect(!policy.permits(h.url("Desktop/loose/node_modules/lib"), origin: .rule))
        #expect(policy.permits(h.url("Projects/app/src/__pycache__"), origin: .rule))
        #expect(policy.protection(of: h.url("Projects/app/src")) == .soft)
    }
}

/// 审查 I2：一个文件夹里有受保护的东西，删这个文件夹就等于删了它们。
@Suite struct ContainedProtectionTests {
    let h: TempHome
    let policy: ProtectionPolicy
    init() throws {
        h = try TempHome()
        policy = testPolicy(h)
        try h.file("Library/Application Support/Google/Chrome/Default/Cookies", bytes: 100)
        try h.file("Library/Application Support/Google/Chrome/Default/Service Worker/x", bytes: 100)
        try h.file("Library/Application Support/Google/Chrome/OptGuideOnDeviceModel/weights.bin", bytes: 100)
        try h.file("Library/Application Support/LarkShell/sdk_storage/chat.db", bytes: 100)
        try h.file("Projects/app/main.swift", bytes: 100)
        try h.file("Library/Caches/foo/x", bytes: 100)
    }

    @Test func wildcardEntriesOnlyCountWhenTheyExist() {
        #expect(policy.protection(within: h.url("Library/Application Support/Google/Chrome/OptGuideOnDeviceModel")) == .none)
    }

    @Test func parentsOfProtectedDataAreProtected() {
        #expect(policy.protection(within: h.url("Library/Application Support/Google")) == .soft)
        #expect(policy.protection(within: h.url("Library/Application Support/Google/Chrome/Default")) == .soft)
        #expect(policy.protection(within: h.url("Library/Application Support/LarkShell")) == .soft)
        #expect(policy.protection(within: h.url("Projects")) == .soft)
    }

    @Test func foldersWithoutProtectedDataStayUnprotected() {
        #expect(policy.protection(within: h.url("Library/Caches/foo")) == .none)
        #expect(policy.protection(within: h.url("Library/Application Support/Google/Chrome/Default/Service Worker")) == .none)
        #expect(policy.protection(within: h.url("Library/Application Support/Google/Chrome/Default/Cookies")) == .soft)
    }

    @Test func permitsLooksInside() {
        let lark = h.url("Library/Application Support/LarkShell")
        #expect(!policy.permits(lark, origin: .rule))
        #expect(policy.permits(lark, origin: .manual))
    }

    @Test func namesWhatIsInside() {
        #expect(policy.protectedChildren(within: h.url("Library/Application Support/Google")) == ["Chrome"])
        #expect(policy.protectedChildren(within: h.url("Library/Caches")) == [])
    }
}

/// QA #2：照片图库放在家目录里哪儿都删不掉，装着照片图库的文件夹也删不掉（README 的承诺）。
@Suite struct PhotosLibraryProtectionTests {
    let h: TempHome
    let policy: ProtectionPolicy

    init() throws {
        h = try TempHome()
        policy = testPolicy(h)
        try h.file("Pictures/Photos Library.photoslibrary/database/Photos.sqlite")
        try h.file("Pictures/Archive/Family 2019.photoslibrary/database/Photos.sqlite")
        try h.file("Movies/Photos Library.photoslibrary/database/Photos.sqlite")
        try h.file("Pictures/Trips/beach.jpg")
        try h.file("Downloads/Old/a.zip")
    }

    /// 不在 ~/Pictures 下面一层的照片图库也是第一级保护，手动选也删不掉（大文件页靠 protection(of:) 显示受保护）。
    @Test func librariesAnywhereInHomeAreHard() {
        #expect(!policy.permits(h.url("Pictures/Photos Library.photoslibrary"), origin: .manual))
        #expect(!policy.permits(h.url("Pictures/Archive/Family 2019.photoslibrary"), origin: .manual))
        #expect(!policy.permits(h.url("Movies/Photos Library.photoslibrary"), origin: .manual))
        #expect(policy.protection(of: h.url("Movies/Photos Library.photoslibrary")) == .hard)
        #expect(policy.protection(of: h.url("Movies/Photos Library.photoslibrary/database/Photos.sqlite")) == .hard)
        #expect(policy.protection(of: h.url("Documents/Old.PhotosLibrary")) == .hard)
    }

    /// 删一个装着照片图库的文件夹（不管图库在多深的地方）就等于删了图库。
    @Test func foldersHoldingALibraryAreHard() throws {
        try h.file("Documents/Backup/2019/Old.photoslibrary/database/Photos.sqlite")
        // 找的时候跳过依赖和 git 仓库，旁边的图库照样找得到
        try h.file("Projects/album/node_modules/x/index.js")
        try h.file("Projects/album/.git/HEAD")
        try h.file("Projects/album/media/Album.photoslibrary/database/Photos.sqlite")
        #expect(policy.protection(within: h.url("Pictures/Archive")) == .hard)
        #expect(!policy.permits(h.url("Pictures/Archive"), origin: .manual))
        #expect(policy.protection(within: h.url("Documents/Backup")) == .hard)
        #expect(!policy.permits(h.url("Documents/Backup"), origin: .manual))
        #expect(policy.protection(within: h.url("Projects/album")) == .hard)
    }

    /// 缓存、日志、开发工具的数据和项目的依赖里也可能有图库（照片导入工具的缓存、测试用的样例图库）：装着图库的文件夹一样删不掉。
    @Test func foldersHoldingALibraryAmongCachesAndDependenciesAreHard() throws {
        try h.file("Library/Caches/com.acme.PhotoImporter/Staging/Import.photoslibrary/database/Photos.sqlite", bytes: 20_000)
        try h.file("Library/Developer/Fixtures/Sample.PhotosLibrary/database/Photos.sqlite")
        try h.file("Projects/album/package.json")
        try h.file("Projects/album/node_modules/fixtures/Sample.photoslibrary/database/Photos.sqlite", bytes: 20_000)
        for folder in ["Library/Caches/com.acme.PhotoImporter", "Library/Developer/Fixtures", "Projects/album/node_modules"] {
            #expect(policy.protection(within: h.url(folder)) == .hard, "\(folder)")
            #expect(!policy.permits(h.url(folder), origin: .manual), "\(folder)")
        }
    }

    /// 扫描和清理时不为了找图库再把每个文件夹走一遍（量大小时顺便看）：规则给出装着图库的缓存文件夹，扫描不列、清理不动。
    @Test func scanAndCleanSkipFoldersHoldingALibrary() async throws {
        let lib = try h.file("Library/Caches/com.acme.PhotoImporter/Staging/Import.photoslibrary/database/Photos.sqlite",
                             bytes: 20_000)
        try h.file("Library/Caches/com.acme.Other/x", bytes: 20_000)
        let importer = h.url("Library/Caches/com.acme.PhotoImporter")
        let other = h.url("Library/Caches/com.acme.Other")
        let rule = item("rule", [importer, other])
        let scanner = Scanner(providers: [FakeProvider(id: "rule", output: ProviderOutput(items: [rule], softPaths: []))])
        let result = await scanner.scan(env: testEnvironment(h), basePolicy: policy)
        #expect(result.items.flatMap(\.paths).map(\.lastPathComponent) == ["com.acme.Other"])

        let trash = h.url("TestTrash")
        let cleaner = Cleaner(policy: policy, trasher: DirectoryTrasher(trashDirectory: trash),
                              history: HistoryStore(fileURL: h.url("history.jsonl")), runningApps: FakeRunningApps(),
                              commandRunner: FakeCommandRunner())
        let report = await cleaner.clean([item("rule", [importer])], origin: .rule)
        #expect(report.outcomes.first?.status == .skipped(.protected(importer)))
        #expect(FileManager.default.fileExists(atPath: lib.path))
        let manual = await cleaner.clean([item("manual", [importer, other])], origin: .manual)
        #expect(FileManager.default.fileExists(atPath: lib.path))
        #expect(!FileManager.default.fileExists(atPath: other.path))
        if case .partial(_, let failures)? = manual.outcomes.first?.status {
            #expect(failures.map(\.url) == [importer])
        } else {
            Issue.record("\(String(describing: manual.outcomes.first?.status))")
        }
    }

    /// 经过替身、`..` 绕路也进不了照片图库或装着图库的文件夹：规则、手动删除、扫描、清理都不行。
    @Test func symlinkTricksCannotReachALibrary() async throws {
        let h = try TempHome()
        let lib = try h.file("Pictures/Photos Library.photoslibrary/database/Photos.sqlite", bytes: 20_000)
        try h.file("Pictures/Photos Library.photoslibrary/originals/0/a.heic", bytes: 20_000)
        try h.file("Desktop/Trip/Trip.PHOTOSLIBRARY/database/Photos.sqlite", bytes: 20_000)
        try h.file("Documents/a/b/c/d/e/Deep.photoslibrary/database/Photos.sqlite", bytes: 20_000)
        try h.symlink("Library/Caches/libLink", to: h.url("Pictures/Photos Library.photoslibrary"))
        try h.symlink("Library/Caches/dbLink", to: h.url("Pictures/Photos Library.photoslibrary/database"))
        try h.symlink("Library/Caches/desk", to: h.url("Desktop"))
        try h.symlink("Library/Caches/docs", to: h.url("Documents"))
        let attacks = [
            h.url("Library/Caches/libLink/originals"),                 // through a symlinked dir
            URL(filePath: h.url("Library/Caches/dbLink").path + "/.."),  // `..` after a symlink = the library itself
            URL(filePath: h.url("Library/Caches/dbLink").path + "/../originals"),
            h.url("Library/Caches/desk/Trip"),                          // folder holding an upper-case-suffix library
            h.url("Library/Caches/docs/a"),                             // folder holding a library 5 levels down
            URL(filePath: h.url("Library/Caches").path + "/../../Pictures"),
        ]
        let policy = testPolicy(h)
        for url in attacks {
            #expect(policy.protection(within: url) == .hard, "\(url.path)")
            for origin in [DeleteOrigin.rule, .manual, .uninstall, .appData] {
                #expect(!policy.permits(url, origin: origin), "\(url.path) \(origin)")
            }
        }
        let scanner = Scanner(providers: [FakeProvider(id: "evil", output: ProviderOutput(
            items: attacks.enumerated().map { item("evil.\($0.offset)", [$0.element]) }, softPaths: []))])
        let result = await scanner.scan(env: testEnvironment(h), basePolicy: policy)
        #expect(result.items.isEmpty, "\(result.items.map { paths($0.paths) })")

        let trash = h.url("QATrash")
        let cleaner = Cleaner(policy: policy, trasher: DirectoryTrasher(trashDirectory: trash),
                              history: HistoryStore(fileURL: h.url("history.jsonl")), runningApps: FakeRunningApps(),
                              commandRunner: FakeCommandRunner())
        let report = await cleaner.clean(attacks.enumerated().map { item("evil.\($0.offset)", [$0.element]) }, origin: .manual)
        #expect(report.bytes == 0)
        #expect(FileManager.default.fileExists(atPath: lib.path))
        #expect(!FileManager.default.fileExists(atPath: trash.path) ||
                ((try? FileManager.default.contentsOfDirectory(atPath: trash.path)) ?? []).isEmpty)
    }

    /// 没有图库的文件夹不受影响；里面只有指向图库的替身也不算（删文件夹只会移走替身）。
    @Test func foldersWithoutALibraryAreUnaffected() throws {
        try h.symlink("Downloads/Old/photos", to: h.url("Movies/Photos Library.photoslibrary"))
        #expect(policy.protection(within: h.url("Pictures/Trips")) == .soft)
        #expect(policy.protection(within: h.url("Downloads/Old")) == .none)
        #expect(policy.permits(h.url("Downloads/Old"), origin: .rule))
    }

    /// 大文件夹（约 12 万项、没有图库）里找图库要快。
    @Test func protectionWithinBigTreeIsQuick() throws {
        for d in 0..<400 { for f in 0..<300 { try h.file("Library/Caches/big/d\(d)/f\(f)", bytes: 0) } }
        let clock = ContinuousClock()
        let start = clock.now
        let p = policy.protection(within: h.url("Library/Caches/big"))
        let took = clock.now - start
        #expect(p == .none)
        #expect(took < .seconds(3), "took \(took)")
    }

    /// 有读不到的文件夹：看不到里面有没有图库，就当有（整个移走可能把图库带走）。读得到的照旧。
    @Test func unreadableFolderMightHideALibrary() throws {
        try h.file("Library/Caches/sync/locked/x")
        try h.file("Library/Caches/sync/open/x")
        try h.chmod("Library/Caches/sync/locked", 0o000)
        defer { try? h.chmod("Library/Caches/sync/locked", 0o755) }
        #expect(policy.protection(within: h.url("Library/Caches/sync")) == .hard)
        #expect(!policy.permits(h.url("Library/Caches/sync"), origin: .manual))
        #expect(policy.protection(within: h.url("Library/Caches/sync/open")) == .none)
    }
}

/// QA #2：路径中间经过替身（符号链接）时，按它真正指到的位置判断保护级别；最后一段是替身的话不解析。
@Suite struct SymlinkedAncestorTests {
    let h: TempHome
    let policy: ProtectionPolicy

    init() throws {
        h = try TempHome()
        policy = testPolicy(h)
        try h.file("Library/Keychains/login.keychain-db", bytes: 10_000)
        try h.symlink("Library/Caches/kc", to: h.url("Library/Keychains"))
    }

    /// ~/Library/Caches/kc → ~/Library/Keychains：经过它的路径就是钥匙串，规则和手动都删不掉。
    @Test func pathThroughALinkIntoKeychainsIsHard() {
        let viaLink = h.url("Library/Caches/kc/login.keychain-db")
        #expect(policy.protection(of: viaLink) == .hard)
        #expect(policy.protection(within: viaLink) == .hard)
        #expect(!policy.permits(viaLink, origin: .rule))
        #expect(!policy.permits(viaLink, origin: .manual))
    }

    /// 替身本身按替身算：删它只是把替身移走，指到的钥匙串不动。
    @Test func theLinkItselfIsJudgedAsALink() {
        #expect(policy.protection(within: h.url("Library/Caches/kc")) == .none)
        #expect(policy.permits(h.url("Library/Caches/kc"), origin: .rule))
    }

    /// 替身指到家目录和应用程序目录以外：不在允许的范围里，谁都不删。
    @Test func linkLeadingOutsideTheAllowedRootsIsRefused() throws {
        let outside = try TempHome()
        try outside.file("data/x", bytes: 100)
        try h.symlink("Library/Caches/ext", to: outside.url("data"))
        let viaLink = h.url("Library/Caches/ext/x")
        #expect(!policy.isWithinAllowedRoots(viaLink))
        #expect(!policy.permits(viaLink, origin: .manual))
    }

    /// 临时目录在 /var 下，而 /var 是指向 /private/var 的替身：家目录和路径用哪种写法，结果都一样。
    @Test func varAndPrivateVarSpellingsAgree() throws {
        let real = h.root.path
        let other = real.hasPrefix("/private/") ? String(real.dropFirst("/private".count)) : "/private" + real
        let alias = URL(filePath: other, directoryHint: .isDirectory)
        try #require(FileSystem.lexists(alias))
        let aliasPolicy = ProtectionPolicy(home: alias, applicationsDirs: [alias.appending(path: "Applications")])
        for p in [policy, aliasPolicy] {
            for home in [h.root, alias] {
                #expect(p.protection(of: home.appending(path: "Library/Keychains/x")) == .hard)
                #expect(p.protection(of: home) == .hard)
                #expect(p.permits(home.appending(path: "Library/Caches/foo"), origin: .rule))
                #expect(p.isWithinAllowedRoots(home.appending(path: "Applications/Foo.app")))
            }
        }
    }
}
