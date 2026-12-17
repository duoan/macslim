import Foundation

public struct HistoryRecord: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case trashed, commandRun, evicted, restored, purged, failed
    }

    public var id: UUID
    public var sessionID: UUID
    public var date: Date
    public var kind: Kind
    public var ruleID: String?
    public var title: String
    public var originalPath: String?
    public var trashPath: String?
    public var bytes: Int64
    public var message: String?
    /// .trashed 记录：移进废纸篓之后那个项目的身份（见 FileSystem.identity）。旧记录没有这个字段。
    public var fileID: String?

    public init(id: UUID = UUID(), sessionID: UUID, date: Date = Date(), kind: Kind, ruleID: String?, title: String,
                originalPath: String?, trashPath: String?, bytes: Int64, message: String? = nil,
                fileID: String? = nil) {
        self.id = id
        self.sessionID = sessionID
        self.date = date
        self.kind = kind
        self.ruleID = ruleID
        self.title = title
        self.originalPath = originalPath
        self.trashPath = trashPath
        self.bytes = bytes
        self.message = message
        self.fileID = fileID
    }
}

extension HistoryRecord {
    /// 这些记录清的是哪几项：一项有好几个路径（好几条记录）时只算一次，按项目名算。
    /// 清理记录里的"等 N 项"和恢复结果都用它，两边的数才对得上。
    public static func itemTitles(_ records: [HistoryRecord]) -> [String] {
        var seen = Set<String>()
        return records.map(\.title).filter { seen.insert($0).inserted }
    }

    public static func itemCount(_ records: [HistoryRecord]) -> Int { itemTitles(records).count }

    /// 一条"移到废纸篓"记录之后紧接着的结局：.restored 或 .purged。
    /// 还在废纸篓里，或者结局没有记下来（比如在 Finder 里清空了废纸篓），就是 nil。
    /// 同一个废纸篓路径可能被以后的清理重复使用，所以遇到下一条同路径的 .trashed 就停。
    public static func fate(of record: HistoryRecord, in records: [HistoryRecord]) -> Kind? {
        guard let trashPath = record.trashPath,
              let index = records.firstIndex(where: { $0.id == record.id }) else { return nil }
        let next = records[(index + 1)...].first {
            $0.trashPath == trashPath && [.restored, .purged, .trashed].contains($0.kind)
        }
        return next?.kind == .trashed ? nil : next?.kind
    }
}

/// 只追加的 JSONL 日志。解析不了的行直接跳过。
public actor HistoryStore {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func defaultURL(home: URL) -> URL {
        AppEnvironment.supportDirectory(home: home).appending(path: "history.jsonl", directoryHint: .notDirectory)
    }

    public func append(_ records: [HistoryRecord]) throws {
        guard !records.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data()
        for record in records {
            data.append(try encoder.encode(record))
            data.append(0x0A)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: fileURL.path) {
            try data.write(to: fileURL)
            return
        }
        let handle = try FileHandle(forWritingTo: fileURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    public func all() throws -> [HistoryRecord] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(HistoryRecord.self, from: Data($0)) }
    }
}
