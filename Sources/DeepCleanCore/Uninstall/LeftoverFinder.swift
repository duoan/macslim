import Foundation

/// 应用删掉之后留在 ~/Library 里的东西。
public struct Leftover: Identifiable, Hashable, Sendable {
    public enum Match: Sendable { case bundleID, name }

    public var url: URL
    public var bytes: Int64
    public var match: Match
    public var protection: Protection
    public var id: URL { url }

    public init(url: URL, bytes: Int64, match: Match, protection: Protection) {
        self.url = url
        self.bytes = bytes
        self.match = match
        self.protection = protection
    }

    /// 只预勾按 bundle ID 匹配、而且不受保护的；按名字猜的要用户自己判断。
    public var isDefaultSelected: Bool { match == .bundleID && protection == .none }
}

public struct LeftoverFinder: Sendable {
    private let home: URL

    static let libraryDirs = [
        "Application Support", "Caches", "Preferences", "Containers", "Group Containers",
        "Saved Application State", "HTTPStorages", "WebKit", "Logs", "LaunchAgents",
    ]

    public init(home: URL) {
        self.home = home
    }

    public func leftovers(for app: InstalledApp, otherApps: [InstalledApp] = [], policy: ProtectionPolicy) -> [Leftover] {
        let library = home.appending(path: "Library", directoryHint: .isDirectory)
        // 比这个应用的 bundle ID 更长的其他应用（比如 Chrome 之于 Chrome Canary），它们的数据不是残留。
        let own = app.bundleID.lowercased()
        let siblings = otherApps.map { $0.bundleID.lowercased() }.filter { !own.isEmpty && $0.hasPrefix(own + ".") }
        var found: [Leftover] = []
        for dir in Self.libraryDirs {
            let parent = library.appending(path: dir, directoryHint: .isDirectory)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
            for name in names.sorted() where !name.hasPrefix(".") {
                guard let match = Self.match(name: name, dir: dir, app: app) else { continue }
                let n = name.lowercased()
                if siblings.contains(where: { n == $0 || n.hasPrefix($0 + ".") || n.hasSuffix("." + $0) }) { continue }
                let url = parent.appending(path: name, directoryHint: .inferFromPath)
                found.append(Leftover(url: url, bytes: DiskUsage.allocatedSize(of: url).bytes, match: match,
                                      protection: policy.protection(of: url)))
            }
        }
        found += jetBrainsFolders(for: app, otherApps: otherApps, policy: policy)
            .filter { url in !found.contains { $0.url == url } }
            .map { url in
                // 扫描时给正在用的版本加的软保护，在卸载这个 IDE 时不算数；硬保护照旧
                let protection = policy.protection(of: url)
                return Leftover(url: url, bytes: DiskUsage.allocatedSize(of: url).bytes, match: .bundleID,
                                protection: protection == .hard ? .hard : .none)
            }
        return found.sorted { $0.bytes > $1.bytes }
    }

    /// JetBrains 的 IDE 把设置、插件、缓存、日志放在 JetBrains/<产品><版本>（PyCharm2026.3）里，不按 bundle ID 起名。
    /// 卸载最后一个 JetBrains IDE 时，连同共用的文件夹（Daemon 等）整个拿走。
    func jetBrainsFolders(for app: InstalledApp, otherApps: [InstalledApp], policy: ProtectionPolicy) -> [URL] {
        guard app.bundleID.lowercased().hasPrefix("com.jetbrains.") else { return [] }
        let roots = ["Application Support", "Caches", "Logs"].map {
            home.appending(path: "Library/\($0)/JetBrains", directoryHint: .isDirectory)
        }.filter { FileSystem.isRealDirectory($0) }
        let others = otherApps.filter { $0.bundleID.lowercased().hasPrefix("com.jetbrains.") && $0.bundleID != app.bundleID }
        if others.isEmpty { return roots }
        let info = app.url.appending(path: "Contents/Resources/product-info.json", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: info),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dir = json["dataDirectoryName"] as? String,
              let product = JetBrainsProvider.Version(folderName: dir)?.product else { return [] }
        return roots.flatMap { root in
            LibraryCachesProvider.children(of: root)
                .filter { JetBrainsProvider.Version(folderName: $0)?.product == product }
                .map { root.appending(path: $0, directoryHint: .isDirectory) }
        }
    }

    static func match(name: String, dir: String, app: InstalledApp) -> Leftover.Match? {
        let n = name.lowercased()
        let b = app.bundleID.lowercased()
        if !b.isEmpty {
            if n == b || n == b + ".plist" || n == b + ".savedstate" || n.hasPrefix(b + ".") { return .bundleID }
            if dir == "Group Containers", n.hasSuffix("." + b) { return .bundleID }
            // 没有点分隔的前缀（com.foo.AppOther）可能是别的应用，只算猜测，不预勾。
            if dir == "LaunchAgents", n.hasPrefix(b) { return .name }
        }
        if app.name.count >= 3, n == app.name.lowercased() { return .name }
        return nil
    }
}

/// 把 .app 移到废纸篓失败时，告诉用户为什么、该怎么办。
public enum UninstallFailureHint: Equatable, Sendable {
    /// 属于 root（通常是 App Store 装的），要在 Finder 或启动台里删。
    case ownedByRoot
    /// 需要在"系统设置 › 隐私与安全性 › App 管理"里允许 Deep Clean。
    case needsAppManagement
    case other(String)

    public static func classify(_ error: Error, appURL: URL) -> UninstallFailureHint {
        guard isPermissionError(error as NSError) else { return .other(error.localizedDescription) }
        let owner = (try? FileManager.default.attributesOfItem(atPath: appURL.path)[.ownerAccountID]) as? NSNumber
        return owner?.intValue == 0 ? .ownedByRoot : .needsAppManagement
    }

    private static func isPermissionError(_ e: NSError) -> Bool {
        if e.domain == NSCocoaErrorDomain, e.code == NSFileWriteNoPermissionError { return true }
        if e.domain == NSPOSIXErrorDomain, e.code == Int(EPERM) || e.code == Int(EACCES) { return true }
        if let underlying = e.userInfo[NSUnderlyingErrorKey] as? NSError { return isPermissionError(underlying) }
        return false
    }
}
