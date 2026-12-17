import Foundation

public enum CleanCategory: String, Codable, CaseIterable, Sendable {
    case browser, developer, apps, systemCache, logs

    public var displayName: String {
        switch self {
        case .browser: tr("浏览器")
        case .developer: tr("开发者")
        case .apps: tr("应用")
        case .systemCache: tr("系统缓存")
        case .logs: tr("日志")
        }
    }
}

/// 应用给出的建议。不再让用户自己判断：每一项都写清为什么建议清、为什么不建议清（见 consequence）。
public enum Safety: String, Codable, Sendable {
    /// 建议清理：默认勾选。
    case safe
    /// 不建议清理：默认不勾，理由写在 consequence 里；用户仍然可以自己勾上。
    case review

    public var displayName: String {
        switch self {
        case .safe: tr("建议清理")
        case .review: tr("不建议清理")
        }
    }
}

public struct ShellCommand: Codable, Hashable, Sendable {
    public var executable: String
    public var arguments: [String]

    public init(executable: String, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }
}

public enum ItemAction: Hashable, Sendable {
    case trash
    case run(ShellCommand)
}

public struct CleanItem: Identifiable, Hashable, Sendable {
    public var ruleID: String
    public var title: String
    public var category: CleanCategory
    public var safety: Safety
    public var action: ItemAction
    /// `.trash`：要移到废纸篓的路径；`.run`：只用来测量大小。
    public var paths: [URL]
    /// 由 Scanner 填写。
    public var bytes: Int64
    public var ownerBundleIDs: [String]
    /// "删了之后会怎样"。
    public var consequence: String

    public init(ruleID: String, title: String, category: CleanCategory, safety: Safety, action: ItemAction,
                paths: [URL], bytes: Int64 = 0, ownerBundleIDs: [String] = [], consequence: String) {
        self.ruleID = ruleID
        self.title = title
        self.category = category
        self.safety = safety
        self.action = action
        self.paths = paths
        self.bytes = bytes
        self.ownerBundleIDs = ownerBundleIDs
        self.consequence = consequence
    }

    public var id: String { "\(ruleID)|\(paths.first?.path ?? "")" }

    public var isReversible: Bool {
        if case .trash = action { return true }
        return false
    }

    public func isDefaultSelected(running: Set<String>) -> Bool {
        safety == .safe && runningOwners(in: running).isEmpty
    }

    /// 关联应用里正在运行的那些（bundle ID 不区分大小写）。
    public func runningOwners(in running: Set<String>) -> [String] {
        let lowered = Set(running.map { $0.lowercased() })
        return ownerBundleIDs.filter { lowered.contains($0.lowercased()) }
    }
}

extension CleanItem {
    /// "系统和其他程序的缓存"是扫描时拼的：清理那一刻才打开的应用，它的缓存要去掉。
    /// 按路径认主人：Library/Caches/<bundle ID>（或 <bundle ID>.<后缀>，比如它的 ShipIt 更新程序）、
    /// Library/Containers/<bundle ID>。拆开读不到的部分时拆出来的 Caches/com.foo/ok 也是 com.foo 的。
    /// 应用名（Zotero）只和最外面的 Library/Caches/<名字> 比：规则就是按它认的主人。拆出来的一块叫什么（Caches/com.other.tool/Code）
    /// 不说明它是谁的，不拿它和应用名比。认不出主人（不在这两个地方）时拿不准：名字或 bundle ID 对得上就去掉。
    /// 只对 caches.other 生效。
    public func droppingCachesOfRunningApps(bundleIDs: Set<String>, names: Set<String>) -> CleanItem {
        guard ruleID == "caches.other" else { return self }
        let ids = Set(bundleIDs.map { $0.lowercased() })
        let names = Set(names.map { $0.lowercased() })
        var copy = self
        copy.paths = paths.filter { url in
            let owner = Self.cacheOwners(url)
            let unsure = owner.folders.isEmpty
            let byID = unsure ? [url.lastPathComponent] : owner.folders
            let byName = unsure ? [url.lastPathComponent] : owner.topLevel.map { [$0] } ?? []
            return !byID.contains { LibraryCachesProvider.belongsToRunningApp($0, running: ids) }
                && !byName.contains { names.contains($0.lowercased()) }
        }
        return copy
    }

    /// 缓存的主人所在的文件夹名：路径上每个 Library/Caches/<名字>、Library/Containers/<名字>（容器里的缓存两个都有）。
    /// topLevel：最外面那个是 Library/Caches/<名字>（不在容器里）时的名字。
    static func cacheOwners(_ url: URL) -> (folders: [String], topLevel: String?) {
        let parts = url.standardizedFileURL.pathComponents
        var folders: [String] = []
        var topLevel: String?
        for i in parts.indices where i >= 1 && i + 1 < parts.count
            && parts[i - 1].caseInsensitiveCompare("Library") == .orderedSame {
            let isCaches = parts[i].caseInsensitiveCompare("Caches") == .orderedSame
            guard isCaches || parts[i].caseInsensitiveCompare("Containers") == .orderedSame else { continue }
            if folders.isEmpty, isCaches { topLevel = parts[i + 1] }
            folders.append(parts[i + 1])
        }
        return (folders, topLevel)
    }
}
