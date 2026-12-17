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

    /// 拆出来的块超过上限时，在最近的一层合起来：拆得最碎的子文件夹整个不列（报出来），它旁边的照样列。
    @Test func tooManyPiecesCollapseAtTheNearestLevel() throws {
        let h = try TempHome()
        try h.file("d/a", bytes: 100)
        try h.file("d/b", bytes: 100)
        for i in 0..<5 { try h.file("d/sub/x\(i)", bytes: 100) }
        try h.file("d/sub/locked/y", bytes: 100)
        let split = DiskUsage.readableSplit(of: h.url("d"), avoiding: [h.url("d/sub/locked")], limit: 3)
        #expect(split.pieces.map(\.lastPathComponent) == ["a", "b"])
        #expect(split.tooMany == [h.url("d/sub")])
        // 自己这一层就放不下：整个不列
        let whole = DiskUsage.readableSplit(of: h.url("d/sub"), avoiding: [h.url("d/sub/locked")], limit: 3)
        #expect(whole.pieces.isEmpty)
        #expect(whole.tooMany == [h.url("d/sub")])
    }

    /// 几千个读不到的兄弟文件夹：每个目录项只查一次，不随读不到的个数变慢（以前要 1.4 秒）。
    @Test func manyLockedSiblingsSplitQuickly() throws {
        let h = try TempHome()
        let root = try h.dir("Library/Caches/com.qa.perf")
        try h.file("Library/Caches/com.qa.perf/keep", bytes: 1000)
        var locked: [URL] = []
        for i in 0..<6000 { locked.append(try h.dir("Library/Caches/com.qa.perf/d\(i)")) }
        let clock = ContinuousClock()
        let start = clock.now
        let pieces = DiskUsage.readablePieces(of: root, avoiding: locked)
        let took = clock.now - start
        #expect(pieces.map(\.lastPathComponent) == ["keep"])
        #expect(took < .seconds(0.5), "\(took)")
    }

    /// r-- 的文件夹（能读名字、不能进去）：里面每个文件都 stat 不了。报这个文件夹一次，不是里面的文件各报一次。
    @Test func unsearchableFolderIsReportedOnce() throws {
        let h = try TempHome()
        try h.file("d/ok", bytes: 1_000)
        for i in 0..<5 { try h.file("d/noexec/f\(i)", bytes: 100) }
        try h.chmod("d/noexec", 0o444)
        defer { try? h.chmod("d/noexec", 0o755) }
        #expect(paths(DiskUsage.allocatedSize(of: h.url("d")).unreadable) == [h.url("d/noexec").path])
        #expect(paths(DiskUsage.allocatedSize(of: h.url("d/noexec")).unreadable) == [h.url("d/noexec").path])
        #expect(paths(DiskUsage.readableSplit(of: h.url("d"), avoiding: [h.url("d/noexec")]).pieces) == [h.url("d/ok").path])
    }

    private struct LCG {
        var state: UInt64
        mutating func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(n))
        }
    }

    /// 随机的树，随机几个锁住的文件夹（000、--x、r--）：拆出来的块互不重叠，不装着、不在锁住的文件夹里，
    /// 也不在通往它的路上；锁住的、块太多的文件夹以外每个读得到的文件正好在一块里；几块加起来不比整个大。
    @Test func randomTreesSplitCorrectly() throws {
        for seed in 1...12 {
            let h = try TempHome()
            var rng = LCG(state: UInt64(seed))
            var dirs = ["r"]
            var files: [String] = []
            for i in 0..<60 {
                let parent = dirs[rng.next(dirs.count)]
                if rng.next(3) == 0 {
                    files.append("\(parent)/f\(i)")
                    try h.file("\(parent)/f\(i)", bytes: 100 + rng.next(5000))
                } else {
                    dirs.append("\(parent)/d\(i)")
                    try h.dir("\(parent)/d\(i)")
                }
            }
            let lockedCount = 1 + rng.next(4)
            var locked: [(String, Int16)] = []
            for _ in 0..<lockedCount {
                let d = dirs[1 + rng.next(dirs.count - 1)]
                // 空的 r-- 文件夹什么都没藏：它自己可以是一块
                if ((try? FileManager.default.contentsOfDirectory(atPath: h.url(d).path)) ?? []).isEmpty { continue }
                if locked.contains(where: { d.hasPrefix($0.0 + "/") || $0.0.hasPrefix(d + "/") || $0.0 == d }) { continue }
                locked.append((d, [0o000, 0o111, 0o444][rng.next(3)]))
            }
            for (d, mode) in locked { try h.chmod(d, mode) }
            defer { for (d, _) in locked { try? h.chmod(d, 0o755) } }

            let root = h.url("r")
            let size = DiskUsage.allocatedSize(of: root)
            let split = DiskUsage.readableSplit(of: root, avoiding: size.unreadable)
            let pieces = split.pieces.map(\.path)
            let lockedPaths = locked.map { h.url($0.0).path }
            func inside(_ a: String, _ b: String) -> Bool { a == b || a.hasPrefix(b + "/") }
            for (i, p) in pieces.enumerated() {
                for (j, q) in pieces.enumerated() where i != j {
                    #expect(!inside(p, q), "seed \(seed): pieces overlap \(p) / \(q)")
                }
                for l in lockedPaths {
                    #expect(!inside(p, l) && !inside(l, p), "seed \(seed): piece \(p) touches locked \(l)")
                }
                for u in size.unreadable.map(\.path) {
                    #expect(!inside(u, p), "seed \(seed): piece \(p) holds unreadable \(u)")
                }
            }
            for f in files.map({ h.url($0).path }) where !lockedPaths.contains(where: { inside(f, $0) }) {
                let covering = pieces.filter { inside(f, $0) }.count
                let dropped = split.tooMany.contains { inside(f, $0.path) }
                #expect(covering == 1 || (covering == 0 && dropped), "seed \(seed): \(f) covered \(covering) times")
            }
            let sum = split.pieces.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: $1).bytes }
            #expect(sum <= size.bytes, "seed \(seed): pieces \(sum) > parent \(size.bytes)")
        }
    }

    /// 正好到上限的照样列；多一块就在最近的一层合起来，报出来。
    @Test func splitLimitBoundary() throws {
        let h = try TempHome()
        for i in 0..<4 { try h.file("d/f\(i)", bytes: 10) }
        try h.file("d/locked/x", bytes: 10)
        let locked = [h.url("d/locked")]
        let at = DiskUsage.readableSplit(of: h.url("d"), avoiding: locked, limit: 4)
        #expect(at.pieces.count == 4 && at.tooMany.isEmpty)
        let over = DiskUsage.readableSplit(of: h.url("d"), avoiding: locked, limit: 3)
        #expect(over.pieces.isEmpty && over.tooMany == [h.url("d")])
        // 套着的：sub 拆成 3 块，根自己 2 块；上限 4 时只有 sub 不列
        try h.file("e/a", bytes: 10)
        try h.file("e/b", bytes: 10)
        for i in 0..<3 { try h.file("e/sub/f\(i)", bytes: 10) }
        try h.file("e/sub/locked/x", bytes: 10)
        let nested = DiskUsage.readableSplit(of: h.url("e"), avoiding: [h.url("e/sub/locked")], limit: 4)
        #expect(nested.pieces.map(\.lastPathComponent) == ["a", "b"])
        #expect(nested.tooMany == [h.url("e/sub")])
        #expect(DiskUsage.pieceLimit == 2_000)
    }

    /// 很深的一条链（120 层，每层 25 个兄弟，最底下一个锁住的文件夹）：很快，块数有上限，其余的报出来。
    @Test func deepChainSplitIsFastAndBounded() throws {
        let h = try TempHome()
        var rel = "deep"
        for level in 0..<120 {
            for s in 0..<25 { try h.dir("\(rel)/s\(s)") }
            rel += "/n\(level)"
        }
        try h.dir(rel + "/locked")
        let clock = ContinuousClock()
        let start = clock.now
        let split = DiskUsage.readableSplit(of: h.url("deep"), avoiding: [h.url(rel + "/locked")])
        let took = clock.now - start
        #expect(took < .seconds(1), "\(took)")
        #expect(split.pieces.count <= DiskUsage.pieceLimit)
        #expect(!split.tooMany.isEmpty)
    }

    /// 两千个锁住的文件夹分在五百个三层深的分支里，旁边各有读得到的文件：线性，一秒以内。
    @Test func manyLockedLeavesAcrossBranchesSplitQuickly() throws {
        let h = try TempHome()
        var locked: [URL] = []
        for b in 0..<500 {
            for l in 0..<4 { locked.append(try h.dir("w/b\(b)/m/n/l\(l)")) }
            try h.file("w/b\(b)/m/n/keep", bytes: 10)
        }
        let clock = ContinuousClock()
        let start = clock.now
        let split = DiskUsage.readableSplit(of: h.url("w"), avoiding: locked)
        let took = clock.now - start
        #expect(took < .seconds(1), "\(took)")
        #expect(split.pieces.count == 500)
        #expect(split.tooMany.isEmpty)
    }
}
