import Foundation

/// `~/Library/Caches` 的每个子文件夹、（有 FDA 时）各应用容器里的缓存、以及 `~/.cache` 的每个子文件夹。
/// 和静态规则、JetBrains 重叠的部分不在这里排除，交给 Scanner 的认领机制。
public struct LibraryCachesProvider: ItemProvider {
    public let id = "libraryCaches"

    public init() {}

    private static let safeConsequence = "应用会按需重建缓存"
    private static let reviewConsequence = "无法确定属于哪个应用，请自行判断"

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        let apps = env.nonAppleAppsByBundleID
        var items: [CleanItem] = []

        let caches = env.home.appending(path: "Library/Caches", directoryHint: .isDirectory)
        for name in Self.children(of: caches) {
            let app = apps[name.lowercased()]
            items.append(CleanItem(ruleID: "caches.\(name)", title: app?.name ?? name, category: .systemCache,
                                   safety: app == nil ? .review : .safe, action: .trash,
                                   paths: [caches.appending(path: name, directoryHint: .inferFromPath)],
                                   ownerBundleIDs: [name],
                                   consequence: app == nil ? Self.reviewConsequence : Self.safeConsequence))
        }

        // 没有 FDA 时不碰其他应用的容器，避免弹出"访问其他 App 的数据"的系统提示。
        if env.hasFullDiskAccess {
            let containers = env.home.appending(path: "Library/Containers", directoryHint: .isDirectory)
            for container in Self.children(of: containers) {
                let cacheDir = containers.appending(path: "\(container)/Data/Library/Caches", directoryHint: .isDirectory)
                let contents = Self.children(of: cacheDir).map { cacheDir.appending(path: $0, directoryHint: .inferFromPath) }
                guard !contents.isEmpty else { continue }
                let app = apps[container.lowercased()]
                items.append(CleanItem(ruleID: "containerCaches.\(container)", title: "\(app?.name ?? container)（容器缓存）",
                                       category: .systemCache, safety: app == nil ? .review : .safe, action: .trash,
                                       paths: contents, ownerBundleIDs: [container],
                                       consequence: app == nil ? Self.reviewConsequence : Self.safeConsequence))
            }
        }

        let dotCache = env.home.appending(path: ".cache", directoryHint: .isDirectory)
        for name in Self.children(of: dotCache) {
            items.append(CleanItem(ruleID: "dotcache.\(name)", title: "~/.cache/\(name)", category: .developer,
                                   safety: .review, action: .trash,
                                   paths: [dotCache.appending(path: name, directoryHint: .inferFromPath)],
                                   consequence: "通常是工具的下载缓存或模型，删除后会重新下载"))
        }
        return ProviderOutput(items: items, softPaths: [])
    }

    /// 目录里不以点开头的名字，排好序；目录不存在或读不了时返回空。
    static func children(of dir: URL) -> [String] {
        guard FileSystem.isRealDirectory(dir) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }
}
