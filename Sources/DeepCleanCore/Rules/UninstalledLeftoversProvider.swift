import AppKit
import Foundation

/// 已经卸载的应用留下的数据：沙盒容器、共享容器、设置文件、应用支持文件夹。
/// 只认按 bundle ID 命名的（com.tencent.xinWeChat 这种），而且确认这个应用、它的扩展和登录项都不在了。
public struct UninstalledLeftoversProvider: ItemProvider {
    public let id = "uninstalledLeftovers"
    let minimumBytes: Int64
    let isRegistered: @Sendable (String) -> Bool
    let ownName: String
    let commandExists: @Sendable (String, URL) -> Bool
    let profileSearchBudget: Int
    let systemBundleDirs: Bool

    /// isRegistered：系统还知道有这个应用（装在别处、Xcode 编出来的都算）。
    /// commandExists：这个命令行工具还装着（Homebrew、npm、uv、~/.local/bin……）。
    /// profileSearchBudget：找浏览器资料时每个应用最多看多少个目录项。
    /// systemBundleDirs：家目录以外的输入法、设置面板也算装着（测试家目录不看系统的）。
    public init(minimumBytes: Int64 = 5_000_000, ownName: String = NSUserName(),
                isRegistered: @escaping @Sendable (String) -> Bool = UninstalledLeftoversProvider.launchServicesKnows,
                commandExists: @escaping @Sendable (String, URL) -> Bool = UninstalledLeftoversProvider.commandInstalled,
                profileSearchBudget: Int = 20_000, systemBundleDirs: Bool = true) {
        self.minimumBytes = minimumBytes
        self.isRegistered = isRegistered
        self.ownName = ownName.lowercased()
        self.commandExists = commandExists
        self.profileSearchBudget = profileSearchBudget
        self.systemBundleDirs = systemBundleDirs
    }

    /// 在常见的安装位置找这个命令（坏掉的链接不算）。
    public static func commandInstalled(_ name: String, home: URL) -> Bool {
        commandInstalled(name, home: home, systemDirs: systemCommandDirs())
    }

    /// systemDirs：家目录以外要找的文件夹。测试传空的，结果只看测试家目录，不受这台 Mac 装了什么影响。
    static func commandInstalled(_ name: String, home: URL, systemDirs: [String]) -> Bool {
        let dirs = homeCommandDirs.flatMap { rel in
            PathPattern.isWildcard(rel) ? PathPattern.expand("~/" + rel, home: home).map(\.path)
                                        : [home.appending(path: rel, directoryHint: .isDirectory).path]
        } + systemDirs
        return dirs.contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(name)") }
    }

    /// 家目录里装命令的地方（可以带 *）。从 Finder 打开的应用 PATH 很短，看不到 shell 配置里加的这些：
    /// 包管理器的 bin、pyenv / rbenv / mise / asdf 的 shim、版本管理器装的每个版本、`pip install --user`。
    static let homeCommandDirs = [
        ".local/bin", "bin", ".cargo/bin", "go/bin", ".bun/bin", ".deno/bin", ".npm-global/bin", ".npm-packages/bin", ".volta/bin",
        ".yarn/bin", "Library/pnpm", ".local/share/pnpm", ".orbstack/bin", ".lmstudio/bin", ".pixi/bin", ".rye/shims",
        ".proto/shims", ".proto/bin", ".pyenv/shims", ".rbenv/shims", ".nodenv/shims", ".goenv/shims", ".jenv/shims",
        ".local/share/mise/shims", ".asdf/shims", ".nix-profile/bin", ".dotnet/tools", ".juliaup/bin", ".rvm/bin",
        ".claude/local",  // Claude Code 早期的"本地安装"
        "miniforge3/bin", "miniconda3/bin", "anaconda3/bin", "mambaforge/bin", "micromamba/bin",
        ".nvm/versions/node/*/bin", ".pyenv/versions/*/bin", ".rbenv/versions/*/bin", ".nodenv/versions/*/bin",
        ".local/share/mise/installs/*/*/bin", ".asdf/installs/*/*/bin", ".local/share/fnm/node-versions/*/installation/bin",
        ".fnm/node-versions/*/installation/bin", "Library/Application Support/fnm/node-versions/*/installation/bin",
        "Library/Python/*/bin", ".gem/ruby/*/bin", ".sdkman/candidates/*/current/bin",
        "miniforge3/envs/*/bin", "miniconda3/envs/*/bin", "anaconda3/envs/*/bin", "mambaforge/envs/*/bin", ".conda/envs/*/bin",
    ]

    /// 家目录以外的：Homebrew、MacPorts、Nix、系统自带的，终端的 PATH 里还有 /etc/paths 和 /etc/paths.d 写的，再加上自己的 PATH。
    static func systemCommandDirs() -> [String] {
        var dirs = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/local/sbin", "/opt/local/bin", "/opt/local/sbin",
                    "/usr/bin", "/bin", "/nix/var/nix/profiles/default/bin", "/run/current-system/sw/bin"]
        dirs += ["/opt/homebrew/Caskroom/*/*/bin", "/opt/homebrew/Caskroom/*/base/envs/*/bin", "/etc/profiles/per-user/*/bin"]
            .flatMap { PathPattern.expand($0, home: URL(filePath: "/")).map(\.path) }
        let pathsD = ((try? FileManager.default.contentsOfDirectory(atPath: "/etc/paths.d")) ?? []).map { "/etc/paths.d/\($0)" }
        for file in ["/etc/paths"] + pathsD {
            let text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
            dirs += text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("/") }
        }
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return dirs
    }

    public static func launchServicesKnows(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    static let displayNames: [String: String] = [
        "com.tencent.xinwechat": tr("微信"), "com.microsoft.teams2": "Microsoft Teams",
        "com.pdfeditor.pdfeditormac": "PDFgear", "com.openai.codex": "Codex", "com.duckduckgo.macos": "DuckDuckGo",
        "com.canva.affinity": "Affinity", "com.adobe.growthsdk": "Adobe", "com.adobe.ngl": "Adobe",
        "com.google.geminimacos": "Gemini", "com.microsoft.powerpoint": "PowerPoint", "com.microsoft.word": "Word",
        "com.microsoft.excel": "Excel", "com.microsoft.outlook": "Outlook", "com.microsoft.onenote.mac": "OneNote",
    ]
    /// 一家出很多不相干应用的公司：装着 Chrome 不等于 Gemini 也装着。只有同一个产品、或者共用的更新程序才算在用。
    static let multiProductVendors: Set<String> = ["com.google", "com.microsoft", "com.tencent", "com.amazon", "com.alibaba",
                                                   "com.bytedance", "com.baidu", "com.openai"]
    static let sharedHelperWords = ["keystone", "update", "autoupdate", "errorreporting", "crashreporter", "bugly", "helper",
                                    "common", "shared"]
    /// 按公司起名的文件夹：同一家的任何应用（比如 Firefox 开发者版）装着都算在用。
    static let vendorWideFolders: Set<String> = ["mozilla", "firefox", "openai", "chromium", "bravesoftware"]

    /// 家目录里的隐藏文件夹（命令行工具和 AI 工具常放这里）：路径 → (名字, 应用的 bundle ID, 命令, 应用名)。
    /// 应用、命令、同名应用都不在了才算残留。不认识的一律不动（.ssh、.aws 这类永远不在清单里）。
    static let homeFolders: [(path: String, name: String, ids: [String], commands: [String], apps: [String])] = [
        (".codex", "Codex", ["com.openai.codex"], ["codex"], ["Codex"]),
        (".cursor", "Cursor", ["com.todesktop.230313mzl4w4u92"], ["cursor", "cursor-agent"], ["Cursor"]),
        (".windsurf", "Windsurf", ["com.exafunction.windsurf"], ["windsurf"], ["Windsurf"]),
        (".codeium", "Windsurf", ["com.exafunction.windsurf"], ["windsurf"], ["Windsurf"]),
        (".orca", "Orca", ["com.stablyai.orca"], ["orca"], ["Orca"]),
        (".config/zed", "Zed", ["dev.zed.Zed", "dev.zed.Zed-Preview"], ["zed"], ["Zed", "Zed Preview"]),
        (".antigravity", "Antigravity", ["com.google.antigravity"], ["agy", "antigravity"], ["Antigravity"]),
        (".gemini", "Gemini CLI", ["com.google.antigravity", "com.google.GeminiMacOS"], ["gemini", "agy", "antigravity"],
         ["Antigravity", "Gemini"]),
        (".ollama", "Ollama", ["com.electron.ollama"], ["ollama"], ["Ollama"]),
        (".lmstudio", "LM Studio", ["ai.elementlabs.lmstudio"], ["lms"], ["LM Studio"]),
        (".kiro", "Kiro", ["dev.kiro.desktop"], ["kiro"], ["Kiro"]),
        (".trae", "Trae", ["com.trae.app"], ["trae"], ["Trae"]),
        (".vscode", "VS Code", ["com.microsoft.VSCode"], ["code"], ["Visual Studio Code"]),
        (".vscode-insiders", "VS Code Insiders", ["com.microsoft.VSCodeInsiders"], ["code-insiders"], ["Visual Studio Code - Insiders"]),
        (".warp", "Warp", ["dev.warp.Warp-Stable", "dev.warp.Warp"], ["warp"], ["Warp"]),
        (".orbstack", "OrbStack", ["dev.kdrag0n.MacVirt"], ["orb", "orbctl"], ["OrbStack"]),
        (".rd", "Rancher Desktop", ["io.rancherdesktop.app"], ["rdctl"], ["Rancher Desktop"]),
        (".zoomus", "Zoom", ["us.zoom.xos"], [], ["zoom.us"]),
        // Claude 桌面应用里也有 Claude Code，一样用 ~/.claude
        (".claude", "Claude Code", ["com.anthropic.claudefordesktop"], ["claude"], ["Claude"]),
        (".aider", "Aider", [], ["aider"], []),
    ]
    /// 按应用名起名的应用支持文件夹：文件夹名 → (显示名, 这个应用可能的 bundle ID)。只认清单里的。
    static let knownFolders: [(folder: String, name: String, ids: [String])] = [
        ("Zed", "Zed", ["dev.zed.Zed", "dev.zed.Zed-Preview"]),
        ("orca", "Orca", ["com.stablyai.orca"]),
        ("Codex", "Codex", ["com.openai.codex"]),
        ("OpenAI", "ChatGPT", ["com.openai.chat"]),
        ("GitHub Desktop", "GitHub Desktop", ["com.github.GitHubClient"]),
        ("Podman Desktop", "Podman Desktop", ["io.podmandesktop.PodmanDesktop", "io.podman_desktop.PodmanDesktop"]),
        ("Arc", "Arc", ["company.thebrowser.Browser"]),
        ("BraveSoftware", "Brave", ["com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly"]),
        ("Chromium", "Chromium", ["org.chromium.Chromium"]),
        ("Vivaldi", "Vivaldi", ["com.vivaldi.Vivaldi"]),
        ("Vivaldi Snapshot", "Vivaldi Snapshot", ["com.vivaldi.Vivaldi.snapshot"]),
        ("Microsoft Edge", "Microsoft Edge", ["com.microsoft.edgemac"]),
        ("Microsoft Edge Beta", "Microsoft Edge Beta", ["com.microsoft.edgemac.Beta"]),
        ("Microsoft Edge Canary", "Microsoft Edge Canary", ["com.microsoft.edgemac.Canary"]),
        ("Microsoft Edge Dev", "Microsoft Edge Dev", ["com.microsoft.edgemac.Dev"]),
        ("Mozilla", "Firefox", ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
                                "org.mozilla.thunderbird"]),
        ("Firefox", "Firefox", ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly"]),
        ("Antigravity", "Antigravity", ["com.google.antigravity"]),
        ("BetterDisplay", "BetterDisplay", ["pro.betterdisplay.BetterDisplay"]),
        ("ZoomUpdater", "Zoom", ["us.zoom.xos"]), ("zoom.us", "Zoom", ["us.zoom.xos"]),
        ("Cursor", "Cursor", ["com.todesktop.230313mzl4w4u92"]),
        ("Code", "VS Code", ["com.microsoft.VSCode"]),
        ("Code - Insiders", "VS Code Insiders", ["com.microsoft.VSCodeInsiders"]),
        ("Windsurf", "Windsurf", ["com.exafunction.windsurf"]),
        ("Slack", "Slack", ["com.tinyspeck.slackmacgap"]),
        ("discord", "Discord", ["com.hnc.Discord"]),
        ("Notion", "Notion", ["notion.id"]),
        ("Spotify", "Spotify", ["com.spotify.client"]),
        ("Postman", "Postman", ["com.postmanlabs.mac"]),
        ("Figma", "Figma", ["com.figma.Desktop"]),
        ("Ollama", "Ollama", ["com.electron.ollama"]),
        ("LM Studio", "LM Studio", ["ai.elementlabs.lmstudio"]),
        ("obsidian", "Obsidian", ["md.obsidian"]),
        ("Zotero", "Zotero", ["org.zotero.zotero"]),
        ("LarkShell", tr("飞书"), ["com.electron.lark", "com.bytedance.lark", "com.larksuite.larkApp"]),
        ("Sogou", tr("搜狗输入法"), ["com.sogou.inputmethod.sogou"]),
    ]
    /// 浏览器的 bundle ID（前缀）。资料里有保存的密码、书签和浏览记录：卸载了也不替用户勾。
    static let browserIDs = ["company.thebrowser", "com.brave.browser", "org.chromium", "com.vivaldi", "com.microsoft.edgemac",
                             "org.mozilla", "com.duckduckgo.macos", "com.operasoftware", "com.kagi.kagimacos", "app.zen-browser",
                             "com.google.chrome", "org.torproject", "io.gitlab.librewolf-community", "net.waterfox",
                             "ru.yandex.desktop.yandex-browser", "com.naver.whale", "com.sigmaos"]
    /// 只有浏览器资料里才有的文件：不在清单里的浏览器靠它认。Chromium 系的密码库、浏览记录、自动填充、书签，
    /// Firefox 系的密码库、密钥、浏览记录和表单记录。Cookies、Local State 不算：每个 Electron 应用（Slack、Discord、
    /// VS Code）都有，算上的话它们卸载后的数据都会被说成"有保存的密码"。
    /// WebKit 系（Safari 的格式，Orion 这类浏览器也用）的浏览记录、书签、上次打开的网页、表单记录。
    /// 只认文件，不认文件夹：终端、聊天应用常有个叫 History 的文件夹，那不是浏览器。
    /// Cookies.binarycookies 不算：每个沙盒应用的容器里都有（用过网页登录就有）。
    static let browserProfileFiles: Set<String> = ["Login Data", "Login Data For Account", "History", "Web Data", "Bookmarks",
                                                   "Favicons", "Top Sites", "logins.json", "key4.db", "places.sqlite",
                                                   "formhistory.sqlite",
                                                   "History.db", "Bookmarks.plist", "LastSession.plist", "TopSites.plist",
                                                   "Form Values", "CloudTabs.db", "PerSitePreferences.db"]
    /// 自己带的钥匙串（存密码的）：浏览器和密码管理器会有。
    static let keychainExtensions: Set<String> = ["keychain", "keychain-db"]

    /// 是浏览器资料里才有的文件（不是文件夹）。
    static func isBrowserProfileFile(_ url: URL, isDirectory: Bool) -> Bool {
        guard !isDirectory else { return false }
        return browserProfileFiles.contains(url.lastPathComponent) || keychainExtensions.contains(url.pathExtension.lowercased())
    }
    /// 找资料时不进去的文件夹：缓存、网站数据、崩溃报告、扩展（动辄几万个文件，不会有资料文件）。
    static let profileSearchSkipped: Set<String> = AppDataCachesProvider.cacheNames.union([
        "Caches", "Logs", "WebKit", "HTTPStorages", "IndexedDB", "Service Worker", "blob_storage", "Crashpad", "Local Storage",
        "Session Storage", "Shared Dictionary", "File System", "databases", "Extensions", "Extension State", "DawnCache",
        "OptGuideOnDeviceModel", "Safe Browsing", "WidevineCdm", "cache2", "startupCache", "storage", "crashes", "minidumps",
        "node_modules", ".git",
    ])
    /// 这些地方不会有浏览器资料，不用找：只看 Application Support 和容器这类放应用数据的地方。
    static let profileFreeDirs: Set<String> = ["Caches", "Logs", "HTTPStorages", "WebKit", "Saved Application State", "Preferences"]
    /// 资料最深的地方：Containers/<id>/Data/Library/Application Support/<公司>/<浏览器>/<资料>/Login Data。
    static let profileSearchDepth = 7

    static func isBrowser(_ id: String) -> Bool {
        let l = id.lowercased()
        return browserIDs.contains { l == $0 || l.hasPrefix($0 + ".") }
    }

    /// 不在"应用程序"里、但也算装着的东西：输入法、系统设置面板。
    static let extraBundleDirs = ["/Library/Input Methods", "Library/Input Methods", "/Library/PreferencePanes",
                                  "Library/PreferencePanes", "/Applications/Utilities"]

    /// 和 bundle ID 同名的其他资料文件夹。
    static let otherDirs = ["Application Support", "Caches", "Preferences", "Saved Application State",
                            "HTTPStorages", "WebKit", "Logs"]

    /// 去掉团队号前缀（UBF8T346G9.）和 group. 前缀。
    static func strip(_ name: String) -> String {
        var s = name
        while true {
            if s.hasPrefix("group.") { s.removeFirst(6); continue }
            if s.hasPrefix("groups.") { s.removeFirst(7); continue }
            let parts = s.split(separator: ".", maxSplits: 1)
            if parts.count == 2, parts[0].count == 10, parts[0].allSatisfy({ $0.isUppercase || $0.isNumber }),
               parts[0].contains(where: \.isNumber) || parts[0].allSatisfy(\.isUppercase) {
                s = String(parts[1]); continue
            }
            return s
        }
    }

    static func components(_ id: String, _ n: Int) -> String? {
        let parts = id.split(separator: ".")
        return parts.count >= n ? parts.prefix(n).joined(separator: ".") : nil
    }

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        guard env.hasFullDiskAccess else { return ProviderOutput(items: [], softPaths: []) }
        let extra = Self.extraBundleDirs.filter { systemBundleDirs || !$0.hasPrefix("/") }.flatMap { path -> [String] in
            let dir = path.hasPrefix("/") ? URL(filePath: path) : env.home.appending(path: path, directoryHint: .isDirectory)
            return LibraryCachesProvider.children(of: dir).compactMap { Self.bundleID(of: dir.appending(path: $0)) }
        }
        let known = Set((env.installedApps.map(\.bundleID) + env.installedApps.flatMap { Self.embeddedBundleIDs(of: $0.url) }
                         + env.runningBundleIDs + extra).map { $0.lowercased() })
        let knownKeys = Set(known.compactMap { Self.components($0, 3) })
        let vendors = Set(known.compactMap { Self.components($0, 2) })
        let names = Set(env.installedApps.flatMap { [$0.name.lowercased(), $0.url.deletingPathExtension().lastPathComponent.lowercased()] })

        func inUse(_ id: String) -> Bool {
            let l = id.lowercased()
            // Apple 的（快捷指令还用着旧名字 is.workflow）、我们自己的、用户自己编的应用都不算
            if l.contains("com.apple") || l.hasPrefix("is.workflow") || l.contains("deepclean") || l.contains("macslim") { return true }
            if ownName.count >= 3, l.contains(ownName) { return true }
            // 同一家还有应用装着：扩展、辅助程序常换名字，宁可不动。
            // 一家出很多应用的大公司例外：只认同一个产品，或者共用的更新、崩溃报告程序
            if let vendor = Self.components(l, 2), vendors.contains(vendor) {
                guard Self.multiProductVendors.contains(vendor) else { return true }
                let product = l.split(separator: ".").dropFirst(2).first.map(String.init) ?? ""
                if Self.sharedHelperWords.contains(where: { product.contains($0) }) { return true }
            }
            if known.contains(where: { l == $0 || l.hasPrefix($0 + ".") || $0.hasPrefix(l + ".") }) { return true }
            if let key = Self.components(l, 3), knownKeys.contains(key) { return true }
            if l.split(separator: ".").contains(where: { names.contains(String($0)) }) { return true }
            var parts = id.split(separator: ".")
            while parts.count >= 3 {
                if isRegistered(parts.joined(separator: ".")) { return true }
                parts.removeLast()
            }
            return false
        }

        let library = env.home.appending(path: "Library", directoryHint: .isDirectory)
        var order: [String] = []
        var keys: [String: String] = [:]  // 小写 key → 第一次见到的写法
        var paths: [String: [URL]] = [:]
        var titles: [String: String] = [:]
        var allIDs: [String: [String]] = [:]  // 小写 key → 这个应用所有可能的 bundle ID（小写）
        var owners: [String: [String]] = [:]  // 小写 key → 原样的 bundle ID（清理前检查是不是在运行）
        var homeDirs: [String: [String]] = [:]  // 小写 key → 家目录里的工具文件夹（~/.claude）
        func add(_ url: URL, key: String) {
            let l = key.lowercased()
            if keys[l] == nil { keys[l] = key; order.append(l) }
            let path = url.standardizedFileURL.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !(paths[l] ?? []).contains(where: {
                $0.standardizedFileURL.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/")) == path
            }) { paths[l, default: []].append(url) }
        }
        let containers = library.appending(path: "Containers", directoryHint: .isDirectory)
        for name in LibraryCachesProvider.children(of: containers) {
            let id = Self.strip(name)
            guard let key = Self.components(id, 3), !inUse(id) else { continue }
            add(containers.appending(path: name, directoryHint: .isDirectory), key: key)
        }
        // 应用支持文件夹：按 bundle ID 起名的和容器一样判断；按应用名起名的只认清单里的
        let support = library.appending(path: "Application Support", directoryHint: .isDirectory)
        let supportNames = LibraryCachesProvider.children(of: support)
        let prefs = Set(LibraryCachesProvider.children(of: library.appending(path: "Preferences", directoryHint: .isDirectory))
            .filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(6)).lowercased() })
        for name in supportNames {
            let id = Self.strip(name)
            guard let key = Self.components(id, 3), !inUse(id) else { continue }
            let k = key.lowercased()
            guard keys[k] != nil || prefs.contains(where: { $0 == k || $0.hasPrefix(k + ".") }) else { continue }
            add(support.appending(path: name, directoryHint: .isDirectory), key: key)
        }
        func appInUse(_ id: String) -> Bool {
            let l = id.lowercased()
            return known.contains { l == $0 || l.hasPrefix($0 + ".") } || isRegistered(id)
        }
        func vendorInUse(_ ids: [String]) -> Bool {
            let vendors = Set(ids.compactMap { Self.components($0.lowercased(), 2) })
            return known.contains { k in vendors.contains { k.hasPrefix($0 + ".") } }
        }
        func nameInstalled(_ name: String) -> Bool {
            let n = name.lowercased()
            return names.contains(n) || names.contains { $0.hasPrefix(n + " ") }
        }
        for entry in Self.knownFolders {
            guard let folder = supportNames.first(where: { $0.lowercased() == entry.folder.lowercased() }),
                  !nameInstalled(entry.folder), !nameInstalled(entry.name), !entry.ids.contains(where: appInUse),
                  !(Self.vendorWideFolders.contains(entry.folder.lowercased()) && vendorInUse(entry.ids)) else { continue }
            let key = entry.ids[0]
            add(support.appending(path: folder, directoryHint: .isDirectory), key: key)
            titles[key.lowercased()] = entry.name
            allIDs[key.lowercased()] = entry.ids.map { $0.lowercased() }
            owners[key.lowercased()] = entry.ids
            for dir in ["Caches", "Logs"] {
                let url = library.appending(path: "\(dir)/\(folder)", directoryHint: .isDirectory)
                if FileSystem.lexists(url) { add(url, key: key) }
            }
        }

        // 家目录里的隐藏文件夹
        for entry in Self.homeFolders {
            let url = env.home.appending(path: entry.path, directoryHint: .isDirectory)
            guard FileSystem.isRealDirectory(url), !entry.ids.contains(where: appInUse), !entry.apps.contains(where: nameInstalled),
                  !entry.commands.contains(where: { commandExists($0, env.home) }) else { continue }
            let key = entry.ids.first ?? "cli.\(entry.commands[0])"
            add(url, key: key)
            homeDirs[key.lowercased(), default: []].append("~/" + entry.path)
            titles[key.lowercased()] = titles[key.lowercased()] ?? entry.name
            allIDs[key.lowercased()] = Array(Set((allIDs[key.lowercased()] ?? [key.lowercased()]) + entry.ids.map { $0.lowercased() }))
            owners[key.lowercased()] = Array(Set((owners[key.lowercased()] ?? []) + entry.ids))
        }

        // 共享容器常被几个应用一起用（WhatsApp 用 Facebook 的）：只跟着确认卸载了的应用走
        let groups = library.appending(path: "Group Containers", directoryHint: .isDirectory)
        for name in LibraryCachesProvider.children(of: groups) {
            let id = Self.strip(name)
            guard let key = Self.components(id, 3)?.lowercased(), keys[key] != nil, !inUse(id) else { continue }
            add(groups.appending(path: name, directoryHint: .isDirectory), key: keys[key]!)
        }
        for dir in Self.otherDirs {
            let parent = library.appending(path: dir, directoryHint: .isDirectory)
            for name in LibraryCachesProvider.children(of: parent) {
                let l = name.lowercased()
                guard let key = order.first(where: { k in
                    (allIDs[k] ?? [k]).contains { l == $0 || l.hasPrefix($0 + ".") }
                }) else { continue }
                add(parent.appending(path: name, directoryHint: .inferFromPath), key: keys[key]!)
            }
        }

        var items: [CleanItem] = []
        var small: [(name: String, paths: [URL])] = []
        let recentCutoff = env.now.addingTimeInterval(-Self.recentDays * 86_400)
        for l in order {
            let found = paths[l]!.sorted { $0.path < $1.path }
            let sizes = found.map { DiskUsage.allocatedSize(of: $0) }
            let bytes = sizes.reduce(Int64(0)) { $0 + $1.bytes }
            // 里面装着应用（它的辅助程序、自带的工具）：可能还在用，不是残留。和卸载页（LeftoverFinder）一样不替用户勾
            let holdsApp = sizes.contains(where: \.holdsApp)
            let key = keys[l]!
            let name = titles[l] ?? Self.displayNames[l] ?? key
            // 最近几天还有程序在写：可能还在用（装在外接盘上、自己编的、命令行版），列出来但不默认勾选
            let recent = Self.modified(found, since: recentCutoff)
            // 浏览器资料（密码、书签、浏览记录）和家目录里的工具文件夹（设置、登录信息、历史记录）是用户自己的东西，
            // 而且工具可能装在我们找不到的地方：都不替用户勾
            let dotDirs = homeDirs[l] ?? []
            let profile = ([l] + (allIDs[l] ?? [])).contains(where: Self.isBrowser)
                ? .found : Self.browserProfileSearch(found, budget: profileSearchBudget)
            let browser = profile == .found
            // 东西太多、没找完：不知道里面有没有保存的密码和浏览记录，也不替用户勾
            let unsure = profile == .unknown
            guard bytes >= minimumBytes else {
                // 合成的那一项是预勾的，不放这些；这么小也不值得单独列
                if !recent && !browser && !unsure && !holdsApp && dotDirs.isEmpty { small.append((name, found)) }
                continue
            }
            let ownerIDs = (owners[l] ?? [key]).filter { !$0.hasPrefix("cli.") }.sorted()
            let dirs = dotDirs.joined(separator: tr("、"))
            let consequence = if browser {
                tr("没找到 \(name)，但这里有它保存的密码、书签和浏览记录，所以不替你勾。确定不要了再勾上")
            } else if !dotDirs.isEmpty {
                tr("没找到 \(name)，但它可能装在 Mac瘦身找不到的地方。\(dirs) 里有它的设置、登录信息和历史记录，可能还有你自己写的配置，所以不替你勾")
            } else if holdsApp {
                tr("没找到 \(name)，但这里面还装着应用（比如它的辅助程序），可能还在用，所以不替你勾。确定不要了再勾上")
            } else if recent {
                tr("没找到 \(name)，但最近几天还有程序在改这些文件，可能还在用（比如装在外接磁盘上）。确定不用了再勾上")
            } else if unsure {
                tr("没找到 \(name)。这里文件太多，没法确认有没有它保存的密码和浏览记录，所以不替你勾。确定不要了再勾上")
            } else {
                tr("\(name) 已经卸载了，这是它留下的数据（包括聊天记录和设置）。先移到废纸篓，清空前都能找回")
            }
            items.append(CleanItem(
                ruleID: "leftover.\(key)", title: tr("\(name)（已卸载）留下的数据"), category: .apps,
                safety: recent || browser || unsure || holdsApp || !dotDirs.isEmpty ? .review : .safe, action: .trash, paths: found,
                ownerBundleIDs: ownerIDs, consequence: consequence))
        }
        // 几 KB 的残留（卸载了的应用留下的空文件夹、设置文件）合成一项
        if !small.isEmpty {
            items.append(CleanItem(
                ruleID: "leftover.small", title: tr("其他已卸载应用的残留"), category: .apps, safety: .safe, action: .trash,
                paths: small.flatMap(\.paths),
                consequence: tr("这些应用已经卸载了：\(small.map(\.name).joined(separator: tr("、")))。留下的都是小文件夹和设置文件")))
        }
        return ProviderOutput(items: items, softPaths: [])
    }

    static let recentDays: Double = 3

    /// 这些文件夹里（看三层、最多几千项）有没有在 since 之后改过的文件。只看文件，不看文件夹自己的修改时间：
    /// 在 Mac瘦身 里移到废纸篓再恢复会改文件夹的修改时间，那不是有程序在用。
    static func modified(_ urls: [URL], since: Date) -> Bool {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        func changed(_ v: URLResourceValues) -> Bool {
            v.isDirectory != true && (v.contentModificationDate.map { $0 > since } ?? false)
        }
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if changed(values) { return true }
            guard values.isDirectory == true,
                  let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                                         errorHandler: { _, _ in true }) else { continue }
            var seen = 0
            for case let child as URL in e {
                seen += 1
                if seen > 5_000 { break }
                if e.level > 3 { e.skipDescendants(); continue }
                if let v = try? child.resourceValues(forKeys: Set(keys)), changed(v) { return true }
            }
        }
        return false
    }

    enum ProfileSearch: Equatable { case found, none, unknown }

    /// 这些文件夹里有没有浏览器资料。一层一层往下找（资料文件在浅处，先看完一层再往下），不进缓存这类文件夹，
    /// 不跟随符号链接。看了 budget 个目录项还没找完：unknown。
    static func browserProfileSearch(_ urls: [URL], budget: Int = 20_000) -> ProfileSearch {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        var queue = urls.filter { !profileFreeDirs.contains($0.deletingLastPathComponent().lastPathComponent)
            && FileSystem.isRealDirectory($0) }.map { (url: $0, depth: 0) }
        var seen = 0
        var next = 0
        while next < queue.count {
            guard seen < budget else { return .unknown }
            let (dir, depth) = queue[next]
            next += 1
            guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { continue }
            seen += entries.count
            let values = entries.map { (url: $0, v: try? $0.resourceValues(forKeys: Set(keys))) }
            if values.contains(where: { isBrowserProfileFile($0.url, isDirectory: $0.v?.isDirectory == true) }) { return .found }
            guard depth < profileSearchDepth else { continue }
            for (entry, v) in values where !profileSearchSkipped.contains(entry.lastPathComponent) {
                guard let v, v.isDirectory == true, v.isSymbolicLink != true, entry.pathExtension != "app" else { continue }
                queue.append((entry, depth + 1))
            }
        }
        return .none
    }

    static func bundleID(of bundle: URL) -> String? {
        let plist = bundle.appending(path: "Contents/Info.plist", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return info["CFBundleIdentifier"] as? String
    }

    /// 应用里自带的扩展、登录项、辅助程序的 bundle ID：它们的容器也算这个应用的。
    static func embeddedBundleIDs(of app: URL) -> [String] {
        let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
        var ids: [String] = []
        for sub in ["PlugIns", "Extensions", "Library/LoginItems", "XPCServices", "Helpers", "Library/LaunchServices"] {
            let dir = contents.appending(path: sub, directoryHint: .isDirectory)
            for name in LibraryCachesProvider.children(of: dir) {
                let plist = dir.appending(path: "\(name)/Contents/Info.plist", directoryHint: .notDirectory)
                if let data = try? Data(contentsOf: plist),
                   let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                   let id = info["CFBundleIdentifier"] as? String {
                    ids.append(id)
                }
            }
        }
        return ids
    }
}
