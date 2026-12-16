import Foundation

/// `~/Downloads` 里放了超过 7 天的安装包 .dmg / .pkg / .mpkg（只看直接子项）。.zip 不算：它常常是用户自己的资料。
public struct DownloadsInstallersProvider: ItemProvider {
    public let id = "downloadsInstallers"

    public init() {}

    static let extensions: Set<String> = ["dmg", "pkg", "mpkg"]
    static let minimumAge: TimeInterval = 7 * 86_400

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        let downloads = env.home.appending(path: "Downloads", directoryHint: .isDirectory)
        let cutoff = env.now - Self.minimumAge
        let old = LibraryCachesProvider.children(of: downloads).compactMap { name -> URL? in
            let url = downloads.appending(path: name, directoryHint: .inferFromPath)
            guard Self.extensions.contains(url.pathExtension.lowercased()),
                  let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified < cutoff else { return nil }
            return url
        }
        guard !old.isEmpty else { return ProviderOutput(items: [], softPaths: []) }
        let item = CleanItem(ruleID: "downloads.installers", title: tr("下载文件夹里的旧安装包"), category: .apps,
                             safety: .safe, action: .trash, paths: old,
                             consequence: tr("放了一周以上的安装包，装完就用不上了；需要时可以重新下载"))
        return ProviderOutput(items: [item], softPaths: [])
    }
}
