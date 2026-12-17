import Foundation

/// 每个 JetBrains 产品只保留正在用的版本（装着的 IDE 的数据目录）：其他版本的缓存、日志、设置都算安全；
/// 正在用的版本的缓存单独列出，设置和插件交给保护策略（soft）。
public struct JetBrainsProvider: ItemProvider {
    public let id = "jetbrains"

    let isRegistered: @Sendable (String) -> Bool

    /// isRegistered：系统还知道这个应用（装在别处也算）。
    public init(isRegistered: @escaping @Sendable (String) -> Bool = UninstalledLeftoversProvider.launchServicesKnows) {
        self.isRegistered = isRegistered
    }

    /// 数据目录里的产品名 → 它的 bundle ID：用来判断这个 IDE 是不是已经卸载了。
    static let bundleIDs: [String: String] = [
        "PyCharm": "com.jetbrains.pycharm", "PyCharmCE": "com.jetbrains.pycharm.ce",
        "IntelliJIdea": "com.jetbrains.intellij", "IdeaIC": "com.jetbrains.intellij.ce",
        "CLion": "com.jetbrains.clion", "GoLand": "com.jetbrains.goland", "WebStorm": "com.jetbrains.WebStorm",
        "PhpStorm": "com.jetbrains.PhpStorm", "RubyMine": "com.jetbrains.rubymine", "DataGrip": "com.jetbrains.datagrip",
        "Rider": "com.jetbrains.rider", "RustRover": "com.jetbrains.rustrover", "DataSpell": "com.jetbrains.dataspell",
    ]

    private static let roots = ["Library/Caches/JetBrains", "Library/Logs/JetBrains", "Library/Application Support/JetBrains"]
    private static let cachesRoot = 0
    /// Local History 是代码的修改记录，workspace 是项目窗口状态：都在缓存目录里但不是缓存。
    static let keepInCache: Set<String> = ["LocalHistory", "workspace"]

    /// 除了 Local History 和 workspace 还有别的东西（空文件夹就不列）。
    static func hasCleanableContent(_ cache: URL) -> Bool {
        LibraryCachesProvider.children(of: cache).contains { !keepInCache.contains($0) }
    }

    /// 是 IntelliJ 系 IDE（JetBrains 的、Android Studio）的缓存目录：里面有 Local History；或者有 workspace，
    /// 而且文件夹名是 IDE 的版本目录（PyCharm2026.3、AndroidStudio2025.1、DevEcoStudio5.0）。
    /// 别的缓存里叫 workspace 的文件夹（构建工具的工作区）就是普通缓存，不当成 IDE 的数据。
    static func holdsKept(_ dir: URL) -> Bool {
        if FileSystem.lexists(dir.appending(path: "LocalHistory", directoryHint: .isDirectory)) { return true }
        return FileSystem.lexists(dir.appending(path: "workspace", directoryHint: .isDirectory)) && isIDEFolderName(dir.lastPathComponent)
    }

    /// IDE 数据目录的名字：产品名后面直接跟版本号（PyCharm2026.3、AndroidStudio2025.1、DevEcoStudio5.0）。
    static func isIDEFolderName(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z][A-Za-z-]*\d+(\.\d+)+/) != nil
    }

    /// IDE 的缓存目录拆成 Local History 和 workspace 以外的子项；别的文件夹原样返回。
    static func withoutKept(_ dir: URL) -> [URL] {
        guard holdsKept(dir) else { return [dir] }
        return LibraryCachesProvider.children(of: dir).filter { !keepInCache.contains($0) }
            .map { dir.appending(path: $0, directoryHint: .inferFromPath) }
    }
    private static let supportRoot = 2
    /// 设置文件夹里用户自己写的东西：草稿（scratches）和数据库控制台（consoles）。没有别的备份，
    /// 和应用卸载页一样：旧版本的设置照清，这两个单独列出来、不替用户勾。
    static let userWritten = ["scratches", "consoles"]

    /// 设置文件夹拆成用户自己写的（scratches、consoles）和其余的；没有用户写的东西就原样返回。
    static func splittingUserWritten(_ support: URL) -> (written: [URL], rest: [URL]) {
        let names = LibraryCachesProvider.children(of: support)
        guard names.contains(where: userWritten.contains) else { return ([], [support]) }
        func url(_ name: String) -> URL { support.appending(path: name, directoryHint: .inferFromPath) }
        return (names.filter(userWritten.contains).map(url), names.filter { !userWritten.contains($0) }.map(url))
    }

    struct Version: Hashable, Comparable {
        let product: String
        let year: Int
        let minor: Int

        var name: String { "\(product)\(year).\(minor)" }
        var display: String { "\(product) \(year).\(minor)" }

        static func < (a: Version, b: Version) -> Bool { (a.year, a.minor) < (b.year, b.minor) }

        init?(folderName: String) {
            guard let m = folderName.wholeMatch(of: /([A-Za-z]+)(\d{4})\.(\d+)/),
                  let year = Int(m.2), let minor = Int(m.3) else { return nil }
            product = String(m.1)
            self.year = year
            self.minor = minor
        }
    }

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        // 版本 → 它在各个根目录下的文件夹（按 roots 的下标）。
        var found: [Version: [Int: URL]] = [:]
        for (index, root) in Self.roots.enumerated() {
            let dir = env.home.appending(path: root, directoryHint: .isDirectory)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
                guard let v = Version(folderName: name) else { continue }
                let url = dir.appending(path: name, directoryHint: .inferFromPath)
                guard FileSystem.isRealDirectory(url) else { continue }
                found[v, default: [:]][index] = url
            }
        }

        // 装着的 IDE 用哪个数据目录（product-info.json 的 dataDirectoryName），那个版本就是正在用的。
        var installed: [String: String] = [:]  // 小写的数据目录名 → bundle ID
        for app in env.installedApps {
            let info = app.url.appending(path: "Contents/Resources/product-info.json", directoryHint: .notDirectory)
            guard let data = try? Data(contentsOf: info),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dir = json["dataDirectoryName"] as? String else { continue }
            installed[dir.lowercased()] = app.bundleID
        }

        // 每个产品自己判断哪个版本正在用、是不是已经卸载了
        func judge(_ product: String, _ versions: [Version]) -> (current: Set<Version>, removed: Bool) {
            var current = Set(versions.filter { installed[$0.name.lowercased()] != nil })
            // 这个 IDE 已经卸载了（没装着、系统也不知道）：所有版本都是残留
            let removed = current.isEmpty && Self.bundleIDs[product].map { id in
                !isRegistered(id) && !env.installedApps.contains { $0.bundleID.caseInsensitiveCompare(id) == .orderedSame }
            } == true
            if current.isEmpty && !removed {
                // 没找到装着的 IDE：退回到"最新的、在缓存或设置目录里有文件夹的版本"。只有日志的版本（试用版、EAP）不算。
                if let newest = versions.last(where: { found[$0]?[Self.cachesRoot] != nil || found[$0]?[Self.supportRoot] != nil }) {
                    current = [newest]
                }
            }
            return (current, removed)
        }
        func sorted(_ versions: [Version]) -> [Version] {
            versions.sorted { ($0.year, $0.minor, $0.product) < ($1.year, $1.minor, $1.product) }
        }

        var products = Dictionary(grouping: found.keys, by: \.product)
        // JetBrains 把社区版（IdeaIC）并进了统一的 IntelliJ IDEA：装着 IntelliJ IDEA、社区版不在了的话，IdeaIC 是它的旧版本。
        // 只算比 IntelliJ IDEA 正在用的版本旧的：IdeaIC 绝不能让 IntelliJ IDEA 自己的文件夹变成"旧版本"
        // （IntelliJ IDEA 装在扫不到的地方时，正在用的版本是猜的，更新的 IdeaIC 文件夹会被当成正在用的）。
        func inUse(_ id: String) -> Bool {
            installed.values.contains(id) || isRegistered(id)
                || env.installedApps.contains { $0.bundleID.caseInsensitiveCompare(id) == .orderedSame }
        }
        if inUse(Self.bundleIDs["IntelliJIdea"]!), !inUse(Self.bundleIDs["IdeaIC"]!),
           let community = products["IdeaIC"], let ultimate = products["IntelliJIdea"],
           let newestInUse = judge("IntelliJIdea", sorted(ultimate)).current.max() {
            let older = community.filter { $0 <= newestInUse }
            products["IntelliJIdea"] = ultimate + older
            products["IdeaIC"] = community.filter { !($0 <= newestInUse) }
            if products["IdeaIC"]!.isEmpty { products["IdeaIC"] = nil }
        }
        var items: [CleanItem] = []
        var softPaths: [URL] = []
        for product in products.keys.sorted() {
            let versions = sorted(products[product]!)
            // 正在用的版本只在这个产品自己的文件夹里找（并进来的 IdeaIC 只会是旧版本）
            let (current, removed) = judge(product, versions.filter { $0.product == product })
            for v in versions where !current.contains(v) {
                // 旧版本的 Local History 也是代码的修改记录：留着。草稿和数据库控制台单独列，不预勾
                var written: [URL] = []
                let urls = found[v]!.sorted { $0.key < $1.key }.flatMap { root, url -> [URL] in
                    if root == Self.cachesRoot { return Self.withoutKept(url) }
                    guard root == Self.supportRoot else { return [url] }
                    let (mine, rest) = Self.splittingUserWritten(url)
                    written = mine
                    return rest
                }
                if !urls.isEmpty {
                    items.append(CleanItem(ruleID: "jetbrains.old.\(v.name)", title: tr("\(v.display) 旧版本数据"),
                                           category: .developer, safety: .safe, action: .trash, paths: urls,
                                           consequence: removed
                                               ? tr("\(product) 已经卸载了，这是它留下的缓存、日志和设置")
                                               : tr("旧版本 IDE 的缓存、日志和设置，新版本不再使用")))
                }
                if !written.isEmpty {
                    items.append(CleanItem(ruleID: "jetbrains.scratches.\(v.name)", title: tr("\(v.display) 的草稿和数据库控制台"),
                                           category: .developer, safety: .review, action: .trash, paths: written,
                                           consequence: tr("你在 \(v.product) 里写的草稿（scratches）和数据库控制台（consoles），没有别的备份。确定不要了再勾上")))
                }
            }
            for v in versions where current.contains(v) {
                if let cache = found[v]?[Self.cachesRoot], Self.hasCleanableContent(cache) {
                    let owner = installed[v.name.lowercased()] ?? Self.bundleIDs[v.product] ?? "com.jetbrains.\(product.lowercased())"
                    let app = env.installedApps.first { $0.bundleID == owner }
                    // Local History 是代码的修改记录，workspace 是项目窗口状态：都不是缓存，不动。
                    let parts = LibraryCachesProvider.children(of: cache)
                        .filter { !Self.keepInCache.contains($0) }
                        .map { cache.appending(path: $0, directoryHint: .inferFromPath) }
                    // IDE 一直开着时"上次打开"会很旧，所以取应用的最后使用时间和缓存里文件的修改时间里最新的那个。
                    // 不看文件夹的（包括 Spotlight 给文件夹的"最后使用时间"，没建索引时就是它的修改时间）：
                    // 在 Mac瘦身 里清掉再恢复会改文件夹的修改时间，那不是在用 IDE
                    let used = ([app.flatMap { env.lastUsed($0.url) }, Verdict.newestModification(cache)]
                        + parts.map(Verdict.newestModification)).compactMap { $0 }.max()
                    let (safety, why) = Verdict.byRecentUse(
                        used, now: env.now, withinDays: 14,
                        inUse: { tr("\(Verdict.ago($0))还在用 \(product)，删了下次打开要重建索引（要等几分钟）") },
                        idle: { $0.map { tr("已经 \($0) 天没打开 \(product) 了，下次打开会重建索引") } ?? tr("下次打开 IDE 会重建索引") })
                    items.append(CleanItem(ruleID: "jetbrains.current.\(v.name)", title: tr("\(v.display) 当前缓存"),
                                           category: .developer, safety: safety, action: .trash, paths: parts,
                                           ownerBundleIDs: [owner], consequence: why))
                }
                if let support = found[v]?[Self.supportRoot] {
                    softPaths.append(support)
                }
            }
        }
        return ProviderOutput(items: items, softPaths: softPaths)
    }
}
