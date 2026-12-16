import Foundation

/// 应用放在自己数据文件夹（Application Support、沙盒容器）里的网页、图形、脚本缓存。
/// 飞书、VS Code、Obsidian 这类 Electron 应用都内嵌 Chromium，缓存文件夹的名字是固定的。
/// 只认这些名字；聊天记录、Cookie、设置、数据库一律不碰。
public struct AppDataCachesProvider: ItemProvider {
    public let id = "appDataCaches"
    let minimumBytes: Int64

    public init(minimumBytes: Int64 = 5_000_000) {
        self.minimumBytes = minimumBytes
    }

    /// Chromium 的缓存文件夹，在哪一层都算。
    static let cacheNames: Set<String> = [
        "Cache", "Code Cache", "GPUCache", "DawnWebGPUCache", "DawnGraphiteCache", "GraphiteDawnCache",
        "GrShaderCache", "ShaderCache", "component_crx_cache",
    ]
    /// VS Code 一家（Cursor、Antigravity 等）在应用文件夹第一层放的缓存。
    static let topLevelNames: Set<String> = ["CachedData", "CachedExtensionVSIXs"]
    /// 不看的文件夹：Chrome 有自己的规则，JetBrains 有自己的规则，我们自己的不动。
    static let skippedApps: Set<String> = ["Google", "JetBrains", "Deep Clean", "MacSlim"]
    /// 不往里走的文件夹：里面都是代码包，不会有缓存，走进去很慢。
    static let prunedNames: Set<String> = ["node_modules", ".git", "site-packages", "IndexedDB", "Local Storage",
                                          "vm_bundles", "envs", ".prepared_packages"]
    static let maxDepth = 7

    /// 文件夹名和应用对不上的，在这里写明主人。
    static let knownOwners: [String: String] = [
        "LarkShell": "com.electron.lark", "Lark": "com.electron.lark", "Code": "com.microsoft.VSCode",
        "Claude": "com.anthropic.claudefordesktop", "BraveSoftware": "com.brave.Browser",
        "Microsoft Edge": "com.microsoft.edgemac", "Arc": "company.thebrowser.Browser",
        "baidunetdisk": "com.baidu.BaiduNetdisk-mac", "Codex": "com.openai.codex", "Antigravity": "com.google.antigravity",
    ]

    /// 这条路径是不是 Chromium 缓存文件夹（按最后一两级名字判断）。
    static func isCacheFolder(_ components: [String]) -> Bool {
        guard let last = components.last else { return false }
        let parent = components.count > 1 ? components[components.count - 2] : ""
        let grand = components.count > 2 ? components[components.count - 3] : ""
        if cacheNames.contains(last) { return true }
        if parent == "Service Worker", last == "CacheStorage" || last == "ScriptCache" { return true }
        if grand == "WebStorage", last == "CacheStorage" { return true }
        if parent == "Shared Dictionary", last == "cache" { return true }
        return false
    }

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        var items: [CleanItem] = []
        let support = env.home.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        for name in LibraryCachesProvider.children(of: support) where !Self.skippedApps.contains(name) {
            let root = support.appending(path: name, directoryHint: .isDirectory)
            let owner = Self.knownOwners[name] ?? Self.owner(ofFolder: name, in: env.installedApps)
            let display = SystemDataScanner.friendlyNames[name]
                ?? env.installedApps.first { $0.bundleID == owner }?.name ?? name
            let installed = owner.map { id in env.installedApps.contains { $0.bundleID == id } } ?? false
            if let item = item(ruleID: "appcache.\(name)", roots: [root], owner: owner, installed: installed, name: display) {
                items.append(item)
            }
        }
        if env.hasFullDiskAccess {
            let containers = env.home.appending(path: "Library/Containers", directoryHint: .isDirectory)
            for container in LibraryCachesProvider.children(of: containers) {
                let root = containers.appending(path: "\(container)/Data/Library/Application Support", directoryHint: .isDirectory)
                let owner = Self.bundleID(ofContainer: container)
                let display = env.installedApps.first { $0.bundleID.lowercased() == owner.lowercased() }?.name ?? owner
                if let item = item(ruleID: "appcache.\(container)", roots: [root], owner: owner, installed: true, name: display) {
                    items.append(item)
                }
            }
        }
        return ProviderOutput(items: items, softPaths: [])
    }

    /// 找不到装着的应用：多半已经卸载，缓存没人用了。认得主人的还是记上，清理时它要是开着就跳过。
    private func item(ruleID: String, roots: [URL], owner: String?, installed: Bool, name: String) -> CleanItem? {
        let paths = roots.flatMap(Self.cacheFolders(in:))
        guard !paths.isEmpty else { return nil }
        let bytes = paths.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: $1).bytes }
        guard bytes >= minimumBytes else { return nil }
        return CleanItem(
            ruleID: ruleID, title: tr("\(name) · 应用内缓存"), category: .apps,
            safety: .safe, action: .trash, paths: paths,
            ownerBundleIDs: owner.map { [$0] } ?? [],
            consequence: installed
                ? tr("网页、图形和脚本缓存，\(name) 下次打开会重新生成，聊天记录和设置不受影响")
                : tr("没找到 \(name) 这个应用，像是已经卸载了，留下的缓存没用了"))
    }

    /// 按名字往下找缓存文件夹，找到就不再往里走。不跟随符号链接。
    static func cacheFolders(in root: URL) -> [URL] {
        var found: [URL] = []
        func walk(_ dir: URL, _ components: [String]) {
            guard components.count < maxDepth else { return }
            for name in LibraryCachesProvider.children(of: dir) where !prunedNames.contains(name) {
                let url = dir.appending(path: name, directoryHint: .isDirectory)
                guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      values.isDirectory == true, values.isSymbolicLink != true else { continue }
                let path = components + [name]
                if isCacheFolder(path) || (path.count == 1 && topLevelNames.contains(name)) {
                    found.append(url)
                } else {
                    walk(url, path)
                }
            }
        }
        walk(root, [])
        return found.sorted { $0.path < $1.path }
    }

    /// 文件夹名就是应用名（Obsidian、Zed），或是 bundle ID 的最后一段。
    static func owner(ofFolder name: String, in apps: [InstalledApp]) -> String? {
        let lower = name.lowercased()
        return apps.first { app in
            app.name.lowercased() == lower
                || app.url.deletingPathExtension().lastPathComponent.lowercased() == lower
                || app.bundleID.lowercased() == lower
                || app.bundleID.split(separator: ".").last.map { $0.lowercased() == lower } == true
        }?.bundleID
    }

    /// 容器名是 bundle ID，或是 "TEAMID.bundleID"（10 位大写字母数字的团队号）。
    static func bundleID(ofContainer name: String) -> String {
        let parts = name.split(separator: ".", maxSplits: 1)
        if parts.count == 2, parts[0].count == 10, parts[0].allSatisfy({ $0.isUppercase || $0.isNumber }) {
            return String(parts[1])
        }
        return name
    }
}
