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

    /// 里面的文件最新的修改时间（往下两层，大目录不往深处走）；url 是文件就是它自己的。
    /// 只看文件，不看文件夹自己的修改时间：东西移到废纸篓再放回来（在 Mac瘦身 里恢复）也会改文件夹的修改时间。
    static func newestModification(_ url: URL) -> Date? {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        func newest(_ url: URL, _ depth: Int) -> Date? {
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            guard v.isDirectory == true else { return v.contentModificationDate }
            guard depth > 0 else { return nil }
            let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)) ?? []
            return children.compactMap { newest($0, depth - 1) }.max()
        }
        return newest(url, 2)
    }
}

/// "1.2 GB" 这样的大小文字（十进制，和 Finder 一致）。0 写成"0 KB"：系统默认写成英文的"Zero KB"。
public func formatBytes(_ bytes: Int64) -> String {
    guard bytes == 0 else { return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowedUnits = .useKB
    formatter.allowsNonnumericFormatting = false
    return formatter.string(fromByteCount: 0)
}
