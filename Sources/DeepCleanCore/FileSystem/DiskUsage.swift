import Foundation

public struct SizeResult: Equatable, Sendable {
    public var bytes: Int64
    public var unreadable: [URL]
    /// 走的时候看到了照片图库（名字以 .photoslibrary 结尾的文件夹，包括它自己）：装着图库的东西不能删。
    /// 扫描和清理反正要量大小，顺便看，不用为了找图库再走一遍。
    public var holdsPhotosLibrary: Bool

    public init(bytes: Int64, unreadable: [URL], holdsPhotosLibrary: Bool = false) {
        self.bytes = bytes
        self.unreadable = unreadable
        self.holdsPhotosLibrary = holdsPhotosLibrary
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
                    if info == FTS_D, !photosLibrary, let p = entry.pointee.fts_path {
                        photosLibrary = PhotosLibrary.isNamed(p, length: Int(entry.pointee.fts_pathlen))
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
        return SizeResult(bytes: total, unreadable: unreadable, holdsPhotosLibrary: photosLibrary)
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
