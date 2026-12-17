import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct LeftoverFinderTests {
    private let app = InstalledApp(url: URL(filePath: "/Applications/FooApp.app"), bundleID: "com.foo.App", name: "FooApp")

    private func names(_ leftovers: [Leftover]) -> [String] { leftovers.map(\.url.lastPathComponent).sorted() }

    /// 报告和清理记录里的名字。文件夹就叫应用名时，不写成"VLC · VLC"，写它在哪儿。
    @Test func titleNamesTheFolderOrWhereItIs() {
        let vlc = InstalledApp(url: URL(filePath: "/Applications/VLC.app"), bundleID: "org.videolan.vlc", name: "VLC")
        func title(_ path: String) -> String {
            Leftover(url: URL(filePath: path), bytes: 1, match: .name, protection: .none).title(for: vlc)
        }
        #expect(title("/u/Library/Application Support/VLC") == "VLC · Application Support")
        #expect(title("/u/Library/Caches/vlc") == "VLC · Caches")
        #expect(title("/u/Library/Preferences/org.videolan.vlc.plist") == "VLC · org.videolan.vlc.plist")
        let code = InstalledApp(url: URL(filePath: "/Applications/Visual Studio Code.app"), bundleID: "com.microsoft.VSCode",
                                name: "Code", displayName: "Visual Studio Code")
        let leftover = Leftover(url: URL(filePath: "/u/Library/Application Support/Code"), bytes: 1, match: .name, protection: .none)
        #expect(leftover.title(for: code) == "Visual Studio Code · Application Support")
    }

    @Test func bundleIDMatchesAcrossLibraryDirs() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/com.foo.App/data", bytes: 100)
        try h.file("Library/Preferences/com.foo.App.plist", bytes: 100)
        try h.file("Library/Saved Application State/com.foo.App.savedState/window", bytes: 100)
        try h.file("Library/Group Containers/TEAM123.com.foo.App/x", bytes: 100)
        try h.file("Library/Containers/com.foo.App/Data/x", bytes: 100)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        #expect(names(found) == ["TEAM123.com.foo.App", "com.foo.App", "com.foo.App", "com.foo.App.plist", "com.foo.App.savedState"])
        #expect(found.allSatisfy { $0.match == .bundleID && $0.isDefaultSelected })
        #expect(found.allSatisfy { $0.bytes > 0 })
    }

    @Test func caseInsensitiveAndHelperPrefixes() throws {
        let h = try TempHome()
        try h.file("Library/Caches/COM.FOO.APP/x", bytes: 100)
        try h.file("Library/HTTPStorages/com.foo.App.helper/x", bytes: 100)
        try h.file("Library/LaunchAgents/com.foo.AppUpdater.plist", bytes: 100)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        #expect(names(found) == ["COM.FOO.APP", "com.foo.App.helper", "com.foo.AppUpdater.plist"])
    }

    @Test func nameMatchNotSelected() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/FooApp/x", bytes: 100)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        #expect(found.map(\.match) == [.name])
        #expect(found.map(\.isDefaultSelected) == [false])
    }

    @Test func shortNamesNeverMatch() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Qt/x", bytes: 100)
        let short = InstalledApp(url: URL(filePath: "/Applications/Qt.app"), bundleID: "org.qt.Qt", name: "Qt")
        #expect(LeftoverFinder(home: h.root).leftovers(for: short, policy: testPolicy(h)).isEmpty)
    }

    @Test func similarPrefixIgnored() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/com.foo.AppOther/x", bytes: 100)
        try h.file("Library/Preferences/com.foo.AppOther.plist", bytes: 100)
        #expect(LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h)).isEmpty)
    }

    @Test func softLeftoverNotSelected() throws {
        let h = try TempHome()
        let dir = try h.dir("Library/Application Support/com.foo.App")
        let policy = ProtectionPolicy(home: h.root, applicationsDirs: [h.url("Applications")], extraSoftPaths: [dir])
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: policy)
        #expect(found.map(\.protection) == [.soft])
        #expect(found.map(\.isDefaultSelected) == [false])
    }

    /// 残留文件夹里装着照片图库：清理时会被拒绝，卸载页上就显示受保护、不预勾（不是先勾上、清理时才跳过）。
    @Test func leftoverHoldingAPhotosLibraryIsProtected() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/com.acme.phototool/Exports/Trip.photoslibrary/database/Photos.sqlite")
        try h.file("Library/Caches/com.acme.phototool/Import/Staging.photoslibrary/database/Photos.sqlite")
        try h.file("Library/Preferences/com.acme.phototool.plist")
        let app = InstalledApp(url: h.url("Applications/PhotoTool.app"), bundleID: "com.acme.phototool", name: "PhotoTool")
        let policy = testPolicy(h)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: policy)
        for dir in ["Application Support", "Caches"] {
            let l = try #require(found.first { $0.url.path == h.url("Library/\(dir)/com.acme.phototool").path })
            #expect(!policy.permits(l.url, origin: .uninstall))
            #expect(l.protection == .hard, "\(dir)")
            #expect(!l.isDefaultSelected, "\(dir)")
        }
        #expect(found.first { $0.url.lastPathComponent == "com.acme.phototool.plist" }?.isDefaultSelected == true)
    }

    /// GUI QA：选 Google Chrome 显示"没有找到残留"，可 ~/Library/Application Support/Google/Chrome 明明在。
    /// 按公司放的文件夹（<资料文件夹>/<公司>/<应用>，公司取 bundle ID 第二段）也要找；只拿这个应用的那一个，
    /// 公司文件夹里的别的东西不动。浏览器资料（密码、浏览记录）列出来但不预勾。
    @Test func vendorNestedFoldersAreFound() throws {
        let h = try TempHome()
        try h.file("Applications/Google Chrome.app/Contents/Info.plist")
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.google.Chrome", "CFBundleName": "Chrome",
                                                              "CFBundleDisplayName": "Google Chrome"], format: .xml, options: 0)
            .write(to: h.url("Applications/Google Chrome.app/Contents/Info.plist"))
        let chrome = try #require(InstalledApps.scan(dirs: [h.url("Applications")]).first)
        try h.file("Library/Application Support/Google/Chrome/Default/Login Data")
        try h.file("Library/Application Support/Google/Chrome/Default/History")
        try h.file("Library/Application Support/Google/Chrome/Local State")
        try h.file("Library/Application Support/Google/GoogleUpdater/updater.log")
        try h.file("Library/Application Support/Google/Chrome Canary/Default/History")
        try h.file("Library/Caches/Google/Chrome/Default/Cache/Cache_Data/x")
        try h.file("Library/Caches/com.google.Chrome/x")
        try h.file("Library/Preferences/com.google.Chrome.plist")
        let found = LeftoverFinder(home: h.root).leftovers(for: chrome, policy: testPolicy(h))
        func rel(_ l: Leftover) -> String { String(l.url.path.dropFirst(h.url("Library").path.count + 1)) }
        #expect(Set(found.map(rel)) == ["Application Support/Google/Chrome", "Caches/Google/Chrome", "Caches/com.google.Chrome",
                                        "Preferences/com.google.Chrome.plist"])
        let profile = try #require(found.first { rel($0) == "Application Support/Google/Chrome" })
        #expect(!profile.isDefaultSelected)
        #expect(found.first { rel($0) == "Caches/Google/Chrome" }?.isDefaultSelected == true)
    }

    /// 不在保护名单里的浏览器（按公司放的、按 bundle ID 放的都一样）：里面有资料就不预勾。
    @Test func browserProfilesAreNeverPreselected() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Example/Surf/Default/Login Data")
        try h.file("Library/Application Support/com.example.Surf/Profile 1/places.sqlite")
        try h.file("Library/Caches/Example/Surf/x")
        let surf = InstalledApp(url: h.url("Applications/Surf.app"), bundleID: "com.example.Surf", name: "Surf")
        let found = LeftoverFinder(home: h.root).leftovers(for: surf, policy: testPolicy(h))
        func rel(_ l: Leftover) -> String { String(l.url.path.dropFirst(h.url("Library").path.count + 1)) }
        #expect(Set(found.map(rel)) == ["Application Support/Example/Surf", "Application Support/com.example.Surf", "Caches/Example/Surf"])
        for l in found {
            #expect(l.isDefaultSelected == (rel(l) == "Caches/Example/Surf"), "\(rel(l))")
        }
    }

    @Test func classifiesRootOwnedFailure() {
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        #expect(UninstallFailureHint.classify(error, appURL: URL(filePath: "/bin")) == .ownedByRoot)
    }

    @Test func classifiesUserOwnedPermissionFailure() throws {
        let h = try TempHome()
        let appURL = try h.dir("Applications/Foo.app")
        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        #expect(UninstallFailureHint.classify(error, appURL: appURL) == .needsAppManagement)
    }

    @Test func otherFailureKeepsMessage() {
        let error = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "磁盘坏了"])
        #expect(UninstallFailureHint.classify(error, appURL: URL(filePath: "/bin")) == .other("磁盘坏了"))
    }
}

struct FailingTrasher: Trasher {
    func trash(_ url: URL) throws -> URL { throw CocoaError(.fileWriteNoPermission) }
}

@Suite struct CleanerErrorTests {
    @Test func failedTrashKeepsUnderlyingError() async throws {
        let h = try TempHome()
        let target = try h.file("Applications/Foo.app/Contents/x", bytes: 10).deletingLastPathComponent().deletingLastPathComponent()
        let cleaner = Cleaner(policy: testPolicy(h), trasher: FailingTrasher(), history: HistoryStore(fileURL: h.url("h.jsonl")),
                              runningApps: FakeRunningApps(), commandRunner: FakeCommandRunner())
        let report = await cleaner.clean([item("app", [target])], origin: .uninstall)
        let error = try #require(report.outcomes.first?.error)
        #expect((error as NSError).code == NSFileWriteNoPermissionError)
    }
}

/// 审查 I4：别把同一家公司另一个应用的数据当成残留。
@Suite struct LeftoverSiblingTests {
    private let chrome = InstalledApp(url: URL(filePath: "/Applications/Google Chrome.app"), bundleID: "com.google.Chrome",
                                      name: "Google Chrome")
    private let canary = InstalledApp(url: URL(filePath: "/Applications/Google Chrome Canary.app"),
                                      bundleID: "com.google.Chrome.canary", name: "Google Chrome Canary")

    @Test func siblingAppDataIsNotALeftover() throws {
        let h = try TempHome()
        try h.file("Library/Preferences/com.google.Chrome.plist", bytes: 100)
        try h.file("Library/Preferences/com.google.Chrome.canary.plist", bytes: 100)
        try h.file("Library/HTTPStorages/com.google.Chrome.canary/x", bytes: 100)
        try h.file("Library/Saved Application State/com.google.Chrome.canary.savedState/x", bytes: 100)
        let found = LeftoverFinder(home: h.root).leftovers(for: chrome, otherApps: [chrome, canary], policy: testPolicy(h))
        #expect(found.map(\.url.lastPathComponent) == ["com.google.Chrome.plist"])
    }

    /// QA #2：同一个应用装了两份（Slack.app 和 Slack 2.app，bundle ID 一样），卸载一份时两份共用的 ~/Library 数据不列出来。
    @Test func otherCopyOfTheSameAppKeepsItsData() throws {
        let h = try TempHome()
        try h.file("Library/Containers/com.tinyspeck.slackmacgap/Data/Library/x", bytes: 10_000)
        try h.file("Library/Application Support/com.tinyspeck.slackmacgap/state.db", bytes: 10_000)
        try h.file("Library/Preferences/com.tinyspeck.slackmacgap.plist", bytes: 100)
        try h.file("Library/Application Support/Slack/Cookies", bytes: 100)
        let copy1 = InstalledApp(url: h.url("Applications/Slack.app"), bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
        let copy2 = InstalledApp(url: h.url("Applications/Slack 2.app"), bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
        let finder = LeftoverFinder(home: h.root)
        let found = finder.leftovers(for: copy1, otherApps: [copy1, copy2], policy: testPolicy(h))
        #expect(found.isEmpty, "data still used by the other installed copy: \(found.map(\.url.lastPathComponent))")
        #expect(LeftoverFinder.otherCopies(of: copy1, among: [copy1, copy2]) == [copy2])
        // 只装了一份：照常列出来
        #expect(LeftoverFinder.otherCopies(of: copy1, among: [copy1]).isEmpty)
        #expect(finder.leftovers(for: copy1, otherApps: [copy1], policy: testPolicy(h)).filter(\.isDefaultSelected).count == 3)
    }

    @Test func launchAgentWithoutDotIsOnlyAGuess() throws {
        let h = try TempHome()
        try h.file("Library/LaunchAgents/com.foo.AppOther.plist", bytes: 100)
        try h.file("Library/LaunchAgents/com.foo.App.agent.plist", bytes: 100)
        let app = InstalledApp(url: URL(filePath: "/Applications/FooApp.app"), bundleID: "com.foo.App", name: "FooApp")
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        let byName = Dictionary(uniqueKeysWithValues: found.map { ($0.url.lastPathComponent, $0.isDefaultSelected) })
        #expect(byName == ["com.foo.App.agent.plist": true, "com.foo.AppOther.plist": false])
    }

    // MARK: JetBrains 把数据放在 JetBrains/<产品><版本> 里

    private func pycharm(_ h: TempHome) throws -> InstalledApp {
        try h.file("Applications/PyCharm.app/Contents/Resources/product-info.json")
        try Data(#"{"dataDirectoryName":"PyCharm2026.3"}"#.utf8)
            .write(to: h.url("Applications/PyCharm.app/Contents/Resources/product-info.json"))
        for path in ["Application Support/JetBrains/PyCharm2026.3/options/x", "Application Support/JetBrains/PyCharm2025.2/x",
                     "Application Support/JetBrains/CLion2026.3/x", "Application Support/JetBrains/Daemon/x",
                     "Caches/JetBrains/PyCharm2026.3/x", "Logs/JetBrains/PyCharm2026.3/x"] {
            try h.file("Library/\(path)", bytes: 100)
        }
        return InstalledApp(url: h.url("Applications/PyCharm.app"), bundleID: "com.jetbrains.pycharm", name: "PyCharm")
    }

    @Test func jetBrainsIDETakesItsVersionFolders() throws {
        let h = try TempHome()
        let app = try pycharm(h)
        let clion = InstalledApp(url: h.url("Applications/CLion.app"), bundleID: "com.jetbrains.clion", name: "CLion")
        // 智能扫描把正在用的版本标成受保护：卸载这个 IDE 时它正是要删的东西，照样预勾
        let policy = testPolicy(h).adding(softPaths: [h.url("Library/Application Support/JetBrains/PyCharm2026.3")])
        let found = LeftoverFinder(home: h.root).leftovers(for: app, otherApps: [app, clion], policy: policy)
        let paths = found.map { String($0.url.path.dropFirst(h.url("Library").path.count + 1)) }.sorted()
        #expect(paths == ["Application Support/JetBrains/PyCharm2025.2", "Application Support/JetBrains/PyCharm2026.3",
                          "Caches/JetBrains/PyCharm2026.3", "Logs/JetBrains/PyCharm2026.3"])
        // 审查 I1：缓存和日志预勾；设置、插件和自己写的草稿（scratches）列出来但不预勾
        let ticked = found.filter(\.isDefaultSelected).map { String($0.url.path.dropFirst(h.url("Library").path.count + 1)) }.sorted()
        #expect(ticked == ["Caches/JetBrains/PyCharm2026.3", "Logs/JetBrains/PyCharm2026.3"])
    }

    /// 审查 I1：同一个 IDE 装了两份（PyCharm 2026.1 和 PyCharm 2025.3，bundle ID 一样），卸载其中一份不能拿走另一份正在用的。
    @Test func secondCopyOfTheSameIDEKeepsItsData() throws {
        let h = try TempHome()
        let old = try pycharm(h)  // dataDirectoryName PyCharm2026.3
        try h.file("Applications/PyCharm 2026.1.app/Contents/Resources/product-info.json")
        try Data(#"{"dataDirectoryName":"PyCharm2026.1"}"#.utf8)
            .write(to: h.url("Applications/PyCharm 2026.1.app/Contents/Resources/product-info.json"))
        try h.file("Library/Application Support/JetBrains/PyCharm2026.1/options/x", bytes: 100)
        try h.file("Library/Caches/JetBrains/PyCharm2026.1/x", bytes: 100)
        let other = InstalledApp(url: h.url("Applications/PyCharm 2026.1.app"), bundleID: "com.jetbrains.pycharm", name: "PyCharm")
        let found = LeftoverFinder(home: h.root).leftovers(for: old, otherApps: [old, other], policy: testPolicy(h))
        let paths = found.map { String($0.url.path.dropFirst(h.url("Library").path.count + 1)) }
        #expect(!paths.contains { $0.contains("PyCharm2026.1") })
        #expect(!paths.contains("Application Support/JetBrains"))
        #expect(paths.contains("Caches/JetBrains/PyCharm2026.3"))
    }

    /// 最后一个 IDE，但 JetBrains Toolbox 还在（老版本的 Toolbox 把 IDE 装在 JetBrains/Toolbox 里）：Toolbox 不动。
    @Test func toolboxFolderIsNeverTaken() throws {
        let h = try TempHome()
        let app = try pycharm(h)
        try h.file("Library/Application Support/JetBrains/Toolbox/apps/x", bytes: 100)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, otherApps: [app], policy: testPolicy(h))
        let paths = found.map { String($0.url.path.dropFirst(h.url("Library").path.count + 1)) }
        #expect(!paths.contains { $0.hasPrefix("Application Support/JetBrains/Toolbox") || $0 == "Application Support/JetBrains" })
        #expect(paths.contains("Application Support/JetBrains/Daemon"))
        #expect(paths.contains("Caches/JetBrains"))
    }

    /// 最后一个 JetBrains IDE：共用的文件夹（Daemon、已卸载的 CLion 留下的）也一起清。
    @Test func lastJetBrainsIDETakesTheWholeJetBrainsFolders() throws {
        let h = try TempHome()
        let app = try pycharm(h)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, otherApps: [app], policy: testPolicy(h))
        let paths = found.map { String($0.url.path.dropFirst(h.url("Library").path.count + 1)) }.sorted()
        #expect(paths == ["Application Support/JetBrains", "Caches/JetBrains", "Logs/JetBrains"])
    }
}
