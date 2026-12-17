import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct LeftoverFinderTests {
    private let app = InstalledApp(url: URL(filePath: "/Applications/FooApp.app"), bundleID: "com.foo.App", name: "FooApp")

    private func names(_ leftovers: [Leftover]) -> [String] { leftovers.map(\.url.lastPathComponent).sorted() }

    /// 报告和清理记录里的名字说清楚在哪儿：文件夹就叫应用名或 bundle ID 时只写位置（不写成"VLC · VLC"、
    /// "VLC · org.videolan.vlc"，两处的残留在清理记录里就一模一样了），别的再带上文件夹名。
    @Test func titleNamesWhereTheLeftoverIs() {
        let vlc = InstalledApp(url: URL(filePath: "/Applications/VLC.app"), bundleID: "org.videolan.vlc", name: "VLC")
        func title(_ path: String) -> String {
            Leftover(url: URL(filePath: path), bytes: 1, match: .name, protection: .none).title(for: vlc)
        }
        #expect(title("/u/Library/Application Support/VLC") == "VLC · Application Support")
        #expect(title("/u/Library/Application Support/org.videolan.vlc") == "VLC · Application Support")
        #expect(title("/u/Library/Caches/org.videolan.vlc") == "VLC · 缓存")
        #expect(title("/u/Library/Caches/vlc") == "VLC · 缓存")
        #expect(title("/u/Library/Preferences/org.videolan.vlc.plist") == "VLC · 偏好设置")
        #expect(title("/u/Library/Preferences/org.videolan.vlc.helper.plist") == "VLC · 偏好设置（org.videolan.vlc.helper.plist）")
        #expect(title("/u/Library/Group Containers/ABCDE12345.org.videolan.vlc") == "VLC · 共享容器")
        #expect(title("/u/Library/Caches/VideoLAN/vlc") == "VLC · 缓存")
        #expect(title("/u/Library/Caches/JetBrains/VLC2025.1/LocalHistory") == "VLC · 缓存（JetBrains/VLC2025.1/LocalHistory）")
        let code = InstalledApp(url: URL(filePath: "/Applications/Visual Studio Code.app"), bundleID: "com.microsoft.VSCode",
                                name: "Code", displayName: "Visual Studio Code")
        let leftover = Leftover(url: URL(filePath: "/u/Library/Application Support/Code"), bytes: 1, match: .name, protection: .none)
        #expect(leftover.title(for: code) == "Visual Studio Code · Application Support")
    }

    /// GUI QA：卸载 VLC，Application Support 和 Caches 里都有 org.videolan.vlc，清理记录里两行都叫"VLC · org.videolan.vlc"。
    /// 同一个位置还有两项（偏好设置里的 org.videolan.vlc 文件夹和 org.videolan.vlc.plist）时带上名字：每一行都分得清。
    @Test func leftoverTitlesAreDistinct() throws {
        let h = try TempHome()
        for path in ["Application Support/org.videolan.vlc/x", "Caches/org.videolan.vlc/x", "Preferences/org.videolan.vlc/vlcrc",
                     "Preferences/org.videolan.vlc.plist", "Application Support/VLC/y"] {
            try h.file("Library/\(path)", bytes: 100)
        }
        let vlc = InstalledApp(url: h.url("Applications/VLC.app"), bundleID: "org.videolan.vlc", name: "VLC")
        let titles = LeftoverFinder(home: h.root).leftovers(for: vlc, policy: testPolicy(h)).map { $0.title(for: vlc) }
        #expect(titles.count == 5)
        #expect(Set(titles).count == titles.count, "\(titles)")
        #expect(titles.contains("VLC · 缓存"))
        #expect(titles.contains("VLC · 偏好设置（org.videolan.vlc.plist）"))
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
        #expect(paths.contains("Caches/JetBrains/PyCharm2026.3"))
        #expect(!paths.contains("Caches/JetBrains"))
    }

    /// 最后一个 JetBrains IDE：共用的文件夹（Daemon、已卸载的 CLion 留下的）也一起清，但一个一个列：
    /// 公司文件夹（Caches/JetBrains、Application Support/JetBrains）本身从来不为一个应用列出来。
    @Test func lastJetBrainsIDETakesEachJetBrainsFolder() throws {
        let h = try TempHome()
        let app = try pycharm(h)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, otherApps: [app], policy: testPolicy(h))
        let paths = found.map { String($0.url.path.dropFirst(h.url("Library").path.count + 1)) }.sorted()
        #expect(paths == ["Application Support/JetBrains/CLion2026.3", "Application Support/JetBrains/Daemon",
                          "Application Support/JetBrains/PyCharm2025.2", "Application Support/JetBrains/PyCharm2026.3",
                          "Caches/JetBrains/PyCharm2026.3", "Logs/JetBrains/PyCharm2026.3"])
    }

    /// 老版本的 Toolbox 把 IDE 装在 Application Support/JetBrains/Toolbox/apps 里（不在"应用程序"里）：
    /// 卸载 /Applications 里的 PyCharm 不是"最后一个 IDE"，Toolbox 装的 CLion 的数据不动。
    @Test func ideInstalledByToolboxKeepsItsData() throws {
        let h = try TempHome()
        let app = try pycharm(h)
        let clion = "Library/Application Support/JetBrains/Toolbox/apps/CLion/ch-0/261.1/CLion.app"
        try h.file("\(clion)/Contents/Info.plist")
        try h.file("\(clion)/Contents/Resources/product-info.json")
        try Data(#"{"dataDirectoryName":"CLion2026.3"}"#.utf8).write(to: h.url("\(clion)/Contents/Resources/product-info.json"))
        let found = LeftoverFinder(home: h.root).leftovers(for: app, otherApps: [app], policy: testPolicy(h))
        let paths = found.map { String($0.url.path.dropFirst(h.url("Library").path.count + 1)) }.sorted()
        #expect(paths == ["Application Support/JetBrains/PyCharm2025.2", "Application Support/JetBrains/PyCharm2026.3",
                          "Caches/JetBrains/PyCharm2026.3", "Logs/JetBrains/PyCharm2026.3"])
    }
}

/// 按公司放的文件夹（<资料文件夹>/<公司>/<应用>）和 JetBrains 的文件夹：公司文件夹不为一个应用整个列出来，
/// 装着应用、Local History 的不预勾，同一份东西不列两次。
@Suite struct LeftoverVendorFolderTests {
    private func rel(_ h: TempHome, _ l: Leftover) -> String { String(l.url.path.dropFirst(h.url("Library").path.count + 1)) }

    /// 应用名就是 bundle ID 里的公司名（Zotero，org.zotero.zotero）：Application Support/Zotero 按名字找到了，
    /// 也是公司文件夹。"公司文件夹已经列了"的判断以前拿带不带末尾 / 的两个 URL 比，永远对不上，
    /// 里面的 Zotero/zotero 又列了一次：两行重叠，大小算了两遍。
    @Test func vendorFolderAndItsChildAreNotBothListed() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Zotero/zotero/storage/a.pdf", bytes: 20_000)
        try h.file("Library/Application Support/Zotero/Profiles/x/prefs.js", bytes: 1_000)
        let app = InstalledApp(url: h.url("Applications/Zotero.app"), bundleID: "org.zotero.zotero", name: "Zotero")
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        let overlapping = found.filter { a in found.contains { b in a.url != b.url && isInside(a.url, b.url) } }
        #expect(overlapping.isEmpty, "\(found.map { rel(h, $0) })")
        #expect(found.map { rel(h, $0) } == ["Application Support/Zotero"])
    }

    /// 卸载 Chrome，Chrome Beta、Canary 还装着：它们的文件夹不拿；卸载 Beta 也不拿 Chrome 的。
    @Test func siblingChannelsAreNotTaken() throws {
        let h = try TempHome()
        for f in ["Chrome", "Chrome Beta", "Chrome Canary"] {
            try h.file("Library/Application Support/Google/\(f)/Default/Preferences", bytes: 100)
            try h.file("Library/Caches/Google/\(f)/Default/Cache/x", bytes: 100)
        }
        let chrome = InstalledApp(url: h.url("Applications/Google Chrome.app"), bundleID: "com.google.Chrome", name: "Chrome",
                                  displayName: "Google Chrome")
        let others = [InstalledApp(url: h.url("Applications/Google Chrome Beta.app"), bundleID: "com.google.Chrome.beta", name: "Chrome Beta"),
                      InstalledApp(url: h.url("Applications/Google Chrome Canary.app"), bundleID: "com.google.Chrome.canary",
                                   name: "Chrome Canary")]
        let found = LeftoverFinder(home: h.root).leftovers(for: chrome, otherApps: [chrome] + others, policy: testPolicy(h))
        #expect(!found.contains { rel(h, $0).contains("Beta") || rel(h, $0).contains("Canary") }, "\(found.map { rel(h, $0) })")
        let beta = others[0]
        let foundBeta = LeftoverFinder(home: h.root).leftovers(for: beta, otherApps: [chrome] + others, policy: testPolicy(h))
        #expect(!foundBeta.contains { $0.url.lastPathComponent == "Chrome" }, "\(foundBeta.map { rel(h, $0) })")
    }

    /// 卸载 JetBrains Toolbox：JetBrains/Toolbox 按 bundle ID 找到了，但老版本的 Toolbox 把装着的 IDE 放在
    /// JetBrains/Toolbox/apps 里，不能预勾；Toolbox 不是 IDE，别的 IDE 的缓存（Caches/JetBrains/PyCharm…）也不拿。
    @Test func uninstallingToolboxDoesNotPreTickInstalledIDEs() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/JetBrains/Toolbox/apps/PyCharm-P/ch-0/251.1/PyCharm.app/Contents/Info.plist", bytes: 100)
        try h.file("Library/Application Support/JetBrains/PyCharm2025.1/options/x", bytes: 100)
        try h.file("Library/Caches/JetBrains/PyCharm2025.1/LocalHistory/x", bytes: 100)
        try h.file("Library/Caches/JetBrains/Toolbox/download/x", bytes: 100)
        let toolbox = InstalledApp(url: h.url("Applications/JetBrains Toolbox.app"), bundleID: "com.jetbrains.toolbox",
                                   name: "JetBrains Toolbox")
        let found = LeftoverFinder(home: h.root).leftovers(for: toolbox, otherApps: [toolbox], policy: testPolicy(h))
        let ticked = found.filter(\.isDefaultSelected).map { rel(h, $0) }
        #expect(!ticked.contains { $0.hasPrefix("Application Support/JetBrains/Toolbox") || $0.hasPrefix("Caches/JetBrains/PyCharm") },
                "pre-ticked: \(ticked)")
        #expect(!found.contains { rel(h, $0).contains("PyCharm2025.1") || rel(h, $0) == "Caches/JetBrains" },
                "\(found.map { rel(h, $0) })")
        #expect(ticked == ["Caches/JetBrains/Toolbox"])
        #expect(found.first { rel(h, $0) == "Application Support/JetBrains/Toolbox" }?.protection == .soft)
    }

    /// 卸载最后一个 JetBrains IDE：缓存目录里的 Local History（代码的修改记录，没有别的备份）单独列出来、不预勾，
    /// 和扫描时一样当个人数据；同一个目录里的其他缓存照样预勾。
    @Test func lastIDEUninstallDoesNotPreTickLocalHistory() throws {
        let h = try TempHome()
        try h.file("Library/Caches/JetBrains/PyCharm2025.1/LocalHistory/changes.storageData", bytes: 100)
        try h.file("Library/Caches/JetBrains/PyCharm2025.1/caches/x", bytes: 100)
        let app = InstalledApp(url: h.url("Applications/PyCharm.app"), bundleID: "com.jetbrains.pycharm", name: "PyCharm")
        let found = LeftoverFinder(home: h.root).leftovers(for: app, otherApps: [app], policy: testPolicy(h))
        let history = h.url("Library/Caches/JetBrains/PyCharm2025.1/LocalHistory/changes.storageData")
        #expect(!found.filter(\.isDefaultSelected).contains { isInside(history, $0.url) }, "\(found.map { rel(h, $0) })")
        #expect(found.first { rel(h, $0) == "Caches/JetBrains/PyCharm2025.1/LocalHistory" }?.protection == .soft)
        #expect(found.filter(\.isDefaultSelected).map { rel(h, $0) } == ["Caches/JetBrains/PyCharm2025.1/caches"])
    }

    /// 应用名最后一段很普通（Helper）：只拿这家公司文件夹里它自己的那个，公司文件夹本身不拿。
    @Test func vendorFolderItselfIsNeverOffered() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Acme/Helper/x", bytes: 100)
        try h.file("Library/Application Support/Acme/Shared/x", bytes: 100)
        let app = InstalledApp(url: h.url("Applications/Acme Helper.app"), bundleID: "com.acme.Helper", name: "Acme Helper")
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        #expect(found.map { rel(h, $0) } == ["Application Support/Acme/Helper"])
    }

    /// 残留里有读不到的文件夹：看不到里面有没有照片图库，清理时会被拒绝，这里就显示受保护、不能勾。
    @Test func leftoverWithUnreadableFolderIsProtected() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/com.foo.App/locked/x", bytes: 100)
        try h.file("Library/Caches/com.foo.App/x", bytes: 100)
        try h.chmod("Library/Application Support/com.foo.App/locked", 0o000)
        defer { try? h.chmod("Library/Application Support/com.foo.App/locked", 0o755) }
        let app = InstalledApp(url: h.url("Applications/FooApp.app"), bundleID: "com.foo.App", name: "FooApp")
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        #expect(found.first { rel(h, $0) == "Application Support/com.foo.App" }?.protection == .hard)
        #expect(found.first { rel(h, $0) == "Caches/com.foo.App" }?.isDefaultSelected == true)
    }

    /// 应用和公司同名（com.acme.Acme 叫 Acme），Application Support/Acme 里还有同一家别的应用的数据：
    /// 装着的 Acme Studio 的 Acme/Studio，或者按 bundle ID 起名的 Acme/com.acme.studio。这时 Acme 是公司文件夹，
    /// 不为这一个应用整个列出来，只拿它自己的 Acme/Acme。看不出别的应用（Zotero 那样）时照旧整个列，见上面。
    @Test func vendorFolderNamedLikeTheAppIsNotOffered() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Acme/Acme/x", bytes: 100)
        try h.file("Library/Application Support/Acme/Studio/x", bytes: 100)
        let app = InstalledApp(url: h.url("Applications/Acme.app"), bundleID: "com.acme.Acme", name: "Acme")
        let studio = InstalledApp(url: h.url("Applications/Acme Studio.app"), bundleID: "com.acme.Studio", name: "Acme Studio")
        let found = LeftoverFinder(home: h.root).leftovers(for: app, otherApps: [app, studio], policy: testPolicy(h))
        #expect(found.map { rel(h, $0) } == ["Application Support/Acme/Acme"])

        try FileManager.default.moveItem(at: h.url("Library/Application Support/Acme/Studio"),
                                         to: h.url("Library/Application Support/Acme/com.acme.studio"))
        let byID = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        #expect(byID.map { rel(h, $0) } == ["Application Support/Acme/Acme"])
    }

    /// 同一家另一个装着的应用（Acme Studio，com.acme.studio-pro）的数据在 Acme 里换了个写法：AcmeStudio、Acme Studio、
    /// studio-pro（不管大小写、空格和标点）。Acme 照样是公司文件夹，卸载 Acme 只拿 Acme/Acme。
    @Test func vendorFolderHoldingAnotherAppsDataUnderALooseNameIsNotOffered() throws {
        for name in ["AcmeStudio", "Acme Studio", "studio-pro", "STUDIO_PRO"] {
            let h = try TempHome()
            try h.file("Library/Application Support/Acme/Acme/x", bytes: 100)
            try h.file("Library/Application Support/Acme/\(name)/projects.db", bytes: 50_000)
            let app = InstalledApp(url: h.url("Applications/Acme.app"), bundleID: "com.acme.Acme", name: "Acme")
            let studio = InstalledApp(url: h.url("Applications/Acme Studio.app"), bundleID: "com.acme.studio-pro",
                                      name: "Acme Studio")
            let found = LeftoverFinder(home: h.root).leftovers(for: app, otherApps: [app, studio], policy: testPolicy(h))
            #expect(found.map { rel(h, $0) } == ["Application Support/Acme/Acme"], "\(name): \(found.map { rel(h, $0) })")
        }
        // 公司的别的应用（Acme Mail）在这里没有数据：Acme 就是 Acme 自己的资料文件夹，照旧整个列
        let h = try TempHome()
        try h.file("Library/Application Support/Acme/Acme/x", bytes: 100)
        try h.file("Library/Application Support/Acme/Profiles/x", bytes: 100)
        let app = InstalledApp(url: h.url("Applications/Acme.app"), bundleID: "com.acme.Acme", name: "Acme")
        let mail = InstalledApp(url: h.url("Applications/Acme Mail.app"), bundleID: "com.acme.mail", name: "Acme Mail")
        let own = LeftoverFinder(home: h.root).leftovers(for: app, otherApps: [app, mail], policy: testPolicy(h))
        #expect(own.map { rel(h, $0) } == ["Application Support/Acme"])
    }
}
