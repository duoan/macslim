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
    /// 这条记录是清理时哪一项的（一项有几个路径就有几条记录，itemID 都一样）。HistoryStore.append 写入时填上。
    /// 旧记录没有这个字段。
    public var itemID: UUID?

    public init(id: UUID = UUID(), sessionID: UUID, date: Date = Date(), kind: Kind, ruleID: String?, title: String,
                originalPath: String?, trashPath: String?, bytes: Int64, message: String? = nil,
                fileID: String? = nil, itemID: UUID? = nil) {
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
        self.itemID = itemID
    }
}

extension HistoryRecord {
    /// 按项目算时的身份：同一项的几个路径相同；名字一样的两项（卸载 VLC 时好几处都叫 org.videolan.vlc，
    /// 或者两次清理里的同名项目）不同。旧记录没有 itemID，按同一次清理里的规则和名字算。
    var itemKey: String {
        if let itemID { return itemID.uuidString }
        return "\(sessionID.uuidString)|\(ruleID ?? "")|\(title)"
    }

    /// 这些记录清的是几项：一项有好几个路径（好几条记录）时只算一次，按项目算，不按名字算。
    /// 清理记录里的"等 N 项"和恢复结果都用它，两边的数才对得上。
    public static func itemCount(_ records: [HistoryRecord]) -> Int { Set(records.map(\.itemKey)).count }

    /// 这些记录清的东西的名字，按顺序，同名的只列一次（数目用 itemCount）。
    public static func itemTitles(_ records: [HistoryRecord]) -> [String] {
        var seen = Set<String>()
        return records.map(\.title).filter { seen.insert($0).inserted }
    }

    /// 前几项的名字，项数比列出来的名字多时写"等 N 项"（N 按项目算）。
    public static func itemSummary(_ records: [HistoryRecord], showing limit: Int = 3) -> String {
        let shown = itemTitles(records).prefix(limit)
        let count = itemCount(records)
        let names = shown.joined(separator: tr("、"))
        return count > shown.count ? tr("\(names) 等 \(count) 项") : names
    }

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

    /// 一次写入里规则和名字都一样的记录算同一项的几个路径（Cleaner 每清一项写一次），给它们同一个 itemID；
    /// 已经有 itemID 的不改。
    public func append(_ records: [HistoryRecord]) throws {
        guard !records.isEmpty else { return }
        var records = records
        var items: [String: UUID] = [:]
        for i in records.indices where records[i].itemID == nil {
            let key = "\(records[i].sessionID.uuidString)|\(records[i].ruleID ?? "")|\(records[i].title)"
            let id = items[key] ?? UUID()
            items[key] = id
            records[i].itemID = id
        }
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
        let handle = try FileHandle(forUpdating: fileURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        // 上次写到一半就断了（崩溃、磁盘满），最后一行没有换行：先补一个，不然这次的第一条会接在那半行后面，一起读不出来
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([0x0A]) { data.insert(0x0A, at: 0) }
            try handle.seekToEnd()
        }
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
