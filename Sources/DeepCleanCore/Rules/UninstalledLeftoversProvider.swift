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

    /// isRegistered：系统还知道有这个应用（装在别处、Xcode 编出来的都算）。
    /// commandExists：这个命令行工具还装着（Homebrew、npm、uv、~/.local/bin……）。
    public init(minimumBytes: Int64 = 5_000_000, ownName: String = NSUserName(),
                isRegistered: @escaping @Sendable (String) -> Bool = UninstalledLeftoversProvider.launchServicesKnows,
                commandExists: @escaping @Sendable (String, URL) -> Bool = UninstalledLeftoversProvider.commandInstalled) {
        self.minimumBytes = minimumBytes
        self.isRegistered = isRegistered
        self.ownName = ownName.lowercased()
        self.commandExists = commandExists
    }

    /// 在常见的安装位置找这个命令（坏掉的链接不算）。
    public static func commandInstalled(_ name: String, home: URL) -> Bool {
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin", "/bin"]
        dirs += [".local/bin", "bin", ".cargo/bin", "go/bin", ".bun/bin", ".deno/bin", ".npm-global/bin", ".volta/bin",
                 "Library/pnpm", ".orbstack/bin", ".lmstudio/bin", ".pixi/bin", "miniforge3/bin", "miniconda3/bin", "anaconda3/bin"]
            .map { home.appending(path: $0, directoryHint: .isDirectory).path }
        dirs += ["~/.nvm/versions/node/*/bin", "/opt/homebrew/Caskroom/*/*/bin", "~/miniforge3/envs/*/bin", "~/miniconda3/envs/*/bin",
                 "/opt/homebrew/Caskroom/*/base/envs/*/bin"]
            .flatMap { PathPattern.expand($0, home: home).map(\.path) }
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return dirs.contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(name)") }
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
        (".claude", "Claude Code", [], ["claude"], []),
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
        let extra = Self.extraBundleDirs.flatMap { path -> [String] in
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
            let bytes = found.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: $1).bytes }
            let key = keys[l]!
            let name = titles[l] ?? Self.displayNames[l] ?? key
            // 最近几天还有程序在写：可能还在用（装在外接盘上、自己编的、命令行版），列出来但不默认勾选
            let recent = Self.modified(found, since: recentCutoff)
            guard bytes >= minimumBytes else {
                if !recent { small.append((name, found)) }
                continue
            }
            let ownerIDs = (owners[l] ?? [key]).filter { !$0.hasPrefix("cli.") }.sorted()
            items.append(CleanItem(
                ruleID: "leftover.\(key)", title: tr("\(name)（已卸载）留下的数据"), category: .apps,
                safety: recent ? .review : .safe, action: .trash, paths: found, ownerBundleIDs: ownerIDs,
                consequence: recent
                    ? tr("没找到 \(name)，但最近几天还有程序在改这些文件，可能还在用（比如装在外接磁盘上）。确定不用了再勾上")
                    : tr("\(name) 已经卸载了，这是它留下的数据（包括聊天记录和设置）。先移到废纸篓，清空前都能找回")))
        }
        // 几 KB 的残留（卸载了的浏览器留下的空文件夹、设置文件）合成一项
        if !small.isEmpty {
            items.append(CleanItem(
                ruleID: "leftover.small", title: tr("其他已卸载应用的残留"), category: .apps, safety: .safe, action: .trash,
                paths: small.flatMap(\.paths),
                consequence: tr("这些应用已经卸载了：\(small.map(\.name).joined(separator: tr("、")))。留下的都是小文件夹和设置文件")))
        }
        return ProviderOutput(items: items, softPaths: [])
    }

    static let recentDays: Double = 3

    /// 这些文件夹里（看三层、最多几千项）有没有在 since 之后改过的。
    static func modified(_ urls: [URL], since: Date) -> Bool {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        for url in urls {
            if let d = try? url.resourceValues(forKeys: Set(keys)).contentModificationDate, d > since { return true }
            guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                                         errorHandler: { _, _ in true }) else { continue }
            var seen = 0
            for case let child as URL in e {
                seen += 1
                if seen > 5_000 { break }
                if e.level > 3 { e.skipDescendants(); continue }
                if let d = try? child.resourceValues(forKeys: Set(keys)).contentModificationDate, d > since { return true }
            }
        }
        return false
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
