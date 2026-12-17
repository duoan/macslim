import Foundation

public struct SizeResult: Equatable, Sendable {
    public var bytes: Int64
    public var unreadable: [URL]
    /// 走的时候看到了照片图库（名字以 .photoslibrary 结尾的文件夹，包括它自己）：装着图库的东西不能删。
    /// 扫描和清理反正要量大小，顺便看，不用为了找图库再走一遍。
    public var holdsPhotosLibrary: Bool
    /// 走的时候看到了应用（.app 文件夹，里面有 Contents/Info.plist；包括它自己）：装着的应用不是残留，不能替用户勾。
    public var holdsApp: Bool

    public init(bytes: Int64, unreadable: [URL], holdsPhotosLibrary: Bool = false, holdsApp: Bool = false) {
        self.bytes = bytes
        self.unreadable = unreadable
        self.holdsPhotosLibrary = holdsPhotosLibrary
        self.holdsApp = holdsApp
    }
}

/// 计算实际分配的大小（磁盘块），不是逻辑长度。不跟随符号链接，不跨卷，硬链接只算一次。
/// skipping 里的路径在任何一层都跳过：macOS 上 / 和 /System/Volumes/Data 报的设备号一样，"不跨卷"拦不住。
public enum DiskUsage {
    public static func allocatedSize(of url: URL, skipping: Set<String> = []) -> SizeResult {
        var seenHardLinks = HardLinks()
        return allocatedSize(of: url, skipping: skipping, hardLinks: &seenHardLinks)
    }

    /// 量好几个路径、加起来当一个总数时（一项拆成的几块）：hardLinks 在几次之间共用，一个文件硬链接进两块也只算一次。
    /// 量到的硬链接记进 hardLinks。
    static func allocatedSize(of url: URL, skipping: Set<String> = [], hardLinks seenHardLinks: inout HardLinks) -> SizeResult {
        let path = url.path
        var st = stat()
        guard lstat(path, &st) == 0 else { return SizeResult(bytes: 0, unreadable: []) }
        guard (st.st_mode & S_IFMT) == S_IFDIR else {
            if st.st_nlink > 1, !seenHardLinks.insert(HardLinkKey(dev: st.st_dev, ino: st.st_ino)).inserted {
                return SizeResult(bytes: 0, unreadable: [])
            }
            return SizeResult(bytes: Int64(st.st_blocks) * 512, unreadable: [])
        }

        var total: Int64 = 0
        var unreadable: [URL] = []
        var reported = Set<String>()
        var photosLibrary = false
        var app = false

        path.withCString { cPath in
            var roots: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: cPath), nil]
            guard let fts = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
                unreadable.append(url)
                return
            }
            defer { fts_close(fts) }
            while let entry = fts_read(fts) {
                let info = Int32(entry.pointee.fts_info)
                switch info {
                case FTS_DNR, FTS_ERR, FTS_NS:
                    var bad = String(cString: entry.pointee.fts_path)
                    // r-- 的文件夹（能读名字、不能进去）：里面每个东西都 stat 不了（没有权限）。报这个文件夹一次，
                    // 不是里面的东西各报一次
                    if info == FTS_NS, entry.pointee.fts_errno == EACCES, entry.pointee.fts_level > 0 {
                        bad = (bad as NSString).deletingLastPathComponent
                    }
                    if reported.insert(bad).inserted { unreadable.append(URL(filePath: bad)) }
                case FTS_DP:
                    continue
                case FTS_D where !skipping.isEmpty && skipping.contains(String(cString: entry.pointee.fts_path)):
                    fts_set(fts, entry, FTS_SKIP)
                default:
                    if info == FTS_D, let p = entry.pointee.fts_path {
                        let length = Int(entry.pointee.fts_pathlen)
                        if !photosLibrary { photosLibrary = PhotosLibrary.isNamed(p, length: length) }
                        if !app { app = AppBundle.isBundle(p, length: length) }
                    }
                    guard let sp = entry.pointee.fts_statp else { continue }
                    let s = sp.pointee
                    if s.st_nlink > 1, (s.st_mode & S_IFMT) != S_IFDIR {
                        guard seenHardLinks.insert(HardLinkKey(dev: s.st_dev, ino: s.st_ino)).inserted else { continue }
                    }
                    total += Int64(s.st_blocks) * 512
                }
            }
        }
        return SizeResult(bytes: total, unreadable: unreadable, holdsPhotosLibrary: photosLibrary, holdsApp: app)
    }

    /// readableSplit 的结果。
    public struct ReadableSplit: Equatable, Sendable {
        /// 几个互不重叠、整个都读得到的子路径。
        public var pieces: [URL]
        /// 读得到的部分拆出来太多块、整个没列的文件夹（要报出来，不能悄悄不见）。
        public var tooMany: [URL]
    }

    /// root 里除了 unreadable（读不到的文件夹，和通往它们的那几层文件夹）以外的东西。见 readableSplit。
    public static func readablePieces(of root: URL, avoiding unreadable: [URL], limit: Int = pieceLimit) -> [URL] {
        readableSplit(of: root, avoiding: unreadable, limit: limit).pieces
    }

    /// 一项最多拆成几块：每块都要单独量、单独移到废纸篓、单独记一条清理记录。
    public static let pieceLimit = 2_000

    /// root 里除了 unreadable（读不到的文件夹，和通往它们的那几层文件夹）以外的东西：几个互不重叠、整个都读得到的子路径。
    /// unreadable 是量 root 时拿到的（路径从 root 拼出来）。root 自己读不到就什么都没有。
    /// 列不出内容的文件夹（r--：能读名字、不能进去）整个当成读不到的一块，它旁边的照样列。
    /// 拆出来超过 limit 块时在最近的一层合起来：拆得最碎的子文件夹整个不列（放进 tooMany），直到不超过 limit；
    /// 一层自己直接的东西就超过 limit，这一层整个不列。
    /// 读不到的路径和通往它们的文件夹先放进集合里，每个目录项只查一次：几千个读不到的兄弟文件夹也很快。
    public static func readableSplit(of root: URL, avoiding unreadable: [URL], limit: Int = pieceLimit) -> ReadableSplit {
        let rootPath = root.path
        let blocked = Set(unreadable.map(\.path))
        var onTheWay = Set<String>()
        for path in blocked where path.hasPrefix(rootPath + "/") {
            var parent = (path as NSString).deletingLastPathComponent
            // 碰到已经记下的就停：它上面的几层那时候都记过了
            while parent.count > rootPath.count, onTheWay.insert(parent).inserted {
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        func split(_ dir: URL) -> ReadableSplit? {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
            // 按名字排好；拆开的子文件夹带着它自己的结果
            var entries: [(url: URL, split: ReadableSplit?)] = []
            var direct = 0
            for name in names.sorted() {
                let child = dir.appending(path: name, directoryHint: .inferFromPath)
                let path = child.path
                if blocked.contains(path) { continue }
                if onTheWay.contains(path) {
                    guard let inner = split(child) else { continue }
                    entries.append((child, inner))
                } else {
                    entries.append((child, nil))
                    direct += 1
                }
            }
            guard direct <= limit else { return ReadableSplit(pieces: [], tooMany: [dir]) }
            var total = entries.reduce(0) { $0 + ($1.split?.pieces.count ?? 1) }
            if total > limit {
                let finest = entries.indices.filter { entries[$0].split != nil }
                    .sorted { entries[$0].split!.pieces.count > entries[$1].split!.pieces.count }
                for i in finest where total > limit {
                    total -= entries[i].split!.pieces.count
                    entries[i].split = ReadableSplit(pieces: [], tooMany: [entries[i].url])
                }
            }
            return ReadableSplit(pieces: entries.flatMap { $0.split?.pieces ?? [$0.url] },
                                 tooMany: entries.flatMap { $0.split?.tooMany ?? [] })
        }
        guard !blocked.contains(rootPath) else { return ReadableSplit(pieces: [], tooMany: []) }
        return split(root) ?? ReadableSplit(pieces: [], tooMany: [])
    }

    /// 里面有占空间的东西（不是文件夹的、占了磁盘块的；找到一个就停）。空文件夹、只装着空文件夹的文件夹是 false。
    /// 查不了（上一层读不到）、里面有读不到的文件夹：看不见，当成有。
    public static func holdsBytes(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return !FileSystem.isMissing(url) }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return st.st_blocks > 0 }
        var found = false
        url.path.withCString { cPath in
            var roots: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: cPath), nil]
            guard let fts = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
                found = true
                return
            }
            defer { fts_close(fts) }
            while let entry = fts_read(fts) {
                switch Int32(entry.pointee.fts_info) {
                case FTS_DNR, FTS_ERR, FTS_NS:
                    found = true
                    return
                case FTS_D, FTS_DP, FTS_DC:
                    continue
                default:
                    if let sp = entry.pointee.fts_statp, sp.pointee.st_blocks > 0 {
                        found = true
                        return
                    }
                }
            }
        }
        return found
    }

    struct HardLinkKey: Hashable {
        let dev: dev_t
        let ino: ino_t
    }
    typealias HardLinks = Set<HardLinkKey>
}

/// 照片图库：名字以 .photoslibrary 结尾（不区分大小写）的文件夹。
enum PhotosLibrary {
    static let suffix = ".photoslibrary"

    static func isNamed(_ name: String) -> Bool {
        name.lowercased().hasSuffix(suffix)
    }

    /// fts 给的 C 路径（不用转成 String，走几十万个文件时省时间）。
    static func isNamed(_ path: UnsafePointer<CChar>, length: Int) -> Bool {
        let n = suffix.utf8.count
        return length >= n && strncasecmp(path + (length - n), suffix, n) == 0
    }
}

/// 应用：名字以 .app 结尾、里面有 Contents/Info.plist 的文件夹（叫 com.foo.App 的资料文件夹不算）。
enum AppBundle {
    static func isBundle(_ path: UnsafePointer<CChar>, length: Int) -> Bool {
        guard length >= 4, strncasecmp(path + (length - 4), ".app", 4) == 0 else { return false }
        var st = stat()
        return lstat(String(cString: path) + "/Contents/Info.plist", &st) == 0
    }
}
