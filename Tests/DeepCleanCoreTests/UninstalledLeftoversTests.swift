import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct UninstalledLeftoversTests {
    private func scan(_ h: TempHome, apps: [InstalledApp] = [], registered: Set<String> = [],
                      running: Set<String> = [], fda: Bool = true) async throws -> [String: CleanItem] {
        let provider = UninstalledLeftoversProvider(minimumBytes: 0, ownName: "someone", isRegistered: { registered.contains($0) })
        let out = try await provider.items(in: testEnvironment(h, apps: apps, fda: fda, running: running))
        return Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
    }

    /// 卸载了的微信：容器、扩展的容器、共享容器、设置文件合成一项，建议清。
    @Test func uninstalledAppLeavesOneItem() async throws {
        let h = try TempHome()
        try h.file("Library/Containers/com.tencent.xinWeChat/Data/Documents/msg.db", bytes: 10_000)
        try h.file("Library/Containers/com.tencent.xinWeChat.WeChatMacShare/Data/x")
        try h.file("Library/Group Containers/5A4RE8SF68.com.tencent.xinWeChat/x")
        try h.file("Library/Preferences/com.tencent.xinWeChat.plist")
        try h.file("Library/Application Support/com.tencent.xinWeChat/x")
        let items = try await scan(h)
        let wechat = try #require(items["leftover.com.tencent.xinWeChat"])
        #expect(wechat.title == "微信（已卸载）留下的数据")
        #expect(wechat.paths.map(\.lastPathComponent).sorted() == [
            "5A4RE8SF68.com.tencent.xinWeChat", "com.tencent.xinWeChat", "com.tencent.xinWeChat",
            "com.tencent.xinWeChat.WeChatMacShare", "com.tencent.xinWeChat.plist"])
        #expect(wechat.safety == .safe)
        #expect(wechat.bytes == 0 || wechat.bytes >= 10_000)
        #expect(items.count == 1)
    }

    /// 装着的应用、它的扩展和登录项、同名的应用、Xcode 编出来的、正在跑的、Apple 的、同一家的共享容器：都不算残留。
    @Test func dataOfInstalledAppsStays() async throws {
        let h = try TempHome()
        let hiddenBar = h.url("Applications/Hidden Bar.app")
        try h.file("Applications/Hidden Bar.app/Contents/Library/LoginItems/LauncherApplication.app/Contents/Info.plist")
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.dwarvesv.LauncherApplication"],
                                           format: .xml, options: 0)
            .write(to: hiddenBar.appending(path: "Contents/Library/LoginItems/LauncherApplication.app/Contents/Info.plist"))
        let apps = [
            InstalledApp(url: h.url("Applications/MindNode.app"), bundleID: "com.ideasoncanvas.mindnode", name: "MindNode"),
            InstalledApp(url: h.url("Applications/Flux.app"), bundleID: "org.herf.Flux", name: "Flux"),
            InstalledApp(url: hiddenBar, bundleID: "com.dwarvesv.minimalbar", name: "Hidden Bar"),
            InstalledApp(url: h.url("Applications/Google Chrome.app"), bundleID: "com.google.Chrome", name: "Google Chrome"),
            InstalledApp(url: h.url("Applications/Claude.app"), bundleID: "com.anthropic.claudefordesktop", name: "Claude"),
        ]
        for name in ["com.ideasoncanvas.mindnode.macos.widget", "com.justgetflux.flux", "com.dwarvesv.LauncherApplication",
                     "com.duoan.NightShield", "com.example.running.helper", "com.apple.Photos",
                     "com.anthropic.aibo.macOS.widget",  // 同一家（Claude）还装着
                     "io.github.someone.Tempo"] {        // 用户自己编的应用
            try h.file("Library/Containers/\(name)/Data/x")
        }
        // 共享容器只跟着确认卸载了的应用走：Apple 的播客和快捷指令、WhatsApp 用的 Facebook 共享容器都不动
        for name in ["group.com.google.common", "UBF8T346G9.Office", "243LU875E5.groups.com.apple.podcasts",
                     "group.is.workflow.shortcuts", "group.com.facebook.family", "HKE973VLUW.com.duckduckgo.macos.browser.dbp"] {
            try h.file("Library/Group Containers/\(name)/x")
        }
        let items = try await scan(h, apps: apps, registered: ["com.duoan.NightShield"], running: ["com.example.running"])
        #expect(items.isEmpty, "\(items.keys.sorted())")
    }

    /// 卸载了的 Zed、Orca、GitHub Desktop、Ghostty：应用支持文件夹按应用名或 bundle ID 起名，连同缓存、设置一起清。
    /// 装着的（VS Code 的 Code、Muse 的 com.meta.*）、认不出是谁的（Google、Hatch）不动。
    @Test func appSupportFoldersOfUninstalledApps() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Zed/db/x", bytes: 1_000)
        try h.file("Library/Caches/dev.zed.Zed/x")
        try h.file("Library/Preferences/dev.zed.Zed.plist")
        try h.file("Library/Application Support/orca/Cookies")
        try h.file("Library/Preferences/com.stablyai.orca.plist")
        try h.file("Library/Application Support/GitHub Desktop/x")
        try h.file("Library/Application Support/com.mitchellh.ghostty/x")
        try h.file("Library/Preferences/com.mitchellh.ghostty.plist")
        try h.file("Library/Application Support/Code/x")
        try h.file("Library/Application Support/Google/x")
        try h.file("Library/Application Support/Hatch/x")
        try h.file("Library/Application Support/com.meta.prototypes.endo.tokens/x")
        let apps = [InstalledApp(url: h.url("Applications/Visual Studio Code.app"), bundleID: "com.microsoft.VSCode", name: "Visual Studio Code"),
                    InstalledApp(url: h.url("Applications/Muse.app"), bundleID: "com.meta.endo", name: "Muse")]
        let items = try await scan(h, apps: apps)
        let rel = { (item: CleanItem?) in (item?.paths ?? []).map { String($0.path.dropFirst(h.url("Library").path.count + 1)) }.sorted() }
        #expect(rel(items["leftover.dev.zed.Zed"]) == ["Application Support/Zed", "Caches/dev.zed.Zed", "Preferences/dev.zed.Zed.plist"])
        #expect(items["leftover.dev.zed.Zed"]?.title == "Zed（已卸载）留下的数据")
        #expect(rel(items["leftover.com.stablyai.orca"]) == ["Application Support/orca", "Preferences/com.stablyai.orca.plist"])
        #expect(rel(items["leftover.com.github.GitHubClient"]) == ["Application Support/GitHub Desktop"])
        #expect(rel(items["leftover.com.mitchellh.ghostty"]) == ["Application Support/com.mitchellh.ghostty",
                                                                 "Preferences/com.mitchellh.ghostty.plist"])
        #expect(items.count == 4, "\(items.keys.sorted())")
    }

    /// 一堆几 KB 的残留（卸载了的浏览器留个空文件夹）：合成一项，不一个个列。
    @Test func tinyLeftoversAreMergedIntoOneItem() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Arc/x", bytes: 100)
        try h.file("Library/Application Support/Vivaldi/x", bytes: 100)
        try h.file("Library/Application Support/Zed/x", bytes: 2_000_000)
        let out = try await UninstalledLeftoversProvider(minimumBytes: 1_000_000, isRegistered: { _ in false })
            .items(in: testEnvironment(h, fda: true))
        let byID = Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
        #expect(Set(byID.keys) == ["leftover.dev.zed.Zed", "leftover.small"])
        let small = try #require(byID["leftover.small"])
        #expect(small.paths.map(\.lastPathComponent).sorted() == ["Arc", "Vivaldi"])
        #expect(small.consequence.contains("Arc") && small.consequence.contains("Vivaldi"))
        #expect(small.safety == .safe)
    }

    /// 系统还知道这个应用（装在别处）：不算残留。
    @Test func registeredAppIsNotALeftover() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Zed/x")
        #expect(try await scan(h, registered: ["dev.zed.Zed"]).isEmpty)
    }

    @Test func needsFullDiskAccess() async throws {
        let h = try TempHome()
        try h.file("Library/Containers/com.tencent.xinWeChat/Data/x")
        #expect(try await scan(h, fda: false).isEmpty)
    }
}
