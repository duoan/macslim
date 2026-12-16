import Foundation

/// 应用替用户做决定：按"最近有没有在用"给出建议清理 / 不建议清理，并写清理由。
enum Verdict {
    static func days(since date: Date, now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(date) / 86_400))
    }

    static func ago(_ days: Int) -> String {
        days == 0 ? tr("今天") : tr("\(days) 天前")
    }

    /// 最近 `withinDays` 天里用过 → 不建议（inUse 说明删了的代价）；否则建议（idle 说明为什么可以删）。
    static func byRecentUse(_ lastUsed: Date?, now: Date, withinDays: Int,
                            inUse: (Int) -> String, idle: (Int?) -> String) -> (Safety, String) {
        guard let lastUsed else { return (.safe, idle(nil)) }
        let d = days(since: lastUsed, now: now)
        return d < withinDays ? (.review, inUse(d)) : (.safe, idle(d))
    }

    /// 文件夹和它下一层里最新的修改时间（大目录不往深处走）。
    static func newestModification(_ url: URL) -> Date? {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        var newest = try? url.resourceValues(forKeys: Set(keys)).contentModificationDate
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)) ?? []
        for child in children {
            if let d = try? child.resourceValues(forKeys: Set(keys)).contentModificationDate, d > (newest ?? .distantPast) {
                newest = d
            }
        }
        return newest
    }
}

/// "1.2 GB" 这样的大小文字（十进制，和 Finder 一致）。
public func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
