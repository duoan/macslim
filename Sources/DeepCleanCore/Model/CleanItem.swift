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
    /// 文件夹名可能是 bundle ID（或 <bundle ID>.<后缀>，比如它的 ShipIt 更新程序），也可能是应用名（Zotero）。
    /// 按路径认：拆开读不到的部分时拆出来的 Caches/com.foo/ok 也是 com.foo 的，容器里的缓存是那个容器的应用的。
    /// 只对 caches.other 生效。
    public func droppingCachesOfRunningApps(bundleIDs: Set<String>, names: Set<String>) -> CleanItem {
        guard ruleID == "caches.other" else { return self }
        let ids = Set(bundleIDs.map { $0.lowercased() })
        let names = Set(names.map { $0.lowercased() })
        var copy = self
        copy.paths = paths.filter { url in
            !Self.cacheOwnerNames(url).contains {
                names.contains($0.lowercased()) || LibraryCachesProvider.belongsToRunningApp($0, running: ids)
            }
        }
        return copy
    }

    /// 认缓存的主人要看的名字：它自己的名字，和它所在的 Library/Caches/<名字>、Library/Containers/<名字>。
    static func cacheOwnerNames(_ url: URL) -> [String] {
        let parts = url.standardizedFileURL.pathComponents
        var names = [url.lastPathComponent]
        for i in parts.indices where i >= 1 && i + 1 < parts.count
            && parts[i - 1].caseInsensitiveCompare("Library") == .orderedSame
            && (parts[i].caseInsensitiveCompare("Caches") == .orderedSame
                || parts[i].caseInsensitiveCompare("Containers") == .orderedSame) {
            names.append(parts[i + 1])
        }
        return names
    }
}
