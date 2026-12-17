import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct UninstalledLeftoversTests {
    /// now 默认在一个月以后：测试里刚写的文件不算"最近还在改"。
    private func scan(_ h: TempHome, apps: [InstalledApp] = [], registered: Set<String> = [],
                      running: Set<String> = [], fda: Bool = true, commands: Set<String> = [],
                      now: Date = Date().addingTimeInterval(30 * 86_400)) async throws -> [String: CleanItem] {
        let provider = UninstalledLeftoversProvider(minimumBytes: 0, ownName: "someone", isRegistered: { registered.contains($0) },
                                                    commandExists: { name, _ in commands.contains(name) })
        let out = try await provider.items(in: testEnvironment(h, apps: apps, fda: fda, now: now, running: running))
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

    /// 一堆几 KB 的残留合成一项，不一个个列；浏览器的不合进来（这一项预勾，浏览器资料里可能有密码和书签）。
    @Test func tinyLeftoversAreMergedIntoOneItem() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Slack/x", bytes: 100)
        try h.file("Library/Application Support/Notion/x", bytes: 100)
        try h.file("Library/Application Support/Arc/x", bytes: 100)
        try h.file("Library/Application Support/Vivaldi/x", bytes: 100)
        try h.file("Library/Application Support/Zed/x", bytes: 2_000_000)
        let out = try await UninstalledLeftoversProvider(minimumBytes: 1_000_000, isRegistered: { _ in false })
            .items(in: testEnvironment(h, fda: true, now: Date().addingTimeInterval(30 * 86_400)))
        let byID = Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
        #expect(Set(byID.keys) == ["leftover.dev.zed.Zed", "leftover.small"])
        let small = try #require(byID["leftover.small"])
        #expect(small.paths.map(\.lastPathComponent).sorted() == ["Notion", "Slack"])
        #expect(small.consequence.contains("Slack") && small.consequence.contains("Notion"))
        #expect(small.safety == .safe)
    }

    /// 卸载了的 Codex、Orca、Zed 在家目录里的隐藏文件夹（~/.codex、~/.orca、~/.config/zed）也算它的残留，
    /// 和 Library 里的合成一项。命令行工具还在（agy 在用 ~/.gemini）、应用还装着（VS Code 的 ~/.vscode）就不动。
    @Test func hiddenHomeFoldersOfUninstalledTools() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Codex/x")
        try h.file(".codex/auth.json")
        try h.file(".orca/agent-hooks/x")
        try h.file(".config/zed/settings.json")
        try h.file(".gemini/antigravity/x")
        try h.file(".vscode/extensions/x")
        try h.file(".ssh/id_ed25519")
        let apps = [InstalledApp(url: h.url("Applications/Visual Studio Code.app"), bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")]
        let items = try await scan(h, apps: apps, commands: ["agy"])
        let rel = { (item: CleanItem?) in (item?.paths ?? []).map { String($0.path.dropFirst(h.root.path.count + 1)) }.sorted() }
        #expect(rel(items["leftover.com.openai.codex"]) == [".codex", "Library/Application Support/Codex"])
        #expect(rel(items["leftover.com.stablyai.orca"]) == [".orca"])
        #expect(rel(items["leftover.dev.zed.Zed"]) == [".config/zed"])
        #expect(items.count == 3, "\(items.keys.sorted())")
        #expect(items["leftover.com.openai.codex"]?.ownerBundleIDs.contains("com.openai.codex") == true)
    }

    /// Google、微软这种一家出很多应用的：装着 Chrome、VS Code，不等于 Gemini、Teams、PowerPoint 也装着。
    /// 但同一家的更新程序（Keystone）是共用的，不动。
    @Test func bigVendorsDoNotHideUninstalledApps() async throws {
        let h = try TempHome()
        try h.file("Library/Containers/com.google.GeminiMacOS.FinderSync/Data/x")
        try h.file("Library/Application Support/com.google.GeminiMacOS/x")
        try h.file("Library/Containers/com.microsoft.teams2.agent/Data/x")
        try h.file("Library/Containers/com.microsoft.Powerpoint.widgetextension/Data/x")
        try h.file("Library/Application Support/com.google.Keystone.Agent/x")
        try h.file("Library/Preferences/com.google.Keystone.Agent.plist")
        let apps = [InstalledApp(url: h.url("Applications/Google Chrome.app"), bundleID: "com.google.Chrome", name: "Google Chrome"),
                    InstalledApp(url: h.url("Applications/Visual Studio Code.app"), bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")]
        let items = try await scan(h, apps: apps)
        #expect(Set(items.keys) == ["leftover.com.google.GeminiMacOS", "leftover.com.microsoft.teams2", "leftover.com.microsoft.Powerpoint"])
        #expect(items["leftover.com.google.GeminiMacOS"]?.paths.count == 2)
    }

    /// 审查 C1：命令行工具（llm、broot、zellij）把数据放在按 bundle ID 起名的应用支持文件夹里，
    /// 它们不是应用，系统也不认识；没有对应的容器或设置文件就不算残留。装着 Firefox 开发者版时 Firefox 的资料不动。
    @Test func commandLineToolDataAndOtherChannelsAreNotLeftovers() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/io.datasette.llm/logs.db")
        try h.file("Library/Application Support/io.datasette.llm/keys.json")
        try h.file("Library/Application Support/org.dystroy.broot/conf.hjson")
        try h.file("Library/Application Support/org.Zellij-Contributors.Zellij/x")
        try h.file("Library/Application Support/Firefox/Profiles/abc.default/places.sqlite")
        try h.file("Library/Application Support/Mozilla/x")
        let apps = [InstalledApp(url: h.url("Applications/Firefox Developer Edition.app"),
                                 bundleID: "org.mozilla.firefoxdeveloperedition", name: "Firefox Developer Edition")]
        #expect(try await scan(h, apps: apps).isEmpty)
    }

    /// 最近三天还有程序在写：可能还在用（比如装在外接盘上的应用），列出来但不默认勾选。
    @Test func recentlyModifiedLeftoverIsNotPreselected() async throws {
        let h = try TempHome()
        try h.file(".codex/auth.json")
        let items = try await scan(h, now: Date())
        #expect(items["leftover.com.openai.codex"]?.safety == .review)
    }

    /// 恢复过的残留：文件夹自己的修改时间是现在，里面的文件都是一个多月前的。不算"最近还有程序在改"。
    @Test func restoredLeftoverIsNotRecent() async throws {
        let h = try TempHome()
        let support = h.url("Library/Application Support/com.example.notes")
        try h.file("Library/Application Support/com.example.notes/db/notes.sqlite", bytes: 20_000)
        try h.file("Library/Preferences/com.example.notes.plist")
        try backdateFilesOnly(support, to: Date() - 40 * 86_400, touching: [h.url("Library/Application Support/com.example.notes/db")])
        try FileManager.default.setAttributes([.modificationDate: Date() - 40 * 86_400],
                                              ofItemAtPath: h.url("Library/Preferences/com.example.notes.plist").path)
        let item = try #require(try await scan(h, now: Date())["leftover.com.example.notes"])
        #expect(item.safety == .safe, "\(item.consequence)")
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

    // MARK: QA #2：还装着的工具、家目录里的配置文件夹、浏览器资料

    /// QA #2：pyenv、mise、asdf、fnm、`pip install --user` 装的命令也算装着（systemDirs 传空的，不受这台 Mac 装了什么影响）。
    @Test func commandsInstalledThroughVersionManagersAreFound() throws {
        for bin in [".pyenv/shims/aider", ".pyenv/versions/3.12.1/bin/aider", ".local/share/mise/shims/aider",
                    ".local/share/mise/installs/python/3.12.1/bin/aider", ".asdf/shims/aider", ".asdf/installs/python/3.12.1/bin/aider",
                    "Library/Python/3.12/bin/aider", ".local/share/fnm/node-versions/v22.1.0/installation/bin/aider",
                    "Library/Application Support/fnm/node-versions/v22.1.0/installation/bin/aider",
                    ".claude/local/claude"] {  // Claude Code 早期的"本地安装"
            let h = try TempHome()
            let name = URL(filePath: bin).lastPathComponent
            try h.file(bin, bytes: 100)
            #expect(!UninstalledLeftoversProvider.commandInstalled(name, home: h.root, systemDirs: []), "not executable: \(bin)")
            try h.chmod(bin, 0o755)
            #expect(UninstalledLeftoversProvider.commandInstalled(name, home: h.root, systemDirs: []), "\(bin)")
        }
        let empty = try TempHome()
        #expect(!UninstalledLeftoversProvider.commandInstalled("aider", home: empty.root, systemDirs: []))
        // 家目录以外的地方（Homebrew、PATH 等）由 systemDirs 传进来
        let other = try TempHome()
        try other.file("bin/aider", bytes: 100)
        try other.chmod("bin/aider", 0o755)
        #expect(UninstalledLeftoversProvider.commandInstalled("aider", home: empty.root, systemDirs: [other.url("bin").path]))
    }

    /// QA #2：命令装在 pyenv 的 shim 里，它的 ~/.aider（聊天记录、API 密钥）不是残留。
    @Test func homeFolderOfToolInstalledThroughShimStays() async throws {
        let h = try TempHome()
        try h.file(".aider/chat-history.md", bytes: 20_000)
        try h.file(".aider/oauth-keys.env", bytes: 200)
        try h.file(".pyenv/shims/aider", bytes: 100)
        try h.chmod(".pyenv/shims/aider", 0o755)
        let provider = UninstalledLeftoversProvider(
            minimumBytes: 0, ownName: "someone", isRegistered: { _ in false },
            commandExists: { UninstalledLeftoversProvider.commandInstalled($0, home: $1, systemDirs: []) })
        let out = try await provider.items(in: testEnvironment(h, fda: true, now: Date().addingTimeInterval(30 * 86_400)))
        #expect(out.items.isEmpty, "\(out.items.map(\.ruleID))")
    }

    /// QA #2：Claude 桌面应用也用 ~/.claude（CLAUDE.md、agents、skills），它装着或者系统知道它装在别处，就不动。
    @Test func claudeFolderStaysWhileClaudeAppIsInstalled() async throws {
        let h = try TempHome()
        try h.file(".claude/CLAUDE.md", bytes: 4_000)
        try h.file(".claude/agents/reviewer.md", bytes: 4_000)
        try h.file(".claude/settings.json", bytes: 1_000)
        let desktop = InstalledApp(url: h.url("Applications/Claude.app"), bundleID: "com.anthropic.claudefordesktop", name: "Claude")
        #expect(try await scan(h, apps: [desktop]).isEmpty)
        #expect(try await scan(h, registered: ["com.anthropic.claudefordesktop"]).isEmpty)
    }

    /// QA #2：家目录里的工具文件夹（设置、登录信息、历史记录）工具真不在了也不预勾，说明里写清楚；很小的不合进预勾的那一项。
    @Test func homeFoldersOfToolsAreNeverPreTicked() async throws {
        let h = try TempHome()
        try h.file(".claude/CLAUDE.md", bytes: 4_000)
        try h.file(".aider/oauth-keys.env", bytes: 200)
        try h.file(".codex/auth.json")
        try h.file("Library/Application Support/Codex/x")
        let items = try await scan(h)
        #expect(Set(items.keys) == ["leftover.com.anthropic.claudefordesktop", "leftover.cli.aider", "leftover.com.openai.codex"])
        for item in items.values {
            #expect(item.safety == .review, "\(item.ruleID)")
            #expect(item.consequence.contains("设置、登录信息和历史记录"), "\(item.consequence)")
        }
        #expect(items["leftover.cli.aider"]?.consequence.contains("~/.aider") == true)
        let out = try await UninstalledLeftoversProvider(minimumBytes: 1_000_000, ownName: "someone", isRegistered: { _ in false },
                                                         commandExists: { _, _ in false })
            .items(in: testEnvironment(h, fda: true, now: Date().addingTimeInterval(30 * 86_400)))
        #expect(out.items.isEmpty, "\(out.items.map { ($0.ruleID, $0.paths.map(\.lastPathComponent)) })")
    }

    /// 不在清单里的浏览器靠资料文件认。Chromium 的资料里 Cache、GPUCache、IndexedDB 排在 Login Data 前面，
    /// Cache_Data 动辄几千上万个文件：不往缓存里找，不能因为数到上限就认不出来、把保存的密码和浏览记录预勾上。
    @Test func unknownBrowserWithBigCacheIsNotPreTicked() async throws {
        let h = try TempHome()
        let profile = "Library/Application Support/net.imput.helium/Default"
        try h.file("\(profile)/Login Data", bytes: 40_000)
        try h.file("\(profile)/Bookmarks", bytes: 4_000)
        try h.file("\(profile)/History", bytes: 40_000)
        try h.dir("\(profile)/Cache/Cache_Data")
        for i in 0..<6_000 { try h.file("\(profile)/Cache/Cache_Data/f_\(String(i, radix: 16))", bytes: 1) }
        try h.file("Library/Preferences/net.imput.helium.plist")
        let item = try #require(try await scan(h)["leftover.net.imput.helium"])
        #expect(item.safety == .review, "\(item.consequence)")
        #expect(item.consequence.contains("密码、书签和浏览记录"), "\(item.consequence)")
    }

    /// 沙盒里的浏览器：资料在 Containers/<id>/Data/Library/Application Support/<公司>/<浏览器>/<资料>/ 下面，好几层深。
    @Test func unknownSandboxedBrowserIsNotPreTicked() async throws {
        let h = try TempHome()
        let support = "Library/Containers/com.example.Surf/Data/Library/Application Support"
        try h.file("\(support)/Surf/Default/Login Data", bytes: 40_000)
        try h.file("\(support)/Surf/Default/History", bytes: 40_000)
        try h.file("Library/Containers/com.example.Beta/Data/Library/Application Support/Example/Surf Beta/Profile 1/Web Data",
                   bytes: 40_000)
        let items = try await scan(h)
        for id in ["com.example.Surf", "com.example.Beta"] {
            let item = try #require(items["leftover.\(id)"])
            #expect(item.safety == .review, "\(id): \(item.consequence)")
        }
    }

    /// Cookies、Local State 每个 Electron 应用（Slack、Discord……）都有，不算浏览器资料：卸载了照样建议清。
    @Test func electronAppLeftoverIsNotTakenForABrowser() async throws {
        let h = try TempHome()
        let support = "Library/Application Support/com.example.chat"
        for name in ["Cookies", "Cookies-journal", "Local State", "Preferences", "Local Storage/leveldb/000003.log",
                     "IndexedDB/https_app.example.com_0.indexeddb.leveldb/LOG", "Network/Cookies"] {
            try h.file("\(support)/\(name)", bytes: 10_000)
        }
        try h.file("Library/Preferences/com.example.chat.plist")
        let item = try #require(try await scan(h)["leftover.com.example.chat"])
        #expect(item.safety == .safe, "\(item.consequence)")
    }

    /// 资料文件一层层往下找，找到就停；缓存、网站数据不进去。东西太多、数到上限还没找完：不知道有没有，
    /// 就当可能有，不替用户勾。
    @Test func browserProfileSearchStopsAtItsBudget() async throws {
        let h = try TempHome()
        for i in 0..<40 { try h.file("Library/Application Support/com.example.notes/Notes/\(i)/note.txt", bytes: 10) }
        try h.file("Library/Application Support/com.example.notes/Notes/39/deeper/History", bytes: 10)
        try h.file("Library/Preferences/com.example.notes.plist")
        let root = h.url("Library/Application Support/com.example.notes")
        #expect(UninstalledLeftoversProvider.browserProfileSearch([root], budget: 1_000) == .found)
        #expect(UninstalledLeftoversProvider.browserProfileSearch([root], budget: 20) == .unknown)
        try FileManager.default.removeItem(at: h.url("Library/Application Support/com.example.notes/Notes/39/deeper"))
        #expect(UninstalledLeftoversProvider.browserProfileSearch([root], budget: 1_000) == .none)

        let provider = UninstalledLeftoversProvider(minimumBytes: 0, ownName: "someone", isRegistered: { _ in false },
                                                    commandExists: { _, _ in false }, profileSearchBudget: 20)
        let out = try await provider.items(in: testEnvironment(h, fda: true, now: Date().addingTimeInterval(30 * 86_400)))
        let item = try #require(out.items.first { $0.ruleID == "leftover.com.example.notes" })
        #expect(item.safety == .review, "\(item.consequence)")
    }

    /// QA #2：卸载了的浏览器的资料（密码、书签、浏览记录）不预勾；不在清单里的浏览器按 Login Data 这类文件认出来。
    @Test func browserLeftoversAreNeverPreTicked() async throws {
        let h = try TempHome()
        let brave = "Library/Application Support/BraveSoftware/Brave-Browser/Default"
        for name in ["Login Data", "Bookmarks", "History", "Cookies"] { try h.file("\(brave)/\(name)", bytes: 30_000) }
        try h.file("Library/Application Support/Firefox/Profiles/abc.default-release/logins.json", bytes: 30_000)
        try h.file("Library/Application Support/Firefox/Profiles/abc.default-release/places.sqlite", bytes: 30_000)
        try h.file("Library/Application Support/com.example.Surf/Default/Login Data", bytes: 30_000)
        try h.file("Library/Preferences/com.example.Surf.plist")
        try h.file("Library/Containers/com.duckduckgo.macos.browser/Data/Library/x", bytes: 30_000)
        let items = try await scan(h)
        #expect(Set(items.keys) == ["leftover.com.brave.Browser", "leftover.org.mozilla.firefox", "leftover.com.example.Surf",
                                    "leftover.com.duckduckgo.macos"])
        for item in items.values {
            #expect(item.safety == .review, "\(item.ruleID)")
            #expect(item.consequence.contains("密码、书签和浏览记录"), "\(item.consequence)")
        }
    }

    /// 不认识的 WebKit 浏览器用 Safari 的格式存资料（History.db、Bookmarks.plist、表单记录）：也是浏览器资料，不预勾。
    @Test func safariStyleProfileOfUnknownBrowserIsNotPreTicked() async throws {
        let h = try TempHome()
        let lib = "Library/Containers/com.example.Wave/Data/Library"
        try h.file("\(lib)/Safari/History.db", bytes: 40_000)
        try h.file("\(lib)/Safari/Bookmarks.plist", bytes: 4_000)
        try h.file("\(lib)/Safari/Form Values", bytes: 4_000)
        try h.file("\(lib)/Safari/LastSession.plist", bytes: 4_000)
        try h.file("\(lib)/Cookies/Cookies.binarycookies", bytes: 4_000)
        let item = try #require(try await scan(h)["leftover.com.example.Wave"])
        #expect(item.safety == .review, "\(item.consequence)")
        #expect(item.consequence.contains("密码"), "\(item.consequence)")
        // 只有 Cookies.binarycookies（每个沙盒应用用过网页登录都有）不算浏览器
        let plain = try TempHome()
        try plain.file("Library/Containers/com.example.Notes/Data/Library/Cookies/Cookies.binarycookies", bytes: 40_000)
        let notes = try #require(try await scan(plain)["leftover.com.example.Notes"])
        #expect(notes.safety == .safe, "\(notes.consequence)")
    }

    /// 不认识的 Firefox 分支装在容器里：Profiles/<x> 下面的 places.sqlite、logins.json 找得到。
    @Test func firefoxForkProfileIsFound() async throws {
        let h = try TempHome()
        let support = "Library/Containers/org.example.foxfork/Data/Library/Application Support/Foxfork"
        try h.file("\(support)/Profiles/abc.default-release/places.sqlite", bytes: 40_000)
        try h.file("\(support)/Profiles/abc.default-release/logins.json", bytes: 4_000)
        for i in 0..<300 { try h.file("\(support)/Profiles/abc.default-release/cache2/entries/\(i)", bytes: 1) }
        let item = try #require(try await scan(h)["leftover.org.example.foxfork"])
        #expect(item.safety == .review, "\(item.consequence)")
    }

    /// 不是浏览器的应用有个叫 History 的文件夹（终端的会话记录）：不能说成"保存的密码、书签和浏览记录"。
    /// 资料文件要是文件，同名的文件夹不算。
    @Test func nonBrowserHistoryFolderIsNotCalledABrowser() async throws {
        let h = try TempHome()
        try h.file("Library/Containers/com.example.term/Data/Library/Application Support/Term/History/session-1.txt", bytes: 40_000)
        let item = try #require(try await scan(h)["leftover.com.example.term"])
        #expect(!item.consequence.contains("密码"), "\(item.consequence)")
    }

    /// 一个文件夹里五万个文件：很快停下，结果是"不知道"（不预勾）。
    @Test func hugeFolderStopsQuicklyAndIsUnticked() async throws {
        let h = try TempHome()
        let dir = "Library/Containers/com.example.huge/Data/Library/Application Support/Huge"
        for i in 0..<50_000 { try h.file("\(dir)/blobs/\(i)", bytes: 0) }
        try h.file("\(dir)/z/deeper/Login Data", bytes: 10)
        let clock = ContinuousClock()
        let start = clock.now
        let result = UninstalledLeftoversProvider.browserProfileSearch([h.url("Library/Containers/com.example.huge")])
        let took = clock.now - start
        #expect(result != .none)
        #expect(took < .seconds(3), "took \(took)")
    }

    /// 按 bundle ID 起名的文件夹里还装着应用（Gone Helper.app）：可能还在用，和卸载页（LeftoverFinder）一样不预勾。
    @Test func leftoverHoldingAnAppIsNotPreTicked() async throws {
        let h = try TempHome()
        let old = Date() - 90 * 86_400
        try h.file("Library/Containers/com.qa.gone/Data/blob", bytes: 6_000_000, modified: old)
        let plist = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.qa.gone.helper</string></dict></plist>"#
        let info = try h.file("Library/Application Support/com.qa.gone/Gone Helper.app/Contents/Info.plist", bytes: 0, modified: old)
        try Data(plist.utf8).write(to: info)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: info.path)
        try h.file("Library/Application Support/com.qa.gone/Gone Helper.app/Contents/MacOS/Gone Helper", bytes: 100_000, modified: old)
        try h.file("Library/Preferences/com.qa.gone.plist", bytes: 100, modified: old)
        let provider = UninstalledLeftoversProvider(ownName: "qa-nobody", isRegistered: { _ in false },
                                                    commandExists: { _, _ in false }, systemBundleDirs: false)
        let out = try await provider.items(in: testEnvironment(h, fda: true))
        let support = h.url("Library/Application Support/com.qa.gone").path
        let leftover = try #require(out.items.first { $0.paths.contains { $0.path == support } }, "\(out.items.map { paths($0.paths) })")
        #expect(leftover.isDefaultSelected(running: []) == false, "folder holding Gone Helper.app is pre-ticked by the scan")
        #expect(leftover.consequence.contains("应用"), "\(leftover.consequence)")
    }

    /// 应用在按 bundle ID 起名的残留里往下两层（Application Support/com.qa.gone/bin/tools/Helper.app）：照样列出、不预勾；
    /// 装着应用的小残留也不并进预勾的"零碎残留"那一项。
    @Test func leftoverHoldingANestedAppIsNotPreTicked() async throws {
        let h = try TempHome()
        let old = Date() - 90 * 86_400
        func plist(_ id: String) -> Data {
            Data(#"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>\#(id)</string></dict></plist>"#.utf8)
        }
        try h.file("Library/Application Support/com.qa.gone/blob", bytes: 6_000_000, modified: old)
        // 按 bundle ID 起名的应用支持文件夹要有同一个应用的偏好设置（或容器）才算残留
        try h.file("Library/Preferences/com.qa.gone.plist", bytes: 100, modified: old)
        try plist("com.qa.gone.helper").write(to: try h.file("Library/Application Support/com.qa.gone/bin/tools/Helper.app/Contents/Info.plist", bytes: 0))
        try h.file("Library/Application Support/com.qa.tiny/Tiny Helper.app/Contents/MacOS/t", bytes: 100, modified: old)
        try plist("com.qa.tiny.helper").write(to: try h.file("Library/Application Support/com.qa.tiny/Tiny Helper.app/Contents/Info.plist", bytes: 0))
        try h.file("Library/Preferences/com.qa.tiny.plist", bytes: 100, modified: old)
        for p in try FileManager.default.subpathsOfDirectory(atPath: h.url("Library").path) {
            try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: h.url("Library/" + p).path)
        }
        let provider = UninstalledLeftoversProvider(ownName: "qa-nobody", isRegistered: { _ in false },
                                                    commandExists: { _, _ in false }, systemBundleDirs: false)
        let out = try await provider.items(in: testEnvironment(h, fda: true))
        let ticked = tickedPaths(out.items).map(\.path)
        #expect(!ticked.contains { $0.contains("com.qa.gone") }, "\(out.items.map { ($0.ruleID, $0.safety) })")
        #expect(!ticked.contains { $0.contains("com.qa.tiny") }, "\(out.items.map { ($0.ruleID, $0.safety, paths($0.paths)) })")
        let gone = try #require(out.items.first { $0.paths.contains { $0.path == h.url("Library/Application Support/com.qa.gone").path } },
                                "\(out.items.map { paths($0.paths) })")
        #expect(gone.safety == .review)
    }
}
