import Foundation

public struct SpaceNode: Identifiable, Hashable, Sendable {
    public var url: URL
    public var name: String
    public var bytes: Int64
    public var isDirectory: Bool
    public var isPackage: Bool
    public var id: URL { url }

    /// 普通文件夹才能点进去；包（.app 等）和符号链接不能。
    public var canDrillIn: Bool { isDirectory && !isPackage }

    public init(url: URL, name: String, bytes: Int64, isDirectory: Bool, isPackage: Bool) {
        self.url = url
        self.name = name
        self.bytes = bytes
        self.isDirectory = isDirectory
        self.isPackage = isPackage
    }
}

/// 环形图的一块。node 为 nil 表示"其他"。
public struct SpaceSlice: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var bytes: Int64
    public var node: SpaceNode?

    public init(id: String, name: String, bytes: Int64, node: SpaceNode?) {
        self.id = id
        self.name = name
        self.bytes = bytes
        self.node = node
    }
}

public enum SpaceLens {
    /// 整个磁盘时不量的地方：/dev 是设备，/home /net 是自动挂载（会卡住），/Volumes 是别的盘，
    /// /System/Volumes 是同一块盘的其他卷（数据卷已经通过 /Users、/Applications 这些算过了），
    /// /.nofollow /.resolve /.vol 是把整个文件系统再映射一遍的特殊入口（量了就把整块盘算两遍）。
    public static let diskRootSkips: Set<String> = ["/dev", "/home", "/net", "/Volumes", "/System/Volumes",
                                                     "/.nofollow", "/.resolve", "/.vol"]

    /// 地图的每一层都要跳过的路径：从 / 开始的地图（整个磁盘）每一层都用 diskRootSkips，
    /// 点进 /System 时 /System/Volumes 才不会被列出来、把数据卷再量一遍。测试家目录的地图什么都不跳过。
    public static func skips(mapRoot: URL) -> Set<String> {
        mapRoot.standardizedFileURL.path == "/" ? diskRootSkips : []
    }

    /// 环形图里"读不到的部分"那一块的 id。
    public static let hiddenSliceID = "hidden"

    /// 直接子项（包括隐藏项），各自递归测量（并发），按大小从大到小。skipping 里的路径不量。
    /// 测量不跨卷（见 DiskUsage），所以从 / 开始时系统卷和数据卷各算各的，不会重复。
    /// progress：每量完一个子项（最多每 progressInterval 一次）报告已经量完的（从大到小）和还在量的名字。
    public static func children(of url: URL, skipping: Set<String> = [], progressInterval: Duration = .milliseconds(250),
                                progress: (@Sendable (_ done: [SpaceNode], _ pending: [String]) async -> Void)? = nil)
        async -> (nodes: [SpaceNode], unreadable: [URL]) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let all = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys) else {
            return ([], [url])
        }
        // 路径都从传进来的 url 拼出来（contentsOfDirectory 可能把 /var 写成 /private/var），和 skipping 对得上
        let parent = url.standardizedFileURL.path
        func path(_ entry: URL) -> String { (parent == "/" ? "" : parent) + "/" + entry.lastPathComponent }
        let entries = all.filter { !skipping.contains(path($0)) }
        return await withTaskGroup(of: (SpaceNode, [URL]).self) { group in
            for entry in entries {
                group.addTask {
                    let v = try? entry.resourceValues(forKeys: Set(keys))
                    let isLink = v?.isSymbolicLink == true
                    let isDirectory = !isLink && v?.isDirectory == true
                    let size = DiskUsage.allocatedSize(of: URL(filePath: path(entry)), skipping: skipping)
                    let node = SpaceNode(url: entry, name: entry.lastPathComponent, bytes: size.bytes,
                                         isDirectory: isDirectory, isPackage: isDirectory && v?.isPackage == true)
                    return (node, size.unreadable)
                }
            }
            var nodes: [SpaceNode] = []
            var unreadable: [URL] = []
            var pending = Set(entries.map(\.lastPathComponent))
            let clock = ContinuousClock()
            var last = clock.now
            for await (node, skipped) in group {
                nodes.append(node)
                unreadable += skipped
                pending.remove(node.name)
                if let progress, clock.now - last >= progressInterval {
                    last = clock.now
                    await progress(nodes.sorted { $0.bytes > $1.bytes }, pending.sorted())
                }
            }
            nodes.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
            return (nodes, unreadable.sorted { $0.path < $1.path })
        }
    }

    /// 列表里显示的子项：0 字节的（空文件夹、清理后剩下的空壳）不列，列出来只是一排 0 KB。
    /// 读不到的子项也是 0 字节，它们在列表下面的"没有权限读"里单独说。
    public static func listed(_ nodes: [SpaceNode]) -> [SpaceNode] {
        nodes.filter { $0.bytes > 0 }
    }

    /// 最多 maxSlices 块；占比小于 minFraction 的和放不下的，合成一块"其他"。各块之和等于全部子项之和，
    /// 再加上 hidden（磁盘已用、但哪个文件夹都没算进去的部分）单独一块，放在最后。
    public static func slices(_ nodes: [SpaceNode], hidden: Int64 = 0, maxSlices: Int = 12,
                              minFraction: Double = 0.01) -> [SpaceSlice] {
        // 0 字节的（空文件、空文件夹、读不到的）不画：看不见，点到最末尾时还会落在它上面
        let sorted = nodes.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        let total = sorted.reduce(Int64(0)) { $0 + $1.bytes }
        let bigEnough = sorted.prefix { total == 0 || Double($0.bytes) / Double(total) >= minFraction }
        let keep = bigEnough.count == sorted.count && sorted.count <= maxSlices
            ? Array(sorted)
            : Array(bigEnough.prefix(max(maxSlices - 1, 0)))
        var result = keep.map { SpaceSlice(id: $0.url.path, name: $0.name, bytes: $0.bytes, node: $0) }
        if keep.count < sorted.count {
            let rest = sorted[keep.count...].reduce(Int64(0)) { $0 + $1.bytes }
            result.append(SpaceSlice(id: "其他", name: tr("其他"), bytes: rest, node: nil))
        }
        if hidden > 0 {
            result.append(SpaceSlice(id: hiddenSliceID, name: tr("系统保留、快照和读不到的"), bytes: hidden, node: nil))
        }
        return result
    }

    /// 环形图上点到的那一块：fraction 是从 12 点钟方向顺时针转过的比例（0..<1）。0 字节的块看不见，点不到。
    public static func slice(atFraction fraction: Double, in slices: [SpaceSlice]) -> SpaceSlice? {
        let total = slices.reduce(Int64(0)) { $0 + $1.bytes }
        guard total > 0 else { return nil }
        var running = 0.0
        for s in slices where s.bytes > 0 {
            running += Double(s.bytes) / Double(total)
            if fraction < running { return s }
        }
        return slices.last { $0.bytes > 0 }
    }

    /// 从 root 一层层点到 target 要经过的文件夹（不含 root）。target 不在 root 里面就是空的。
    public static func steps(from root: URL, to target: URL) -> [URL] {
        let r = root.standardizedFileURL.pathComponents
        let t = target.standardizedFileURL.pathComponents
        guard t.count > r.count, Array(t.prefix(r.count)) == r else { return [] }
        return (r.count..<t.count).map { URL(filePath: "/" + t[1...$0].joined(separator: "/"), directoryHint: .isDirectory) }
    }
}
