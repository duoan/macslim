import Foundation

public enum CleanCategory: String, Codable, CaseIterable, Sendable {
    case browser, developer, apps, systemCache, logs

    public var displayName: String {
        switch self {
        case .browser: "浏览器"
        case .developer: "开发者"
        case .apps: "应用"
        case .systemCache: "系统缓存"
        case .logs: "日志"
        }
    }
}

public enum Safety: String, Codable, Sendable {
    case safe, review

    public var displayName: String {
        switch self {
        case .safe: "安全"
        case .review: "需判断"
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
