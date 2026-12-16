import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct DiskUsageTests {
    @Test func allocatedSizeCountsBlocksNotLength() throws {
        let h = try TempHome()
        let u = h.url("sparse.img")
        FileManager.default.createFile(atPath: u.path, contents: nil)
        let fh = try FileHandle(forWritingTo: u)
        try fh.seek(toOffset: 100_000_000)
        try fh.write(contentsOf: Data([1]))
        try fh.close()
        let logical = try FileManager.default.attributesOfItem(atPath: u.path)[.size] as! UInt64
        #expect(logical > 100_000_000)
        #expect(DiskUsage.allocatedSize(of: u).bytes < 1_000_000)
    }

    @Test func sumsNestedFiles() throws {
        let h = try TempHome()
        try h.file("d/a", bytes: 10_000)
        try h.file("d/sub/b", bytes: 10_000)
        try h.file("d/sub/deeper/c", bytes: 10_000)
        let size = DiskUsage.allocatedSize(of: h.url("d"))
        #expect(size.bytes >= 30_000)
        #expect(size.bytes < 60_000)
        #expect(size.unreadable.isEmpty)
    }

    @Test func doesNotFollowSymlinks() throws {
        let h = try TempHome()
        let big = try h.file("big.bin", bytes: 2_000_000)
        try h.file("d/small", bytes: 100)
        try h.symlink("d/link", to: big)
        #expect(DiskUsage.allocatedSize(of: h.url("d")).bytes < 65_536)
    }

    @Test func reportsUnreadableSubfolder() throws {
        let h = try TempHome()
        try h.file("d/readable", bytes: 10_000)
        try h.file("d/locked/secret", bytes: 10_000)
        try h.chmod("d/locked", 0o000)
        let size = DiskUsage.allocatedSize(of: h.url("d"))
        #expect(paths(size.unreadable) == [h.url("d/locked").path])
        #expect(size.bytes >= 10_000)
    }

    /// 硬链接只算一次，符号链接不跟，要跳过的路径不量，读不到的文件夹报出来。
    @Test func hardLinksSymlinksSkipsAndUnreadableTogether() throws {
        let h = try TempHome()
        let f = try h.file("d/a/big", bytes: 1_000_000)
        try FileManager.default.linkItem(at: f, to: h.url("d/a/big-link"))
        try h.symlink("d/a/to-outside", to: h.url("outside"))
        try h.file("outside/huge", bytes: 3_000_000)
        try h.file("d/skip/deep/x", bytes: 2_000_000)
        try h.file("d/locked/x", bytes: 10)
        try h.chmod("d/locked", 0o000)
        let r = DiskUsage.allocatedSize(of: h.url("d"), skipping: [h.url("d/skip/deep").path])
        #expect(r.bytes >= 1_000_000)
        #expect(r.bytes < 1_400_000, "\(r.bytes)")
        #expect(r.unreadable.map(\.lastPathComponent) == ["locked"])
    }

    @Test func missingPathIsZero() throws {
        let h = try TempHome()
        let size = DiskUsage.allocatedSize(of: h.url("nope"))
        #expect(size == SizeResult(bytes: 0, unreadable: []))
    }
}
