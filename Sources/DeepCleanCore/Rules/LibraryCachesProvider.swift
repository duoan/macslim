import Foundation

/// `~/Library/Caches` 的每个子文件夹、（有 FDA 时）各应用容器里的缓存、以及 `~/.cache` 的每个子文件夹。
/// 和静态规则、JetBrains 重叠的部分不在这里排除，交给 Scanner 的认领机制。
public struct LibraryCachesProvider: ItemProvider {
    public let id = "libraryCaches"

    /// ~/.cache 里超过这个大小的文件夹单独列出，按最近有没有用来决定建不建议清。
    let bigCacheBytes: Int64

    public init(bigCacheBytes: Int64 = 1_000_000_000) {
        self.bigCacheBytes = bigCacheBytes
    }

    private static let safeConsequence = tr("应用会按需重建缓存")

    /// 后台服务（不在"运行中的应用"里）的缓存，里面有 iCloud 同步、账户、钱包、家庭、正在进行的下载等状态：不列。
    static let stateful: Set<String> = [
        "com.apple.bird", "cloudkit", "com.apple.cloudd", "com.apple.cloudkit", "com.apple.nsurlsessiond",
        "com.apple.akd", "com.apple.accountsd", "com.apple.appleaccountd", "com.apple.amsaccountsd",
        "com.apple.icloudnotificationagent", "com.apple.icloudmailagent", "com.apple.containermanagerd",
        "passkit", "familycircle", "com.apple.homekit", "com.apple.homed", "com.apple.findmy.fmipcore",
        "com.apple.findmy.fmfcore", "com.apple.findmy.findmylocateagent", "com.apple.coreservices.useractivityd",
        "com.apple.ctcategories.service", "com.apple.askpermissiond", "com.apple.cache_delete",
        "familycircled", "com.apple.dataaccess.dataaccessd", "com.apple.passd", "com.apple.icloudwebd",
        "com.apple.itunescloudd", "com.apple.remindd", "com.apple.bookdatastored", "com.apple.geod",
        // Claude Code 正在运行的会话用的插件和运行时
        "claude-hostloop-plugins", "claude-cli-nodejs",
    ]

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        let apps = env.nonAppleAppsByBundleID
        let running = Set(env.runningBundleIDs.map { $0.lowercased() })
        var items: [CleanItem] = []
        // 认不出属于哪个应用的缓存（大多是 com.apple.xxx 系统组件）合成一项：都是缓存，系统用到时会重新生成。
        // 正在运行的程序的缓存不列：清了马上又会生成。
        var other: [URL] = []

        let caches = env.home.appending(path: "Library/Caches", directoryHint: .isDirectory)
        for name in Self.children(of: caches)
        where !Self.belongsToRunningApp(name, running: running) && !Self.stateful.contains(name.lowercased()) {
            var paths: [URL] = []
            // 从公司文件夹（Google、JetBrains）里拆出来的 IDE、Toolbox 的缓存各归各的主人：
            // 主人开着就不列（和别的正在运行的程序一样），清理时也按主人检查、先退出
            var owned: [String: (owner: Owner, paths: [URL])] = [:]
            for piece in Self.splitPieces(caches.appending(path: name, directoryHint: .inferFromPath)) {
                guard let owner = piece.vendorFolder.flatMap({ Self.owner(of: $0, vendor: piece.vendor, apps: apps) }) else {
                    paths += piece.urls
                    continue
                }
                if running.contains(owner.id.lowercased()) { continue }
                owned[piece.vendorFolder!, default: (owner, [])].paths += piece.urls
            }
            for folder in owned.keys.sorted() where !owned[folder]!.paths.isEmpty {
                let (owner, urls) = owned[folder]!
                items.append(CleanItem(ruleID: folder == name ? "caches.\(name)" : "caches.\(name).\(folder)", title: owner.name,
                                       category: .systemCache, safety: .safe, action: .trash, paths: urls,
                                       ownerBundleIDs: [owner.id], consequence: Self.safeConsequence))
            }
            guard !paths.isEmpty else { continue }
            guard let app = apps[name.lowercased()] else {
                other += paths
                continue
            }
            items.append(CleanItem(ruleID: "caches.\(name)", title: app.name, category: .systemCache, safety: .safe,
                                   action: .trash, paths: paths, ownerBundleIDs: [name],
                                   consequence: Self.safeConsequence))
        }

        // 没有 FDA 时不碰其他应用的容器，避免弹出"访问其他 App 的数据"的系统提示。
        if env.hasFullDiskAccess {
            let containers = env.home.appending(path: "Library/Containers", directoryHint: .isDirectory)
            for container in Self.children(of: containers) where !Self.belongsToRunningApp(container, running: running) {
                let cacheDir = containers.appending(path: "\(container)/Data/Library/Caches", directoryHint: .isDirectory)
                let contents = Self.children(of: cacheDir).filter { !Self.stateful.contains($0.lowercased()) }
                    .flatMap { Self.withoutIDEHistory(cacheDir.appending(path: $0, directoryHint: .inferFromPath)) }
                guard !contents.isEmpty else { continue }
                guard let app = apps[container.lowercased()] else {
                    other += contents
                    continue
                }
                items.append(CleanItem(ruleID: "containerCaches.\(container)", title: tr("\(app.name)（容器缓存）"),
                                       category: .systemCache, safety: .safe, action: .trash,
                                       paths: contents, ownerBundleIDs: [container], consequence: Self.safeConsequence))
            }
        }
        if !other.isEmpty {
            items.append(CleanItem(ruleID: "caches.other", title: tr("系统和其他程序的缓存"),
                                   category: .systemCache, safety: .safe, action: .trash, paths: other,
                                   consequence: tr("都是缓存，系统和程序用到时会自动重新生成；正在运行的程序的缓存不动")))
        }

        // ~/.cache：小的合成一项；大的（常是下载的模型）单独列。这里也放登录令牌、命令历史，
        // 而且读模型不会改修改时间，判断不出是不是还在用，所以都不替用户勾，只写清楚。
        let dotCache = env.home.appending(path: ".cache", directoryHint: .isDirectory)
        var small: [URL] = []
        for name in Self.children(of: dotCache) {
            let url = dotCache.appending(path: name, directoryHint: .inferFromPath)
            let bytes = DiskUsage.allocatedSize(of: url).bytes
            guard bytes >= bigCacheBytes else {
                small.append(url)
                continue
            }
            // Hugging Face 把登录令牌放在缓存目录里：不动令牌
            let paths = name == "huggingface"
                ? Self.children(of: url).filter { !$0.hasPrefix("token") && $0 != "stored_tokens" }
                    .map { url.appending(path: $0, directoryHint: .inferFromPath) }
                : [url]
            // 只看文件的修改时间：文件夹的（Spotlight 对没建索引的文件夹给的"最后使用时间"也是它）恢复一下就变成现在了
            let used = Verdict.newestModification(url)
            let size = formatBytes(bytes)
            let (_, why) = Verdict.byRecentUse(
                used, now: env.now, withinDays: 30,
                inUse: { tr("\(Verdict.ago($0))还在用，删了要重新下载 \(size)") },
                idle: { $0.map { tr("已经 \($0) 天没下载新东西了，但可能还在读；删了要重新下载 \(size)") } ?? tr("删了要重新下载 \(size)") })
            items.append(CleanItem(ruleID: "dotcache.\(name)", title: tr("\(name)（命令行工具缓存）"), category: .developer,
                                   safety: .review, action: .trash, paths: paths, consequence: why))
        }
        if !small.isEmpty {
            items.append(CleanItem(ruleID: "dotcache.other", title: tr("命令行工具缓存"), category: .developer,
                                   safety: .review, action: .trash, paths: small,
                                   consequence: tr("命令行工具的小缓存。有的工具把登录信息或命令历史也放在这里，所以不替你勾")))
        }
        return ProviderOutput(items: items, softPaths: [])
    }

    /// IntelliJ 系 IDE（JetBrains、Android Studio、华为 DevEco Studio……）把 Local History（代码的修改记录，没有别的备份）
    /// 和 workspace（项目窗口状态）放在缓存目录里，但它们不是缓存：拆开装着它们的文件夹，只拿其他的。
    /// 不按公司名认：缓存文件夹自己（老版本直接放在 Caches 下：IntelliJIdea2019.3）或者它下面一层
    /// （<公司>/<IDE>：JetBrains/PyCharm2026.3、Google/AndroidStudio2025.1、Huawei/DevEcoStudio5.0）有就拆。
    static func withoutIDEHistory(_ url: URL) -> [URL] {
        splitPieces(url).flatMap(\.urls)
    }

    /// withoutIDEHistory 拆出来的一块。从公司文件夹里拆出来的，记下公司（文件夹名）和它下面那一层的名字：用来认主人。
    struct Piece {
        var urls: [URL]
        var vendor: String?
        var vendorFolder: String?
    }

    static func splitPieces(_ url: URL) -> [Piece] {
        if JetBrainsProvider.holdsKept(url) {
            // 老版本直接放在 Caches 下的 IDE（IntelliJIdea2019.3、AndroidStudio3.5）：文件夹名就能认出主人
            return [Piece(urls: JetBrainsProvider.withoutKept(url), vendor: nil, vendorFolder: url.lastPathComponent)]
        }
        let names = children(of: url)
        let subs = names.map { url.appending(path: $0, directoryHint: .inferFromPath) }
        guard subs.contains(where: JetBrainsProvider.holdsKept) else { return [Piece(urls: [url])] }
        return zip(names, subs).map { Piece(urls: JetBrainsProvider.withoutKept($1), vendor: url.lastPathComponent, vendorFolder: $0) }
    }

    struct Owner {
        var id: String
        var name: String
    }

    /// 公司文件夹里的一个子文件夹属于哪个应用：Android Studio、JetBrains Toolbox、JetBrains 的各个 IDE，
    /// 或者装着的 <公司>.<子文件夹> 应用（Google/Chrome → com.google.Chrome）。认不出就是 nil。
    static func owner(of folder: String, vendor: String?, apps: [String: InstalledApp]) -> Owner? {
        func known(_ id: String, _ name: String) -> Owner { Owner(id: id, name: apps[id.lowercased()]?.name ?? name) }
        let lower = folder.lowercased()
        if lower.hasPrefix("androidstudio") { return known("com.google.android.studio", "Android Studio") }
        if lower == "toolbox", vendor?.lowercased() == "jetbrains" { return known("com.jetbrains.toolbox", "JetBrains Toolbox") }
        if let v = JetBrainsProvider.Version(folderName: folder), let id = JetBrainsProvider.bundleIDs[v.product] {
            return known(id, v.display)
        }
        guard let vendor = vendor?.lowercased() else { return nil }
        let app = apps.values.sorted { $0.bundleID < $1.bundleID }.first { app in
            let parts = app.bundleID.lowercased().split(separator: ".")
            return parts.count >= 3 && parts[1] == vendor && (parts.last == Substring(lower) || app.name.lowercased() == lower)
        }
        return app.map { Owner(id: $0.bundleID, name: $0.name) }
    }

    /// 文件夹名是正在运行的程序的 bundle ID，或者是 <bundle ID>.<后缀>（它的更新程序、辅助程序：
    /// com.anthropic.claudefordesktop.ShipIt）。running 里是小写的 bundle ID。
    static func belongsToRunningApp(_ name: String, running: Set<String>) -> Bool {
        let n = name.lowercased()
        if running.contains(n) { return true }
        return n.indices.contains { n[$0] == "." && running.contains(String(n[..<$0])) }
    }

    /// 目录里不以点开头的名字，排好序；目录不存在或读不了时返回空。
    static func children(of dir: URL) -> [String] {
        guard FileSystem.isRealDirectory(dir) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }
}
