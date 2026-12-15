import Foundation

/// 测试用的临时"家目录"。deinit 时先恢复权限再整个删除。
final class TempHome: @unchecked Sendable {
    let root: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "DeepCleanTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        root = base.resolvingSymlinksInPath()
    }

    deinit {
        TempHome.makeWritable(root.path)
        try? FileManager.default.removeItem(at: root)
    }

    func url(_ rel: String) -> URL {
        root.appending(path: rel, directoryHint: .inferFromPath)
    }

    @discardableResult
    func file(_ rel: String, bytes: Int = 4096, modified: Date? = nil) throws -> URL {
        let u = url(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(count: bytes)
        if bytes > 0 {
            data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, bytes) }
        }
        try data.write(to: u)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: u.path)
        }
        return u
    }

    @discardableResult
    func dir(_ rel: String) throws -> URL {
        let u = url(rel)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @discardableResult
    func symlink(_ rel: String, to target: URL) throws -> URL {
        let u = url(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: u, withDestinationURL: target)
        return u
    }

    func chmod(_ rel: String, _ mode: Int16) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url(rel).path)
    }

    /// 递归把目录改回可读写，保证 deinit 能删干净（chmod 000 的子目录要先改权限才能列出内容）。
    private static func makeWritable(_ path: String) {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return }
        Darwin.chmod(path, 0o755)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
            makeWritable(path + "/" + name)
        }
    }
}

/// 一组 URL 的路径，便于在测试里比较（避免目录 URL 末尾斜杠带来的差异）。
func paths(_ urls: [URL]) -> [String] { urls.map(\.path) }
