import Foundation

public enum Protection: Int, Comparable, Sendable {
    /// 规则可以清。
    case none
    /// 第二级：规则不能碰、不会被自动勾选，但用户可以手动选（需要再确认）。
    case soft
    /// 第一级：用户手动选也删不掉。
    case hard

    public static func < (a: Protection, b: Protection) -> Bool { a.rawValue < b.rawValue }
}

public enum DeleteOrigin: Sendable {
    case rule, manual, uninstall
    /// 用户在"苹果自带应用"里明确点了"删除这个应用的全部数据"：只有这时邮件、信息的数据才能删。
    case appData
}

/// 设计 §9 的两级保护名单，以及"只在家目录和应用程序目录下删除"的限制。
/// 路径除最后一段外按内核的方式解析符号链接和 ..（经过替身进到钥匙串的路径就是钥匙串）；
/// 最后一段是替身的话不解析，删它只是移走替身。比较时不区分大小写（APFS 默认不区分）。
public struct ProtectionPolicy: Sendable {
    private let home: [String]
    private let applicationsDirs: [[String]]
    private let hardSubtrees: [[String]]
    /// 邮件和信息：和第一级一样谁都删不掉，只有 .appData 例外。
    private let appDataSubtrees: [[String]]
    private let hardExact: [[String]]
    /// 第一级名单里允许清的地方：信息的附件和预览缩略图（聊天记录 chat.db 还是删不掉）。
    private let hardExceptions: [[String]]
    private let softSubtrees: [[String]]

    public init(home: URL, applicationsDirs: [URL], extraSoftPaths: [URL] = []) {
        // 名单按解析过的家目录来写（/var 和 /private/var、家目录本身是替身，都对得上）。
        let h = Self.resolved(home, keepingLast: false)
        self.home = h
        self.applicationsDirs = applicationsDirs.map { Self.resolved($0, keepingLast: false) }

        func rel(_ parts: String...) -> [String] { h + parts }

        hardSubtrees = [
            rel("Library", "Keychains"),
            rel("Library", "Mobile Documents"),
        ]
        appDataSubtrees = [rel("Library", "Mail"), rel("Library", "Messages")]
        hardExceptions = [
            rel("Library", "Messages", "Attachments", "*"),
            rel("Library", "Messages", "Caches", "*"),
        ]
        hardExact = [
            h,
            rel("Library"),
            rel("Library", "*"),
            rel("Documents"), rel("Desktop"), rel("Downloads"), rel("Pictures"),
            rel("Movies"), rel("Music"), rel("Public"), rel("Applications"), rel(".Trash"),
        ] + self.applicationsDirs

        let chromeUserData = ["History", "Cookies", "Login Data", "Local Storage", "IndexedDB",
                              "Extensions", "Bookmarks", "Preferences"]
        var soft: [[String]] = chromeUserData.flatMap { name in
            [rel("Library", "Application Support", "Google", "Chrome", "*", name),
             rel("Library", "Application Support", "Google", "Chrome", "*", name + "-journal")]
        }
        soft += [
            rel("Library", "Application Support", "LarkShell", "sdk_storage"),
            rel("Library", "Application Support", "LarkShell", "aha"),
            rel("Documents", "*"), rel("Desktop", "*"), rel("Pictures", "*"), rel("Projects", "*"),
        ]
        soft += extraSoftPaths.map { Self.resolved($0, keepingLast: false) }
        softSubtrees = soft
    }

    private init(copying p: ProtectionPolicy, extraSoft: [[String]]) {
        home = p.home
        applicationsDirs = p.applicationsDirs
        hardSubtrees = p.hardSubtrees
        appDataSubtrees = p.appDataSubtrees
        hardExceptions = p.hardExceptions
        hardExact = p.hardExact
        softSubtrees = p.softSubtrees + extraSoft
    }

    public func adding(softPaths: [URL]) -> ProtectionPolicy {
        ProtectionPolicy(copying: self, extraSoft: softPaths.map { Self.resolved($0, keepingLast: false) })
    }

    public func protection(of url: URL) -> Protection {
        protection(of: Self.resolved(url, keepingLast: true), allowAppData: false)
    }

    private func hardTrees(allowAppData: Bool) -> [[String]] {
        allowAppData ? hardSubtrees : hardSubtrees + appDataSubtrees
    }

    /// target 是解析过的路径段。
    private func protection(of target: [String], allowAppData: Bool) -> Protection {
        let excepted = hardExceptions.contains { Self.matches(prefix: $0, target, exact: false) }
        if (!excepted && hardTrees(allowAppData: allowAppData).contains(where: { Self.matches(prefix: $0, target, exact: false) }))
            || hardExact.contains(where: { Self.matches(prefix: $0, target, exact: true) })
            || isInPhotosLibrary(target) {
            return .hard
        }
        if softSubtrees.contains(where: { Self.matches(prefix: $0, target, exact: false) }) {
            return isAppCache(target) || ProjectArtifactsProvider.isArtifact(Self.url(target)) ? .none : .soft
        }
        return .none
    }

    /// 照片图库可以放在任何地方（~/Pictures 下面一层只是默认位置）：家目录里任何 *.photoslibrary 和它里面的东西。
    private func isInPhotosLibrary(_ target: [String]) -> Bool {
        isWithinHome(target) && target[home.count...].contains(where: Self.isPhotosLibraryName)
    }

    private func isWithinHome(_ target: [String]) -> Bool {
        target.count > home.count && Self.matches(prefix: home, target, exact: false, literal: true)
    }

    private static func isPhotosLibraryName(_ name: String) -> Bool {
        name.lowercased().hasSuffix(photosLibrarySuffix)
    }

    private static let photosLibrarySuffix = ".photoslibrary"

    /// 受保护的应用数据（飞书的 aha）里的 Chromium 缓存文件夹，本身和里面都不受保护。
    private func isAppCache(_ target: [String]) -> Bool {
        let support = home + ["Library", "Application Support"]
        guard target.count > support.count, Array(target.prefix(support.count)) == support else { return false }
        let inside = Array(target.dropFirst(support.count))
        guard inside.count >= 2 else { return false }
        return (2...inside.count).contains { AppDataCachesProvider.isCacheFolder(Array(inside.prefix($0))) }
    }

    /// 删掉 url 等于删掉它里面的一切：返回它自己的保护级别，和它里面任何受保护路径的级别中最高的那个。
    public func protection(within url: URL) -> Protection {
        protection(within: Self.resolved(url, keepingLast: true), allowAppData: false)
    }

    private func protection(within target: [String], allowAppData: Bool) -> Protection {
        let own = protection(of: target, allowAppData: allowAppData)
        guard own != .hard else { return .hard }
        if (hardTrees(allowAppData: allowAppData) + hardExact).contains(where: { Self.holds($0, target) }) { return .hard }
        if holdsPhotosLibrary(target) { return .hard }
        if own == .soft || softSubtrees.contains(where: { Self.holds($0, target) }) { return .soft }
        return .none
    }

    /// 文件夹里（不管多深）有没有照片图库。缓存、日志、开发工具的数据和能重建的项目产物不找：
    /// 动辄几十万个文件，规则清的主要就是这些（扫描时每条路径都要查一遍），图库也不会放在那里。
    private func holdsPhotosLibrary(_ target: [String]) -> Bool {
        guard isWithinHome(target) else { return false }
        let machineMade = [["Library", "Caches"], ["Library", "Logs"], ["Library", "Developer"]].map { home + $0 }
        guard !machineMade.contains(where: { Self.matches(prefix: $0, target, exact: false) }) else { return false }
        let url = Self.url(target)
        guard FileSystem.isRealDirectory(url), !ProjectArtifactsProvider.isArtifact(url) else { return false }
        return Self.findsPhotosLibrary(inside: url.path)
    }

    /// 走的时候不进去的文件夹：git 仓库，和能重建的项目产物（依赖、编译结果）。名字对不上的不用再看标记。
    private static func isMachineMadeFolder(_ path: UnsafePointer<CChar>, name: String) -> Bool {
        if name == ".git" || ProjectArtifactsProvider.byName.contains(name) { return true }
        return ProjectArtifactsProvider.byMarker[name] != nil
            && ProjectArtifactsProvider.isArtifact(URL(filePath: String(cString: path)))
    }

    /// 只读目录项、不 stat 普通文件，找到一个就停；不跟随替身、不跨卷。
    /// 读不了的文件夹看不到里面（没有完全磁盘访问权限的地方，Mac瘦身本来也移不走）。
    private static func findsPhotosLibrary(inside path: String) -> Bool {
        let suffix = photosLibrarySuffix
        let n = suffix.utf8.count
        var found = false
        path.withCString { cPath in
            var roots: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: cPath), nil]
            guard let fts = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV | FTS_NOSTAT, nil) else { return }
            defer { fts_close(fts) }
            while let entry = fts_read(fts) {
                let e = entry.pointee
                let length = Int(e.fts_pathlen)
                guard e.fts_level > 0, let p = e.fts_path else { continue }
                if length >= n, strncasecmp(p + (length - n), suffix, n) == 0 {
                    found = true
                    return
                }
                if Int32(e.fts_info) == FTS_D,
                   isMachineMadeFolder(p, name: String(cString: p + (length - Int(e.fts_namelen)))) {
                    fts_set(fts, entry, FTS_SKIP)
                }
            }
        }
        return found
    }

    /// url 里面受保护内容所在的下一级名字（比如对 Google 文件夹返回 ["Chrome"]），用来在确认框里说清楚。
    public func protectedChildren(within url: URL) -> [String] {
        let target = Self.resolved(url, keepingLast: true)
        var names: [String] = []
        for entry in hardSubtrees + appDataSubtrees + hardExact + softSubtrees where Self.holds(entry, target) {
            let next = entry[target.count]
            if !PathPattern.isWildcard(next), !names.contains(where: { $0.caseInsensitiveCompare(next) == .orderedSame }) {
                names.append(next)
            }
        }
        return names
    }

    /// target 里面真的有符合保护名单 entry 的东西：entry 比 target 长、前面几段对得上，
    /// 而且剩下的部分在 target 下面展开后确实存在（`Chrome/*/Cookies` 的 `*` 不会让任何 Chrome 子文件夹都算受保护）。
    private static func holds(_ entry: [String], _ target: [String]) -> Bool {
        guard entry.count > target.count,
              matches(prefix: Array(entry.prefix(target.count)), target, exact: true) else { return false }
        let rest = entry[target.count...].joined(separator: "/")
        return !PathPattern.expand(rest, home: url(target)).isEmpty
    }

    /// 在家目录或某个应用程序目录的里面（不能是这些根目录本身）。经过替身指到外面去的路径不算。
    public func isWithinAllowedRoots(_ url: URL) -> Bool {
        isWithinAllowedRoots(Self.resolved(url, keepingLast: true))
    }

    private func isWithinAllowedRoots(_ target: [String]) -> Bool {
        ([home] + applicationsDirs).contains { root in
            target.count > root.count && Self.matches(prefix: root, target, exact: false, literal: true)
        }
    }

    public func permits(_ url: URL, origin: DeleteOrigin) -> Bool {
        let target = Self.resolved(url, keepingLast: true)
        guard isWithinAllowedRoots(target) else { return false }
        if origin == .appData { return protection(within: target, allowAppData: true) != .hard }
        switch protection(within: target, allowAppData: false) {
        case .hard: return false
        case .soft: return origin != .rule
        case .none: return true
        }
    }

    // MARK: - 匹配

    /// 只按字面去掉 . 和 ..，不碰文件系统（Scanner 用它判断两条路径是否重叠）。
    static func components(_ url: URL) -> [String] {
        url.standardizedFileURL.pathComponents
    }

    /// 内核实际会走到的位置：存在的部分用 realpath 解析符号链接和 ..（/var → /private/var 也在这里统一），
    /// 不存在的部分按字面处理（不存在的东西不可能是替身）。keepingLast 时最后一段原样保留：
    /// 它自己是替身的话，删掉的只是替身。
    static func resolved(_ url: URL, keepingLast: Bool) -> [String] {
        var parts = url.absoluteURL.pathComponents
        var tail: [String] = []
        if keepingLast, parts.count > 1, let last = parts.last, last != ".", last != ".." {
            tail = [parts.removeLast()]
        }
        var rest: [String] = []
        var base = realPath(parts)
        while base == nil, parts.count > 1 {
            rest.insert(parts.removeLast(), at: 0)
            base = realPath(parts)
        }
        var result = base ?? parts
        for part in rest + tail {
            switch part {
            case ".", "": continue
            case "..": if result.count > 1 { result.removeLast() }
            default: result.append(part)
            }
        }
        return result
    }

    private static func realPath(_ parts: [String]) -> [String]? {
        let path = "/" + parts.dropFirst().joined(separator: "/")
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return URL(filePath: String(cString: real)).pathComponents
    }

    private static func url(_ parts: [String]) -> URL {
        URL(filePath: "/" + parts.dropFirst().joined(separator: "/"))
    }

    /// prefix 的每一段都和 target 对应段匹配（`*` 等通配符按 fnmatch，大小写不敏感，`*` 也匹配点开头的名字）。
    private static func matches(prefix: [String], _ target: [String], exact: Bool, literal: Bool = false) -> Bool {
        guard exact ? target.count == prefix.count : target.count >= prefix.count else { return false }
        for (p, t) in zip(prefix, target) {
            if literal || !PathPattern.isWildcard(p) {
                if p.caseInsensitiveCompare(t) != .orderedSame { return false }
            } else if fnmatch(p, t, FNM_CASEFOLD) != 0 {
                return false
            }
        }
        return true
    }
}
