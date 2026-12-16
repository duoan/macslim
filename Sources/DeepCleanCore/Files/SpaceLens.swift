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
    /// 直接子项（包括隐藏项），各自递归测量（并发），按大小从大到小。
    public static func children(of url: URL) async -> (nodes: [SpaceNode], unreadable: [URL]) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys) else {
            return ([], [url])
        }
        return await withTaskGroup(of: (SpaceNode, [URL]).self) { group in
            for entry in entries {
                group.addTask {
                    let v = try? entry.resourceValues(forKeys: Set(keys))
                    let isLink = v?.isSymbolicLink == true
                    let isDirectory = !isLink && v?.isDirectory == true
                    let size = DiskUsage.allocatedSize(of: entry)
                    let node = SpaceNode(url: entry, name: entry.lastPathComponent, bytes: size.bytes,
                                         isDirectory: isDirectory, isPackage: isDirectory && v?.isPackage == true)
                    return (node, size.unreadable)
                }
            }
            var nodes: [SpaceNode] = []
            var unreadable: [URL] = []
            for await (node, skipped) in group {
                nodes.append(node)
                unreadable += skipped
            }
            nodes.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
            return (nodes, unreadable.sorted { $0.path < $1.path })
        }
    }

    /// 最多 maxSlices 块；占比小于 minFraction 的和放不下的，合成最后一块"其他"。各块之和等于全部子项之和。
    public static func slices(_ nodes: [SpaceNode], maxSlices: Int = 12, minFraction: Double = 0.01) -> [SpaceSlice] {
        let sorted = nodes.sorted { $0.bytes > $1.bytes }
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
        return result
    }
}
