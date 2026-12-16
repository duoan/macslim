import Foundation

/// `~/Library/Developer/Xcode/*DeviceSupport/*`：每个平台只保留最高版本，其余合成一项（安全）。
public struct DeviceSupportProvider: ItemProvider {
    public let id = "deviceSupport"

    public init() {}

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        var old: [URL] = []
        for platformDir in PathPattern.expand("~/Library/Developer/Xcode/*DeviceSupport", home: env.home) {
            let versions = LibraryCachesProvider.children(of: platformDir).compactMap { name -> (URL, [Int])? in
                guard let v = Self.version(in: name) else { return nil }
                return (platformDir.appending(path: name, directoryHint: .inferFromPath), v)
            }
            guard let newest = versions.max(by: { $0.1.lexicographicallyPrecedes($1.1) }) else { continue }
            old += versions.filter { $0.0 != newest.0 }.map(\.0)
        }
        guard !old.isEmpty else { return ProviderOutput(items: [], softPaths: []) }
        let item = CleanItem(ruleID: "xcode.deviceSupport", title: tr("旧的设备调试符号"), category: .developer,
                             safety: .safe, action: .trash, paths: old.sorted { $0.path < $1.path },
                             ownerBundleIDs: ["com.apple.dt.Xcode"], consequence: tr("连接对应设备时会重新生成"))
        return ProviderOutput(items: [item], softPaths: [])
    }

    /// 名字里第一个形如 18.2 或 17.5.1 的版本号。
    static func version(in name: String) -> [Int]? {
        guard let m = name.firstMatch(of: /\d+(?:\.\d+)+/) else { return nil }
        return m.output.split(separator: ".").compactMap { Int($0) }
    }
}
