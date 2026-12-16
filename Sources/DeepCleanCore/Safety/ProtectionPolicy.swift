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
/// 路径先 standardize（去掉 ..），不解析符号链接；比较时不区分大小写（APFS 默认不区分）。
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
        let h = Self.components(home)
        self.home = h
        self.applicationsDirs = applicationsDirs.map(Self.components)

        func rel(_ parts: String...) -> [String] { h + parts }

        hardSubtrees = [
            rel("Library", "Keychains"),
            rel("Library", "Mobile Documents"),
            rel("Pictures", "*.photoslibrary"),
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
        ] + applicationsDirs.map(Self.components)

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
        soft += extraSoftPaths.map(Self.components)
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
        ProtectionPolicy(copying: self, extraSoft: softPaths.map(Self.components))
    }

    public func protection(of url: URL) -> Protection { protection(of: url, allowAppData: false) }

    private func hardTrees(allowAppData: Bool) -> [[String]] {
        allowAppData ? hardSubtrees : hardSubtrees + appDataSubtrees
    }

    private func protection(of url: URL, allowAppData: Bool) -> Protection {
        let target = Self.components(url)
        let excepted = hardExceptions.contains { Self.matches(prefix: $0, target, exact: false) }
        if (!excepted && hardTrees(allowAppData: allowAppData).contains(where: { Self.matches(prefix: $0, target, exact: false) }))
            || hardExact.contains(where: { Self.matches(prefix: $0, target, exact: true) }) {
            return .hard
        }
        if softSubtrees.contains(where: { Self.matches(prefix: $0, target, exact: false) }) {
            return isAppCache(target) || ProjectArtifactsProvider.isArtifact(url) ? .none : .soft
        }
        return .none
    }

    /// 受保护的应用数据（飞书的 aha）里的 Chromium 缓存文件夹，本身和里面都不受保护。
    private func isAppCache(_ target: [String]) -> Bool {
        let support = home + ["Library", "Application Support"]
        guard target.count > support.count, Array(target.prefix(support.count)) == support else { return false }
        let inside = Array(target.dropFirst(support.count))
        guard inside.count >= 2 else { return false }
        return (2...inside.count).contains { AppDataCachesProvider.isCacheFolder(Array(inside.prefix($0))) }
    }

    /// 删掉 url 等于删掉它里面的一切：返回它自己的保护级别，和它里面任何受保护路径的级别中最高的那个。
    public func protection(within url: URL) -> Protection { protection(within: url, allowAppData: false) }

    private func protection(within url: URL, allowAppData: Bool) -> Protection {
        let target = Self.components(url)
        let own = protection(of: url, allowAppData: allowAppData)
        guard own != .hard else { return .hard }
        if (hardTrees(allowAppData: allowAppData) + hardExact).contains(where: { Self.holds($0, target, url) }) { return .hard }
        if own == .soft || softSubtrees.contains(where: { Self.holds($0, target, url) }) { return .soft }
        return .none
    }

    /// url 里面受保护内容所在的下一级名字（比如对 Google 文件夹返回 ["Chrome"]），用来在确认框里说清楚。
    public func protectedChildren(within url: URL) -> [String] {
        let target = Self.components(url)
        var names: [String] = []
        for entry in hardSubtrees + appDataSubtrees + hardExact + softSubtrees where Self.holds(entry, target, url) {
            let next = entry[target.count]
            if !PathPattern.isWildcard(next), !names.contains(where: { $0.caseInsensitiveCompare(next) == .orderedSame }) {
                names.append(next)
            }
        }
        return names
    }

    /// target 里面真的有符合保护名单 entry 的东西：entry 比 target 长、前面几段对得上，
    /// 而且剩下的部分在 target 下面展开后确实存在（`Chrome/*/Cookies` 的 `*` 不会让任何 Chrome 子文件夹都算受保护）。
    private static func holds(_ entry: [String], _ target: [String], _ url: URL) -> Bool {
        guard entry.count > target.count,
              matches(prefix: Array(entry.prefix(target.count)), target, exact: true) else { return false }
        let rest = entry[target.count...].joined(separator: "/")
        return !PathPattern.expand(rest, home: url.standardizedFileURL).isEmpty
    }

    /// 在家目录或某个应用程序目录的里面（不能是这些根目录本身）。
    public func isWithinAllowedRoots(_ url: URL) -> Bool {
        let target = Self.components(url)
        return ([home] + applicationsDirs).contains { root in
            target.count > root.count && Self.matches(prefix: root, target, exact: false, literal: true)
        }
    }

    public func permits(_ url: URL, origin: DeleteOrigin) -> Bool {
        guard isWithinAllowedRoots(url) else { return false }
        if origin == .appData { return protection(within: url, allowAppData: true) != .hard }
        switch protection(within: url) {
        case .hard: return false
        case .soft: return origin != .rule
        case .none: return true
        }
    }

    // MARK: - 匹配

    static func components(_ url: URL) -> [String] {
        url.standardizedFileURL.pathComponents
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
