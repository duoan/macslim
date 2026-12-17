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

    /// 报告和清理记录里的名字："应用 · 文件夹"。文件夹就叫应用名时（VLC · VLC），换成它所在的位置（VLC · Application Support）。
    public func title(for app: InstalledApp) -> String {
        let bare = url.deletingPathExtension().lastPathComponent.lowercased()
        let named = [app.name, app.displayName].contains { $0.lowercased() == bare }
        return "\(app.displayName) · \(named ? url.deletingLastPathComponent().lastPathComponent : url.lastPathComponent)"
    }
}

public struct LeftoverFinder: Sendable {
    private let home: URL

    static let libraryDirs = [
        "Application Support", "Caches", "Preferences", "Containers", "Group Containers",
        "Saved Application State", "HTTPStorages", "WebKit", "Logs", "LaunchAgents",
    ]

    /// 按公司放资料的地方：<资料文件夹>/<公司>/<应用>（Application Support/Google/Chrome）。
    static let vendorNestedDirs: Set<String> = ["Application Support", "Caches", "Logs"]

    public init(home: URL) {
        self.home = home
    }

    public func leftovers(for app: InstalledApp, otherApps: [InstalledApp] = [], policy: ProtectionPolicy) -> [Leftover] {
        let library = home.appending(path: "Library", directoryHint: .isDirectory)
        // 比这个应用的 bundle ID 更长的其他应用（比如 Chrome 之于 Chrome Canary），它们的数据不是残留。
        let own = app.bundleID.lowercased()
        let siblings = otherApps.map { $0.bundleID.lowercased() }.filter { !own.isEmpty && $0.hasPrefix(own + ".") }
        // 同一个应用的另一份还装着：按 bundle ID、按名字找到的都是两份共用的数据，一个都不列（界面上说明原因）
        let shared = !Self.otherCopies(of: app, among: otherApps).isEmpty
        var found: [Leftover] = []
        for dir in Self.libraryDirs where !shared {
            let parent = library.appending(path: dir, directoryHint: .isDirectory)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
            for name in names.sorted() where !name.hasPrefix(".") {
                guard let match = Self.match(name: name, dir: dir, app: app) else { continue }
                let n = name.lowercased()
                if siblings.contains(where: { n == $0 || n.hasPrefix($0 + ".") || n.hasSuffix("." + $0) }) { continue }
                let url = parent.appending(path: name, directoryHint: .inferFromPath)
                let (bytes, protection) = Self.measure(url, policy: policy)
                found.append(Leftover(url: url, bytes: bytes, match: match, protection: protection))
            }
            // 按公司放的：只拿公司文件夹里这个应用的那一个，公司文件夹本身（里面还有别的，比如 Google 的更新程序）不动
            guard Self.vendorNestedDirs.contains(dir), let vendor = Self.vendor(of: app) else { continue }
            for folder in names where folder.caseInsensitiveCompare(vendor) == .orderedSame {
                let vendorURL = parent.appending(path: folder, directoryHint: .isDirectory)
                guard FileSystem.isRealDirectory(vendorURL), !found.contains(where: { $0.url == vendorURL }) else { continue }
                for name in LibraryCachesProvider.children(of: vendorURL) {
                    guard let match = Self.nestedMatch(name: name, app: app) else { continue }
                    let url = vendorURL.appending(path: name, directoryHint: .inferFromPath)
                    let (bytes, protection) = Self.measure(url, policy: policy)
                    found.append(Leftover(url: url, bytes: bytes, match: match, protection: protection))
                }
            }
        }
        found += jetBrainsFolders(for: app, otherApps: otherApps, policy: policy)
            .filter { url in !found.contains { $0.url == url } }
            .map { url in
                // 缓存和日志预勾；设置、插件和用户自己写的草稿（scratches、数据库控制台）在 Application Support 里：列出来不预勾
                let (bytes, protection) = Self.measure(url, policy: policy)
                let isSettings = url.path.contains("/Library/Application Support/")
                return Leftover(url: url, bytes: bytes, match: .bundleID,
                                protection: protection == .hard ? .hard : (isSettings ? .soft : .none))
            }
        return found.sorted { $0.bytes > $1.bytes }
    }

    /// 大小，和删掉它会碰到的最高保护级别（它里面受保护的东西也算：装着照片图库的文件夹清理时会被拒绝，这里就显示受保护）。
    /// 照片图库在量大小时顺便找。浏览器资料（保存的密码、浏览记录）是个人数据：列出来，不预勾。
    static func measure(_ url: URL, policy: ProtectionPolicy) -> (bytes: Int64, protection: Protection) {
        let size = DiskUsage.allocatedSize(of: url)
        guard !size.holdsPhotosLibrary else { return (size.bytes, .hard) }
        let protection = policy.protection(within: url, findingPhotosLibraries: false)
        guard protection == .none else { return (size.bytes, protection) }
        return (size.bytes, UninstalledLeftoversProvider.browserProfileSearch([url]) == .found ? .soft : .none)
    }

    /// 公司名：bundle ID 的第二段（com.google.Chrome → google）。只有两段的、苹果的不算。
    static func vendor(of app: InstalledApp) -> String? {
        let parts = app.bundleID.split(separator: ".")
        guard parts.count >= 3, parts[1].count >= 2, parts[1].lowercased() != "apple" else { return nil }
        return String(parts[1])
    }

    /// 公司文件夹里这个应用的那一个：叫 bundle ID 的最后一段（Chrome），或者叫应用名（只算猜测，不预勾）。
    static func nestedMatch(name: String, app: InstalledApp) -> Leftover.Match? {
        if let last = app.bundleID.split(separator: ".").last, last.count >= 3,
           name.caseInsensitiveCompare(last) == .orderedSame { return .bundleID }
        if [app.name, app.displayName].contains(where: { $0.count >= 3 && name.caseInsensitiveCompare($0) == .orderedSame }) {
            return .name
        }
        return nil
    }

    /// JetBrains 的 IDE 把设置、插件、缓存、日志放在 JetBrains/<产品><版本>（PyCharm2026.3）里，不按 bundle ID 起名。
    /// 卸载最后一个 JetBrains IDE 时，连同共用的文件夹（Daemon 等）一起拿走；Toolbox 和别的 IDE（包括同一个 IDE
    /// 装的另一份）正在用的文件夹永远不动。
    func jetBrainsFolders(for app: InstalledApp, otherApps: [InstalledApp], policy: ProtectionPolicy) -> [URL] {
        guard app.bundleID.lowercased().hasPrefix("com.jetbrains.") else { return [] }
        let roots = ["Application Support", "Caches", "Logs"].map {
            home.appending(path: "Library/\($0)/JetBrains", directoryHint: .isDirectory)
        }.filter { FileSystem.isRealDirectory($0) }
        let others = otherApps.filter {
            $0.bundleID.lowercased().hasPrefix("com.jetbrains.") && $0.url.standardizedFileURL != app.url.standardizedFileURL
        }
        let keep = Set(others.compactMap { Self.dataDirectoryName(of: $0) }.map { $0.lowercased() } + ["toolbox"])
        if others.isEmpty {
            // 最后一个 IDE：整个 JetBrains 文件夹；里面有 Toolbox 的话只拿 Toolbox 以外的
            return roots.flatMap { root -> [URL] in
                let children = LibraryCachesProvider.children(of: root)
                guard children.contains(where: { keep.contains($0.lowercased()) }) else { return [root] }
                return children.filter { !keep.contains($0.lowercased()) }.map { root.appending(path: $0, directoryHint: .isDirectory) }
            }
        }
        guard let dir = Self.dataDirectoryName(of: app), let product = JetBrainsProvider.Version(folderName: dir)?.product else { return [] }
        return roots.flatMap { root in
            LibraryCachesProvider.children(of: root)
                .filter { JetBrainsProvider.Version(folderName: $0)?.product == product && !keep.contains($0.lowercased()) }
                .map { root.appending(path: $0, directoryHint: .isDirectory) }
        }
    }

    /// 同一个应用（bundle ID 一样）装着的其他几份：/Applications 和 ~/Applications 各一份、Slack 2.app。
    /// 它们共用 ~/Library 里的设置和数据，卸载其中一份时这些不是残留。
    public static func otherCopies(of app: InstalledApp, among apps: [InstalledApp]) -> [InstalledApp] {
        guard !app.bundleID.isEmpty else { return [] }
        return apps.filter {
            $0.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame && $0.url.standardizedFileURL != app.url.standardizedFileURL
        }
    }

    static func dataDirectoryName(of app: InstalledApp) -> String? {
        let info = app.url.appending(path: "Contents/Resources/product-info.json", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: info),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["dataDirectoryName"] as? String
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
    /// 需要在"系统设置 › 隐私与安全性 › App 管理"里允许 MacSlim。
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
