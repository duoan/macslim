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
        let path = url.path
        var st = stat()
        guard lstat(path, &st) == 0 else { return SizeResult(bytes: 0, unreadable: []) }
        guard (st.st_mode & S_IFMT) == S_IFDIR else {
            return SizeResult(bytes: Int64(st.st_blocks) * 512, unreadable: [])
        }

        var total: Int64 = 0
        var unreadable: [URL] = []
        var seenHardLinks = Set<HardLinkKey>()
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
                    unreadable.append(URL(filePath: String(cString: entry.pointee.fts_path)))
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

    /// root 里除了 unreadable（读不到的文件夹，和通往它们的那几层文件夹）以外的东西：几个互不重叠、整个都读得到的子路径。
    /// unreadable 是量 root 时拿到的（路径从 root 拼出来）。root 自己读不到就什么都没有；拆出来超过 limit 块也当什么都没有。
    public static func readablePieces(of root: URL, avoiding unreadable: [URL], limit: Int = 500) -> [URL] {
        let blocked = unreadable.map(\.path)
        var pieces: [URL] = []
        func split(_ dir: URL) -> Bool {
            let path = dir.path
            guard !blocked.contains(path),
                  let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
            for name in names.sorted() {
                let child = dir.appending(path: name, directoryHint: .inferFromPath)
                let childPath = child.path
                if blocked.contains(childPath) { continue }
                if blocked.contains(where: { $0.hasPrefix(childPath + "/") }) {
                    guard split(child) else { return false }
                } else {
                    pieces.append(child)
                }
                guard pieces.count <= limit else { return false }
            }
            return true
        }
        return split(root) ? pieces : []
    }

    private struct HardLinkKey: Hashable {
        let dev: dev_t
        let ino: ino_t
    }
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
