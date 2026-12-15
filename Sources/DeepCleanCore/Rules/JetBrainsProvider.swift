import Foundation

/// 每个 JetBrains 产品只保留最新版本：更旧版本的缓存、日志、设置都算安全；最新版本的缓存算需判断，
/// 最新版本的设置和插件交给保护策略（soft）。
public struct JetBrainsProvider: ItemProvider {
    public let id = "jetbrains"

    public init() {}

    private static let roots = ["Library/Caches/JetBrains", "Library/Logs/JetBrains", "Library/Application Support/JetBrains"]
    private static let cachesRoot = 0
    private static let supportRoot = 2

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

        let products = Dictionary(grouping: found.keys, by: \.product)
        var items: [CleanItem] = []
        var softPaths: [URL] = []
        for product in products.keys.sorted() {
            let versions = products[product]!.sorted()
            guard let newest = versions.last else { continue }
            for v in versions.dropLast() {
                let urls = found[v]!.sorted { $0.key < $1.key }.map(\.value)
                items.append(CleanItem(ruleID: "jetbrains.old.\(v.name)", title: "\(v.display) 旧版本数据",
                                       category: .developer, safety: .safe, action: .trash, paths: urls,
                                       consequence: "旧版本 IDE 的缓存、日志和设置，新版本不再使用"))
            }
            if let cache = found[newest]?[Self.cachesRoot] {
                items.append(CleanItem(ruleID: "jetbrains.current.\(newest.name)", title: "\(newest.display) 当前缓存",
                                       category: .developer, safety: .review, action: .trash, paths: [cache],
                                       ownerBundleIDs: ["com.jetbrains.\(product.lowercased())"],
                                       consequence: "下次打开 IDE 会重建索引"))
            }
            if let support = found[newest]?[Self.supportRoot] {
                softPaths.append(support)
            }
        }
        return ProviderOutput(items: items, softPaths: softPaths)
    }
}
