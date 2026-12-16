import Foundation

/// 入选条件：够大，或者中等大小而且很久没用。
public struct LargeFileCriteria: Sendable {
    public var minBytes: Int64 = 500_000_000
    public var staleMinBytes: Int64 = 100_000_000
    public var staleAfter: TimeInterval = 180 * 86_400

    public init() {}

    func qualifies(bytes: Int64, lastUsed: Date, now: Date) -> Bool {
        bytes >= minBytes || (bytes >= staleMinBytes && now.timeIntervalSince(lastUsed) > staleAfter)
    }
}

public struct LargeFile: Identifiable, Hashable, Sendable {
    public var url: URL
    public var bytes: Int64
    public var lastUsed: Date
    public var isPackage: Bool
    public var isUbiquitous: Bool
    public var protection: Protection
    public var id: URL { url }

    public init(url: URL, bytes: Int64, lastUsed: Date, isPackage: Bool, isUbiquitous: Bool, protection: Protection) {
        self.url = url
        self.bytes = bytes
        self.lastUsed = lastUsed
        self.isPackage = isPackage
        self.isUbiquitous = isUbiquitous
        self.protection = protection
    }
}

public protocol UbiquityInspecting: Sendable {
    func isUbiquitous(_ url: URL) -> Bool
    func evict(_ url: URL) throws
}

public struct SystemUbiquity: UbiquityInspecting {
    public init() {}

    public func isUbiquitous(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem ?? false
    }

    public func evict(_ url: URL) throws {
        try FileManager.default.evictUbiquitousItem(at: url)
    }
}

/// 在家目录里找大文件和很久没用的文件。跳过 Library 和所有隐藏项；包（.app、.photoslibrary 等）整体算一项；不跟随符号链接。
public struct LargeFileScanner: Sendable {
    private let criteria: LargeFileCriteria
    private let ubiquity: any UbiquityInspecting
    private let lastUsed: @Sendable (URL) -> Date?

    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
        .contentModificationDateKey, .totalFileAllocatedSizeKey,
    ]
    private static let progressEvery = 500

    public init(criteria: LargeFileCriteria = .init(), ubiquity: any UbiquityInspecting,
                lastUsed: @escaping @Sendable (URL) -> Date? = InstalledApps.lastUsedDate) {
        self.criteria = criteria
        self.ubiquity = ubiquity
        self.lastUsed = lastUsed
    }

    /// progress 报告已检查的文件数（包算一个）。结果按大小从大到小。
    public func scan(home: URL, policy: ProtectionPolicy, now: Date,
                     progress: @escaping @Sendable (Int) -> Void = { _ in }) async -> [LargeFile] {
        walk(home: home, policy: policy, now: now, progress: progress)
            .sorted { $0.bytes > $1.bytes }
    }

    private enum Visit { case descend, leaf, skip }

    // 目录枚举器不能在 async 上下文里迭代，所以遍历放在同步函数里。
    private func walk(home: URL, policy: ProtectionPolicy, now: Date,
                      progress: @Sendable (Int) -> Void) -> [LargeFile] {
        let fm = FileManager.default
        var found: [LargeFile] = []
        var checked = 0

        func visit(_ url: URL) -> Visit {
            guard let v = try? url.resourceValues(forKeys: Set(Self.keys)), v.isSymbolicLink != true else { return .skip }
            let isPackage = v.isDirectory == true && v.isPackage == true
            let bytes: Int64
            if isPackage {
                bytes = DiskUsage.allocatedSize(of: url).bytes
            } else if v.isRegularFile == true {
                bytes = Int64(v.totalFileAllocatedSize ?? 0)
            } else {
                return v.isDirectory == true ? .descend : .skip
            }
            checked += 1
            if checked % Self.progressEvery == 0 { progress(checked) }
            if bytes >= criteria.staleMinBytes {
                let modified = v.contentModificationDate ?? .distantPast
                let used = max(modified, lastUsed(url) ?? .distantPast)
                if criteria.qualifies(bytes: bytes, lastUsed: used, now: now) {
                    found.append(LargeFile(url: url, bytes: bytes, lastUsed: used, isPackage: isPackage,
                                           isUbiquitous: ubiquity.isUbiquitous(url), protection: policy.protection(of: url)))
                }
            }
            return .leaf
        }

        let top = (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: Self.keys)) ?? []
        for child in top.sorted(by: { $0.path < $1.path }) {
            let name = child.lastPathComponent
            if name == "Library" || name.hasPrefix(".") { continue }
            if Task.isCancelled { break }
            guard visit(child) == .descend,
                  let e = fm.enumerator(at: child, includingPropertiesForKeys: Self.keys,
                                        options: [.skipsHiddenFiles], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                if Task.isCancelled { break }
                if visit(url) != .descend { e.skipDescendants() }
            }
        }
        progress(checked)
        return found
    }
}

/// "移除下载"：iCloud 文件只删本地副本，云端保留，需要时会重新下载。
public struct Evictor: Sendable {
    private let ubiquity: any UbiquityInspecting
    private let history: HistoryStore

    public init(ubiquity: any UbiquityInspecting, history: HistoryStore) {
        self.ubiquity = ubiquity
        self.history = history
    }

    public func evict(_ files: [LargeFile]) async -> CleanReport {
        let sessionID = UUID()
        var outcomes: [CleanOutcome] = []
        var records: [HistoryRecord] = []
        var total: Int64 = 0
        for file in files {
            let item = CleanItem(ruleID: "manual.evict", title: file.url.lastPathComponent, category: .apps, safety: .review,
                                 action: .trash, paths: [file.url], bytes: file.bytes,
                                 consequence: tr("文件留在 iCloud 里，需要时会重新下载"))
            do {
                try ubiquity.evict(file.url)
                total += file.bytes
                outcomes.append(CleanOutcome(item: item, status: .done(bytes: file.bytes)))
                records.append(HistoryRecord(sessionID: sessionID, kind: .evicted, ruleID: item.ruleID, title: item.title,
                                             originalPath: file.url.path, trashPath: nil, bytes: file.bytes))
            } catch {
                outcomes.append(CleanOutcome(item: item, status: .failed(error.localizedDescription)))
                records.append(HistoryRecord(sessionID: sessionID, kind: .failed, ruleID: item.ruleID, title: item.title,
                                             originalPath: file.url.path, trashPath: nil, bytes: 0,
                                             message: error.localizedDescription))
            }
        }
        try? await history.append(records)
        return CleanReport(sessionID: sessionID, outcomes: outcomes, bytes: total)
    }
}
