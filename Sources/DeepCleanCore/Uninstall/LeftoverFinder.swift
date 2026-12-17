import Foundation

/// 应用删掉之后留在 ~/Library 里的东西。
public struct Leftover: Identifiable, Hashable, Sendable {
    public enum Match: Sendable { case bundleID, name }

    public var url: URL
    public var bytes: Int64
    public var match: Match
    public var protection: Protection
    /// 标题里"在哪儿"的那部分。LeftoverFinder 找到时写好（同一个位置有两项时带上文件夹名）；nil 就按路径算。
    public var place: String?
    public var id: URL { url }

    public init(url: URL, bytes: Int64, match: Match, protection: Protection, place: String? = nil) {
        self.url = url
        self.bytes = bytes
        self.match = match
        self.protection = protection
        self.place = place
    }

    /// 只预勾按 bundle ID 匹配、而且不受保护的；按名字猜的要用户自己判断。
    public var isDefaultSelected: Bool { match == .bundleID && protection == .none }

    /// 报告和清理记录里的名字："应用 · 在哪儿"（VLC · Application Support、VLC · 缓存），几行放在一起也分得清。
    /// 文件夹不是就叫应用名或 bundle ID 时，再带上它的名字：VLC · 偏好设置（org.videolan.vlc.helper.plist）。
    public func title(for app: InstalledApp) -> String {
        "\(app.displayName) · \(place ?? Self.place(of: url, for: app, naming: false))"
    }

    /// naming：一定带上文件夹名（同一个位置有两项时）。
    static func place(of url: URL, for app: InstalledApp, naming: Bool) -> String {
        let parts = url.pathComponents
        guard let i = parts.indices.last(where: {
            $0 + 1 < parts.count && parts[$0] == "Library" && LeftoverFinder.libraryDirs.contains(parts[$0 + 1])
        }) else { return url.lastPathComponent }
        let location = locationName(parts[i + 1])
        let inside = Array(parts[(i + 2)...])
        guard !inside.isEmpty else { return location }
        if !naming, inside.count <= 2, let last = inside.last, isNamedAfter(app, last) { return location }
        let name = inside.joined(separator: "/")
        return tr("\(location)（\(name)）")
    }

    /// 资料文件夹在界面上的叫法。
    static func locationName(_ dir: String) -> String {
        switch dir {
        case "Caches": tr("缓存")
        case "Preferences": tr("偏好设置")
        case "Containers": tr("沙盒容器")
        case "Group Containers": tr("共享容器")
        case "Saved Application State": tr("窗口状态")
        case "Logs": tr("日志")
        case "LaunchAgents": tr("开机启动项")
        default: dir
        }
    }

    /// 文件夹（或文件）就叫这个应用：应用名、bundle ID、bundle ID 的最后一段，带不带 .plist 这类后缀、团队号前缀都算。
    static func isNamedAfter(_ app: InstalledApp, _ name: String) -> Bool {
        let id = app.bundleID.lowercased()
        let names = Set([id, app.name.lowercased(), app.displayName.lowercased()]
            + (id.split(separator: ".").last.map { [String($0)] } ?? [])).subtracting([""])
        let forms = [name, (name as NSString).deletingPathExtension, UninstalledLeftoversProvider.strip(name)].map { $0.lowercased() }
        return forms.contains(where: names.contains)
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
        // 已经列了它，或者列了装着它的文件夹（路径按同一种写法比：URL 末尾带不带 / 都一样）
        func listed(_ url: URL) -> Bool {
            let path = FileSystem.privateFormPath(url)
            return found.contains {
                let f = FileSystem.privateFormPath($0.url)
                return path == f || path.hasPrefix(f + "/")
            }
        }
        func add(_ url: URL, _ match: Leftover.Match) {
            let measured = Self.measure(url, policy: policy)
            found.append(Leftover(url: url, bytes: measured.bytes, match: match,
                                  protection: measured.protection == .none && measured.personal ? .soft : measured.protection))
        }
        for dir in Self.libraryDirs where !shared {
            let parent = library.appending(path: dir, directoryHint: .isDirectory)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
            for name in names.sorted() where !name.hasPrefix(".") {
                guard let match = Self.match(name: name, dir: dir, app: app) else { continue }
                let n = name.lowercased()
                if siblings.contains(where: { n == $0 || n.hasPrefix($0 + ".") || n.hasSuffix("." + $0) }) { continue }
                let url = parent.appending(path: name, directoryHint: .inferFromPath)
                // 应用和公司同名（com.acme.Acme 叫 Acme）时，Acme 文件夹可能是整个公司的：按公司放的就不整个列，
                // 只拿里面这个应用的那一个（下面按公司找）
                if Self.vendorNestedDirs.contains(dir), Self.isVendorFolder(url, of: app, otherApps: otherApps) { continue }
                add(url, match)
            }
            // 按公司放的：只拿公司文件夹里这个应用的那一个，公司文件夹本身（里面还有别的，比如 Google 的更新程序）不动
            guard Self.vendorNestedDirs.contains(dir), let vendor = Self.vendor(of: app) else { continue }
            for folder in names where folder.caseInsensitiveCompare(vendor) == .orderedSame {
                let vendorURL = parent.appending(path: folder, directoryHint: .isDirectory)
                guard FileSystem.isRealDirectory(vendorURL), !listed(vendorURL) else { continue }
                for name in LibraryCachesProvider.children(of: vendorURL) {
                    guard let match = Self.nestedMatch(name: name, app: app) else { continue }
                    add(vendorURL.appending(path: name, directoryHint: .inferFromPath), match)
                }
            }
        }
        for url in jetBrainsFolders(for: app, otherApps: otherApps) where !listed(url) {
            // 缓存和日志预勾；设置、插件和用户自己写的草稿（scratches、数据库控制台）在 Application Support 里：列出来不预勾。
            // 智能扫描标成受保护（soft）的正在用的版本，卸载这个 IDE 时正是要删的东西，照样预勾
            let measured = Self.measure(url, policy: policy)
            let isSettings = url.path.contains("/Library/Application Support/")
            found.append(Leftover(url: url, bytes: measured.bytes, match: .bundleID,
                                  protection: measured.protection == .hard ? .hard : (isSettings || measured.personal ? .soft : .none)))
        }
        return Self.naming(found, for: app).sorted { $0.bytes > $1.bytes }
    }

    /// 写好每一项标题里的位置：同一个位置有两项（偏好设置里的 org.videolan.vlc 文件夹和 org.videolan.vlc.plist）时带上名字。
    static func naming(_ leftovers: [Leftover], for app: InstalledApp) -> [Leftover] {
        let plain = leftovers.map { Leftover.place(of: $0.url, for: app, naming: false) }
        let counts = Dictionary(plain.map { ($0, 1) }, uniquingKeysWith: +)
        return zip(leftovers, plain).map { leftover, place in
            var copy = leftover
            copy.place = counts[place]! > 1 ? Leftover.place(of: leftover.url, for: app, naming: true) : place
            return copy
        }
    }

    struct Measured {
        var bytes: Int64
        /// 保护策略给的级别；装着照片图库、有读不到的文件夹（看不到里面有没有照片图库）都算 hard。
        var protection: Protection
        /// 个人的东西，不替用户勾：浏览器资料（保存的密码、浏览记录）、装着的应用、IDE 的 Local History（代码的修改记录）。
        var personal: Bool
    }

    /// 大小，和删掉它会碰到的最高保护级别（它里面受保护的东西也算：清理时会被拒绝的，这里就显示受保护）。
    /// 照片图库、应用在量大小时顺便找。
    static func measure(_ url: URL, policy: ProtectionPolicy) -> Measured {
        let size = DiskUsage.allocatedSize(of: url)
        guard !size.holdsPhotosLibrary, size.unreadable.isEmpty else { return Measured(bytes: size.bytes, protection: .hard, personal: false) }
        let protection = policy.protection(within: url, findingPhotosLibraries: false)
        guard protection != .hard else { return Measured(bytes: size.bytes, protection: .hard, personal: false) }
        let personal = size.holdsApp || holdsToolboxApps(url) || url.lastPathComponent == "LocalHistory"
            || UninstalledLeftoversProvider.browserProfileSearch([url]) == .found
        return Measured(bytes: size.bytes, protection: protection, personal: personal)
    }

    /// JetBrains Toolbox 的文件夹，里面有 apps（老版本的 Toolbox 把 IDE 装在这里）。
    static func holdsToolboxApps(_ url: URL) -> Bool {
        [url, url.appending(path: "Toolbox", directoryHint: .isDirectory)].contains {
            $0.lastPathComponent.caseInsensitiveCompare("Toolbox") == .orderedSame
                && FileSystem.isRealDirectory($0.appending(path: "apps", directoryHint: .isDirectory))
        }
    }

    /// 公司名：bundle ID 的第二段（com.google.Chrome → google）。只有两段的、苹果的不算。
    static func vendor(of app: InstalledApp) -> String? {
        let parts = app.bundleID.split(separator: ".")
        guard parts.count >= 3, parts[1].count >= 2, parts[1].lowercased() != "apple" else { return nil }
        return String(parts[1])
    }

    /// 叫公司名的文件夹（Application Support/Acme）装着同一家别的应用的数据：有看起来是装着的另一个应用的子文件夹
    /// （com.acme.studio-pro 叫 Acme Studio，它的 Acme/AcmeStudio、Acme/Studio），或者按这家公司的 bundle ID 起名的
    /// 子文件夹（Acme/com.acme.studio）。这时它是整个公司的，不是这个应用自己的。
    /// 看不出有别的应用的（Zotero 里的 zotero、Profiles）就是这个应用自己的资料文件夹。
    static func isVendorFolder(_ url: URL, of app: InstalledApp, otherApps: [InstalledApp]) -> Bool {
        guard let vendor = vendor(of: app)?.lowercased(), url.lastPathComponent.lowercased() == vendor,
              FileSystem.isRealDirectory(url) else { return false }
        let others = otherApps.filter {
            self.vendor(of: $0)?.lowercased() == vendor && $0.bundleID.caseInsensitiveCompare(app.bundleID) != .orderedSame
        }
        let own = app.bundleID.lowercased()
        return LibraryCachesProvider.children(of: url).contains { name in
            let n = name.lowercased()
            let parts = n.split(separator: ".")
            let bundleIDLike = parts.count >= 3 && parts[1] == Substring(vendor) && n != own && !n.hasPrefix(own + ".")
            return bundleIDLike
                || others.contains { nestedMatch(name: name, app: $0) != nil || plausiblyBelongs(name, to: $0, vendor: vendor) }
        }
    }

    /// 只留字母和数字、小写（"Acme Studio"、"AcmeStudio"、"acme-studio" 都是 acmestudio）。
    static func loose(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }

    /// 公司文件夹里的子文件夹名看起来是 other 的：不管大小写、空格和标点，和它的名字、显示名或 bundle ID 的某一段一样，
    /// 去掉开头的公司名以后一样，或者一个是另一个的开头（AcmeStudio、"Acme Studio"、studio-pro 都算 Acme Studio 的）。
    /// 宁可多认：认错了只是不把整个公司文件夹列出来。
    static func plausiblyBelongs(_ name: String, to other: InstalledApp, vendor: String) -> Bool {
        let vendor = loose(vendor)
        func forms(_ s: String) -> [String] {
            let n = loose(s)
            let stripped = n.hasPrefix(vendor) ? String(n.dropFirst(vendor.count)) : n
            return [n, stripped].filter { $0.count >= 3 && $0 != vendor }
        }
        let mine = forms(name)
        guard !mine.isEmpty else { return false }
        let idParts = other.bundleID.split(separator: ".").dropFirst(2).map(String.init)
        let theirs = ([other.name, other.displayName, other.bundleID] + idParts).flatMap(forms)
        return mine.contains { m in theirs.contains { t in m == t || t.hasPrefix(m) || m.hasPrefix(t) } }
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
    /// 卸载最后一个 JetBrains IDE 时，连同共用的文件夹（Daemon 等）一起拿走，但一个一个列：公司文件夹（Caches/JetBrains）
    /// 本身不列。Toolbox 和别的 IDE（包括同一个 IDE 装的另一份、Toolbox 装在 JetBrains/Toolbox/apps 里的）正在用的文件夹永远不动。
    /// 只对 IDE：Toolbox 不是 IDE，卸载它不拿 IDE 的数据。缓存目录里的 Local History（代码的修改记录）单独列出来。
    func jetBrainsFolders(for app: InstalledApp, otherApps: [InstalledApp]) -> [URL] {
        guard Self.isJetBrainsIDE(app) else { return [] }
        let roots = ["Application Support", "Caches", "Logs"].map {
            home.appending(path: "Library/\($0)/JetBrains", directoryHint: .isDirectory)
        }.filter { FileSystem.isRealDirectory($0) }
        let others = otherApps.filter {
            $0.bundleID.lowercased().hasPrefix("com.jetbrains.") && $0.url.standardizedFileURL != app.url.standardizedFileURL
        }.map(\.url) + toolboxInstalledApps().filter { $0.standardizedFileURL != app.url.standardizedFileURL }
        let keep = Set(others.compactMap { Self.dataDirectoryName(ofBundle: $0) }.map { $0.lowercased() } + ["toolbox"])
        let folders: [URL]
        if others.isEmpty {
            // 最后一个 IDE：JetBrains 文件夹里 Toolbox 以外的都拿
            folders = roots.flatMap { root in
                LibraryCachesProvider.children(of: root).filter { !keep.contains($0.lowercased()) }
                    .map { root.appending(path: $0, directoryHint: .isDirectory) }
            }
        } else {
            guard let dir = Self.dataDirectoryName(of: app), let product = JetBrainsProvider.Version(folderName: dir)?.product else { return [] }
            folders = roots.flatMap { root in
                LibraryCachesProvider.children(of: root)
                    .filter { JetBrainsProvider.Version(folderName: $0)?.product == product && !keep.contains($0.lowercased()) }
                    .map { root.appending(path: $0, directoryHint: .isDirectory) }
            }
        }
        return folders.flatMap { url -> [URL] in
            guard url.path.contains("/Library/Caches/"),
                  FileSystem.lexists(url.appending(path: "LocalHistory", directoryHint: .isDirectory)) else { return [url] }
            return LibraryCachesProvider.children(of: url).map { url.appending(path: $0, directoryHint: .inferFromPath) }
        }
    }

    /// JetBrains 的 IDE（有 product-info.json，或者是认得的 IDE 的 bundle ID）。Toolbox、Fleet 这些不是。
    static func isJetBrainsIDE(_ app: InstalledApp) -> Bool {
        guard app.bundleID.lowercased().hasPrefix("com.jetbrains."), app.bundleID.lowercased() != "com.jetbrains.toolbox" else { return false }
        return dataDirectoryName(of: app) != nil
            || JetBrainsProvider.bundleIDs.values.contains { $0.caseInsensitiveCompare(app.bundleID) == .orderedSame }
    }

    /// 老版本的 Toolbox 装在 Application Support/JetBrains/Toolbox/apps/<产品>/<渠道>/<版本>/ 里的 IDE。
    func toolboxInstalledApps() -> [URL] {
        let apps = home.appending(path: "Library/Application Support/JetBrains/Toolbox/apps", directoryHint: .isDirectory)
        guard FileSystem.isRealDirectory(apps),
              let e = FileManager.default.enumerator(at: apps, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                     options: [], errorHandler: { _, _ in true }) else { return [] }
        var found: [URL] = []
        for case let url as URL in e {
            if url.pathExtension.lowercased() == "app" {
                found.append(url)
                e.skipDescendants()
            } else if e.level >= 5 {
                e.skipDescendants()
            }
        }
        return found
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
        dataDirectoryName(ofBundle: app.url)
    }

    static func dataDirectoryName(ofBundle url: URL) -> String? {
        let info = url.appending(path: "Contents/Resources/product-info.json", directoryHint: .notDirectory)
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
