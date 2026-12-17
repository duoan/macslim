import Foundation

public enum RestoreOutcome: Hashable, Sendable {
    case restored(HistoryRecord)
    /// 原位置已经有同名项目，没有覆盖。
    case conflict(HistoryRecord)
    /// 废纸篓里已经没有这个项目了。
    case missing(HistoryRecord)
    case failed(HistoryRecord, String)
}

extension RestoreOutcome {
    /// 恢复结果的第一句。和清理记录里的"等 N 项"一样按项目算（不按名字：两项同名也是两项）；
    /// 一项有好几个路径时，把文件和文件夹数另外写出来。
    public static func summary(_ outcomes: [RestoreOutcome]) -> String {
        let restored = outcomes.compactMap { outcome -> HistoryRecord? in
            if case .restored(let record) = outcome { record } else { nil }
        }
        let items = HistoryRecord.itemCount(restored)
        guard restored.count != items else { return tr("已恢复 \(items) 项。") }
        return tr("已恢复 \(items) 项") + tr("（共 \(restored.count) 个文件和文件夹）。")
    }
}

public struct PurgeResult: Sendable, Equatable {
    public var bytes: Int64
    public var failures: [String]
}

/// 废纸篓：恢复、清空 MacSlim 的项目、清空整个废纸篓、统计大小。
public struct TrashManager: Sendable {
    private let history: HistoryStore
    public let trashDirectory: URL

    public init(history: HistoryStore, trashDirectory: URL) {
        self.history = history
        self.trashDirectory = trashDirectory
    }

    /// `.trashed` 记录里，之后没被恢复或永久删除、而且废纸篓里还在的。
    public func deepCleanItemsInTrash() async throws -> [HistoryRecord] {
        let records = try await history.all()
        var latest: [String: HistoryRecord.Kind] = [:]
        for r in records {
            if let path = r.trashPath { latest[path] = r.kind }
        }
        var seen = Set<String>()
        return records.reversed().filter { r in
            guard r.kind == .trashed, let path = r.trashPath, latest[path] == .trashed,
                  seen.insert(path).inserted else { return false }
            return isOurs(r)
        }.reversed()
    }

    /// 废纸篓里这个位置上的，确实还是 MacSlim 当初放进去的那一个：
    /// 直接在废纸篓目录下，而且文件身份和记录的一致。用户在 Finder 里清空废纸篓后自己又扔进同名文件，
    /// 或者记录指向废纸篓以外的地方，都不算。没记身份的旧记录也不算。
    private func isOurs(_ r: HistoryRecord) -> Bool {
        guard let path = r.trashPath, let fileID = r.fileID else { return false }
        let url = URL(filePath: path)
        let parent = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
        let trash = trashDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        return parent == trash && FileSystem.identity(url) == fileID
    }

    public func deepCleanTrashSize() async throws -> Int64 {
        try await deepCleanItemsInTrash().reduce(0) { $0 + DiskUsage.allocatedSize(of: URL(filePath: $1.trashPath!)).bytes }
    }

    public func restore(_ records: [HistoryRecord], sessionID: UUID) async -> [RestoreOutcome] {
        var outcomes: [RestoreOutcome] = []
        var log: [HistoryRecord] = []
        let fm = FileManager.default
        for r in records {
            guard let trashPath = r.trashPath, let originalPath = r.originalPath else {
                outcomes.append(.missing(r))
                continue
            }
            let from = URL(filePath: trashPath)
            let to = URL(filePath: originalPath)
            guard isOurs(r) else {
                outcomes.append(.missing(r))
                continue
            }
            guard !FileSystem.lexists(to) else {
                outcomes.append(.conflict(r))
                continue
            }
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: from, to: to)
                outcomes.append(.restored(r))
                log.append(HistoryRecord(sessionID: sessionID, kind: .restored, ruleID: r.ruleID, title: r.title,
                                         originalPath: originalPath, trashPath: trashPath, bytes: r.bytes,
                                         itemID: r.itemID))
            } catch {
                outcomes.append(.failed(r, error.localizedDescription))
            }
        }
        try? await history.append(log)
        return outcomes
    }

    /// 只永久删除 MacSlim 放进废纸篓的项目。
    public func purgeDeepCleanItems(sessionID: UUID) async throws -> PurgeResult {
        let items = try await deepCleanItemsInTrash()
        return await remove(items.map { URL(filePath: $0.trashPath!) }, deepClean: items, sessionID: sessionID)
    }

    /// 读不了废纸篓目录（没有完全磁盘访问权限）时返回 nil。
    public func entireTrashSize() -> Int64? {
        guard (try? FileManager.default.contentsOfDirectory(atPath: trashDirectory.path)) != nil else { return nil }
        return DiskUsage.allocatedSize(of: trashDirectory).bytes
    }

    /// 永久删除废纸篓里的全部内容（包括不是 MacSlim 放进去的）。
    public func emptyEntireTrash(sessionID: UUID) async throws -> PurgeResult {
        let names = try FileManager.default.contentsOfDirectory(atPath: trashDirectory.path)
        let urls = names.map { trashDirectory.appending(path: $0, directoryHint: .inferFromPath) }
        return await remove(urls, deepClean: try await deepCleanItemsInTrash(), sessionID: sessionID)
    }

    private func remove(_ urls: [URL], deepClean: [HistoryRecord], sessionID: UUID) async -> PurgeResult {
        let byPath = Dictionary(deepClean.map { ($0.trashPath!, $0) }, uniquingKeysWith: { a, _ in a })
        var bytes: Int64 = 0
        var failures: [String] = []
        var log: [HistoryRecord] = []
        for url in urls {
            let size = DiskUsage.allocatedSize(of: url).bytes
            do {
                try FileManager.default.removeItem(at: url)
                bytes += size
                if let r = byPath[url.path] {
                    log.append(HistoryRecord(sessionID: sessionID, kind: .purged, ruleID: r.ruleID, title: r.title,
                                             originalPath: r.originalPath, trashPath: url.path, bytes: size,
                                             itemID: r.itemID))
                }
            } catch {
                failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        try? await history.append(log)
        return PurgeResult(bytes: bytes, failures: failures)
    }
}
