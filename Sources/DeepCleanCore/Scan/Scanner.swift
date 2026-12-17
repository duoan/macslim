import Foundation

public struct ProviderOutput: Sendable {
    public var items: [CleanItem]
    /// 这个 provider 认定"规则不能碰"的路径（比如 JetBrains 当前版本的设置）。
    public var softPaths: [URL]

    public init(items: [CleanItem], softPaths: [URL]) {
        self.items = items
        self.softPaths = softPaths
    }
}

public protocol ItemProvider: Sendable {
    var id: String { get }
    func items(in env: ScanEnvironment) async throws -> ProviderOutput
}

public struct SkippedPath: Hashable, Sendable {
    public var url: URL
    public var reason: String
    /// 量哪一类的项目时跳过的。nil：不属于哪一类（比如整个 provider 扫描失败）。
    public var category: CleanCategory?

    public init(url: URL, reason: String, category: CleanCategory? = nil) {
        self.url = url
        self.reason = reason
        self.category = category
    }

    public static let noPermission = tr("无权限，已跳过")
    /// 文件夹里有读不到的地方，读得到的部分又太多、没法一个一个列出来。
    public static var tooManyPieces: String { tr("里面有读不到的文件夹，其余的东西太多，没法一个个列出，已跳过") }
}

public struct ScanProgress: Sendable {
    public var finished: Int
    public var total: Int

    public init(finished: Int, total: Int) {
        self.finished = finished
        self.total = total
    }
}

public struct ScanResult: Sendable {
    public var items: [CleanItem]
    public var skipped: [SkippedPath]
    public var softPaths: [URL]
    public var duration: Duration

    /// 只看某几类的页面上列的跳过的位置。categories 为 nil（一键瘦身，所有类别）时全部列出。
    /// 不属于哪一类的（整个 provider 扫描失败）只在不限类别的那页列。
    public func skipped(in categories: Set<CleanCategory>?) -> [SkippedPath] {
        guard let categories else { return skipped }
        return skipped.filter { $0.category.map(categories.contains) ?? false }
    }
}

public struct Scanner: Sendable {
    private let providers: [any ItemProvider]

    /// 数组顺序就是优先级：靠前的 provider 先认领路径。
    public init(providers: [any ItemProvider]) {
        self.providers = providers
    }

    public var providerIDs: [String] { providers.map(\.id) }

    /// 只留下 ids 里的 provider（顺序照原来的）。系统数据页只跑其中两个，配置和一键瘦身一样
    /// （测试家目录里"装没装"只看它自己，不问 LaunchServices）。
    public func only(_ ids: Set<String>) -> Scanner {
        Scanner(providers: providers.filter { ids.contains($0.id) })
    }

    public func scan(env: ScanEnvironment, basePolicy: ProtectionPolicy,
                     progress: @escaping @Sendable (ScanProgress) -> Void = { _ in }) async -> ScanResult {
        let clock = ContinuousClock()
        let start = clock.now
        var skipped: [SkippedPath] = []

        // 1. 并发跑所有 provider，按下标归位。
        var outputs = [ProviderOutput?](repeating: nil, count: providers.count)
        await withTaskGroup(of: (Int, ProviderOutput?).self) { group in
            for (index, provider) in providers.enumerated() {
                group.addTask { (index, try? await provider.items(in: env)) }
            }
            var finished = 0
            for await (index, output) in group {
                finished += 1
                progress(ScanProgress(finished: finished, total: providers.count))
                if let output {
                    outputs[index] = output
                } else {
                    // 不知道它本来会给哪一类的项目：不属于哪一类，只在不限类别的那页列
                    skipped.append(SkippedPath(url: env.home, reason: tr("扫描失败：\(providers[index].id)")))
                }
            }
        }

        // 2. 合并各 provider 给出的 soft 路径。
        let softPaths = outputs.compactMap { $0 }.flatMap(\.softPaths)
        let policy = basePolicy.adding(softPaths: softPaths)

        // 3. 按优先级认领路径：去掉受保护的、和已认领路径重叠的。
        var claimed: [[String]] = []
        var candidates: [CleanItem] = []
        for output in outputs.compactMap({ $0 }) {
            for var item in output.items {
                item.paths = item.paths.filter { url in
                    // 自己受保护，或者里面装着受保护的东西（比如整个飞书文件夹里有聊天记录），都不让规则碰。
                    // 照片图库在下面量大小时顺便找
                    guard policy.protection(within: url, findingPhotosLibraries: false) == .none else { return false }
                    let parts = ProtectionPolicy.components(url)
                    guard !claimed.contains(where: { Self.overlaps($0, parts) }) else { return false }
                    claimed.append(parts)
                    return true
                }
                if !item.paths.isEmpty || item.bytes > 0 { candidates.append(item) }
            }
        }

        // 4. 并发测量大小。装着照片图库的路径（量的时候看到的）去掉：图库在哪儿都不能删。
        // 里面有读不到的文件夹的路径，看不到那里面有没有照片图库：只列读得到的部分（拆成几个子路径），
        // 读不到的那块和通往它的文件夹留着不动。缓存里偶尔一个没权限的子文件夹，不会让整个缓存都不列。
        // 拆出来的每一块再按保护策略查一遍：整个能清、拆开的一块却不能清（清理时会被拒绝）的，不列也不勾。
        typealias Measured = (bytes: Int64, skipped: [SkippedPath], paths: [URL])
        let measured = await withTaskGroup(of: (Int, Measured).self) { group in
            for (index, item) in candidates.enumerated() {
                group.addTask {
                    // 工具自己算好的大小（conda、Homebrew）直接用
                    if item.bytes > 0 { return (index, (item.bytes, [], item.paths)) }
                    var result: Measured = (0, [], [])
                    // 一项的几个路径（拆出来的几块）里同一个硬链接的文件只算一次：总数不会比文件夹实际占的大。
                    // 不列的路径量到的不算数
                    var hardLinks = DiskUsage.HardLinks()
                    for url in item.paths {
                        if Task.isCancelled { break }
                        var trial = hardLinks
                        let size = DiskUsage.allocatedSize(of: url, hardLinks: &trial)
                        if size.holdsPhotosLibrary { continue }
                        result.skipped += size.unreadable.map {
                            SkippedPath(url: $0, reason: SkippedPath.noPermission, category: item.category)
                        }
                        guard !size.unreadable.isEmpty else {
                            hardLinks = trial
                            result.bytes += size.bytes
                            result.paths.append(url)
                            continue
                        }
                        let split = DiskUsage.readableSplit(of: url, avoiding: size.unreadable)
                        result.skipped += split.tooMany.map {
                            SkippedPath(url: $0, reason: SkippedPath.tooManyPieces, category: item.category)
                        }
                        for piece in split.pieces {
                            guard policy.protection(within: piece, findingPhotosLibraries: false) == .none else { continue }
                            var pieceTrial = hardLinks
                            let pieceSize = DiskUsage.allocatedSize(of: piece, hardLinks: &pieceTrial)
                            guard !pieceSize.holdsPhotosLibrary, pieceSize.unreadable.isEmpty else { continue }
                            hardLinks = pieceTrial
                            result.bytes += pieceSize.bytes
                            result.paths.append(piece)
                        }
                    }
                    result.skipped.sort { ($0.url.path, $0.reason) < ($1.url.path, $1.reason) }
                    return (index, result)
                }
            }
            var results = [Measured](repeating: (0, [], []), count: candidates.count)
            var finished = 0
            for await (index, result) in group {
                results[index] = result
                finished += 1
                progress(ScanProgress(finished: providers.count + finished, total: providers.count + candidates.count))
            }
            return results
        }

        var items: [CleanItem] = []
        for (index, var item) in candidates.enumerated() {
            let (bytes, notListed, paths) = measured[index]
            skipped += notListed
            item.paths = paths
            item.bytes = bytes
            if bytes > 0 { items.append(item) }
        }
        // 跳过的按路径排好（fts 按目录里的顺序给，不是按名字）
        skipped.sort { ($0.url.path, $0.reason) < ($1.url.path, $1.reason) }

        // 5. 按类别顺序，再按大小倒序。
        let order = Dictionary(uniqueKeysWithValues: CleanCategory.allCases.enumerated().map { ($1, $0) })
        items.sort {
            if $0.category != $1.category { return order[$0.category]! < order[$1.category]! }
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            return $0.title < $1.title
        }
        return ScanResult(items: items, skipped: skipped, softPaths: softPaths, duration: clock.now - start)
    }

    /// 两个路径相同、或一个在另一个里面。
    static func overlaps(_ a: [String], _ b: [String]) -> Bool {
        zip(a, b).allSatisfy { $0.caseInsensitiveCompare($1) == .orderedSame }
    }
}
