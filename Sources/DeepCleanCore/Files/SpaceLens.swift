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

/// 一层里没有可画、可列的东西时，为什么没有。
public enum SpaceEmptyState: Equatable, Sendable {
    /// 文件夹本身已经不在了（在别处删掉、移走了）。
    case gone
    /// 没有权限读。
    case unreadable
    /// 真的什么都没有。
    case empty
    /// 有东西，但都不占空间（空文件、空文件夹、符号链接），列表里不列。
    case nothingTakesSpace
}

/// 地图上方面包屑里各层怎么摆。数字是层：0 是根，i 是点进去的第 i 层，最后一个是当前这一层。
/// leading 和 trailing 直接显示，hidden 收进它们中间的"…"菜单（空的就没有菜单）。
public struct SpaceBreadcrumb: Equatable, Sendable {
    public var leading: [Int]
    public var hidden: [Int]
    public var trailing: [Int]

    public init(leading: [Int], hidden: [Int], trailing: [Int]) {
        self.leading = leading
        self.hidden = hidden
        self.trailing = trailing
    }
}

public enum SpaceLens {
    /// 当前在第 depth 层（0 是根）。collapsed（一行放不下）时只留根、上一层和当前这一层，
    /// 中间几层收进菜单；没有中间层可收时和不收一样。
    public static func breadcrumb(depth: Int, collapsed: Bool) -> SpaceBreadcrumb {
        let all = Array(0...max(depth, 0))
        guard collapsed, depth >= 3 else { return SpaceBreadcrumb(leading: all, hidden: [], trailing: []) }
        return SpaceBreadcrumb(leading: [0], hidden: Array(1..<depth - 1), trailing: [depth - 1, depth])
    }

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
    /// 列不出内容时分两种：文件夹已经不在了（gone，在别处删了），和没有权限读（unreadable 里是它自己）。
    /// progress：每量完一个子项（最多每 progressInterval 一次）报告已经量完的（从大到小）和还在量的名字。
    public static func children(of url: URL, skipping: Set<String> = [], progressInterval: Duration = .milliseconds(250),
                                progress: (@Sendable (_ done: [SpaceNode], _ pending: [String]) async -> Void)? = nil)
        async -> (nodes: [SpaceNode], unreadable: [URL], gone: Bool) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let all = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys) else {
            return isGone(url) ? ([], [], true) : ([], [url], false)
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
            return (nodes, unreadable.sorted { $0.path < $1.path }, false)
        }
    }

    /// 列表里显示的子项：0 字节的（空文件夹、清理后剩下的空壳、符号链接）不列，列出来只是一排 0 KB。
    /// 读不到的子项也是 0 字节，它们在列表下面的"没有权限读"里单独说。
    /// 一项都不列的文件夹不一定是空的，见 emptyState。
    public static func listed(_ nodes: [SpaceNode]) -> [SpaceNode] {
        nodes.filter { $0.bytes > 0 }
    }

    /// 文件夹不在了，或者原地换成了文件。没有权限查（上一层不让进）不算不在。
    /// 这个文件夹已经不在了（不是读不到）。
    public static func isGone(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return errno == ENOENT || errno == ENOTDIR }
        return (st.st_mode & S_IFMT) != S_IFDIR
    }

    /// 这一层量完了却没有东西可画、可列时，界面上怎么说（nil 表示有东西）。
    /// 有子项、只是都是 0 字节（列表里不列）时不能说"是空的"。
    public static func emptyState(nodes: [SpaceNode], unreadable: [URL], gone: Bool,
                                  hidden: Int64 = 0) -> SpaceEmptyState? {
        if gone { return .gone }
        guard listed(nodes).isEmpty, hidden == 0 else { return nil }
        if !unreadable.isEmpty { return .unreadable }
        return nodes.isEmpty ? .empty : .nothingTakesSpace
    }

    /// 点进去的路径里还在的那一段：某一层在别处删掉了，就退回到它上面还在的那一层。
    public static func existing(_ stack: [URL]) -> [URL] {
        Array(stack.prefix { FileSystem.isRealDirectory($0) })
    }

    /// 比较地图里的路径用：去掉 . 和 ..、末尾的 /，/var /tmp /etc 一律写成 /private/var /private/tmp /private/etc
    /// （列文件夹拿到的就是这种写法，/private 那一项也就包含它们）。
    /// 不分大小写（APFS 默认不分：规则里写的 Homebrew 和列出来的 homebrew 是同一个文件夹）；
    /// é 合成不合成都一样（Swift 的字符串比较本来就按 Unicode 等价比）。
    /// 不用 standardizedFileURL：它只在路径还在的时候去掉 /private，删掉了的路径就和它上一层对不上了。
    private static func components(_ url: URL) -> [String] {
        var c = url.standardized.pathComponents.map { $0.lowercased() }
        if c.count >= 2, c[0] == "/", ["var", "tmp", "etc"].contains(c[1]) { c.insert("private", at: 1) }
        return c
    }

    /// 同一个位置（不管还在不在）。
    public static func samePath(_ a: URL, _ b: URL) -> Bool { components(a) == components(b) }

    /// a 在 b 里面（不含 b 自己），不管 a 还在不在。
    public static func isInside(_ a: URL, _ b: URL) -> Bool {
        let x = components(a)
        let y = components(b)
        return x.count > y.count && Array(x.prefix(y.count)) == y
    }

    /// 上一层的列表里，路过 changed（是它自己或包含它）的那一项加上 delta（不小于 0），再按大小重新排序。
    /// removing：changed 就是这一层的一项、在别处删掉了，直接去掉它。不相干的列表原样返回。
    public static func adjusting(_ nodes: [SpaceNode], for changed: URL, by delta: Int64, removing: Bool = false) -> [SpaceNode] {
        // 只有文件夹能包含它：整个磁盘那一层的 /var 是指向 /private/var 的链接，路径写法一样，但不能算在它上面
        guard let i = nodes.firstIndex(where: { samePath($0.url, changed) || ($0.isDirectory && isInside(changed, $0.url)) })
        else { return nodes }
        var result = nodes
        if removing, samePath(result[i].url, changed) {
            result.remove(at: i)
        } else {
            result[i].bytes = max(0, result[i].bytes + delta)
        }
        result.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
        return result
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
