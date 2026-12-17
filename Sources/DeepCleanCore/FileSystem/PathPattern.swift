import Foundation

/// 把 "~/Library/Application Support/Google/Chrome/*/Cache" 这样的模式展开成实际存在的路径。
/// `*`、`?`、`[...]` 按单个路径段用 fnmatch(FNM_PERIOD) 匹配，不匹配隐藏名字，也不穿过符号链接目录。
public enum PathPattern {
    public static func expand(_ pattern: String, home: URL) -> [URL] {
        var rest = pattern
        var current: [URL]
        if rest == "~" {
            return FileSystem.lexists(home) ? [home] : []
        } else if rest.hasPrefix("~/") {
            current = [home]
            rest.removeFirst(2)
        } else if rest.hasPrefix("/") {
            current = [URL(filePath: "/", directoryHint: .isDirectory)]
            rest.removeFirst()
        } else {
            current = [home]
        }

        for component in rest.split(separator: "/").map(String.init) {
            var next: [URL] = []
            for dir in current where FileSystem.isRealDirectory(dir) {
                if isWildcard(component) {
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
                    for name in names.sorted() where fnmatch(component, name, FNM_PERIOD) == 0 {
                        next.append(dir.appending(path: name, directoryHint: .inferFromPath))
                    }
                } else {
                    let u = dir.appending(path: component, directoryHint: .inferFromPath)
                    if FileSystem.lexists(u) { next.append(u) }
                }
            }
            current = next
        }
        return current.sorted { $0.path < $1.path }
    }

    static func isWildcard(_ component: String) -> Bool {
        component.contains("*") || component.contains("?") || component.contains("[")
    }
}

/// 不跟随符号链接的文件系统小工具。
public enum FileSystem {
    public static func lexists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    /// 能确定它不在了：没有这个文件（ENOENT），或者上面某一层不是文件夹（ENOTDIR）。
    /// 没有权限查（上一层不让进，EACCES）不算不在：lexists 这时也是 false，但东西可能还在。
    public static func isMissing(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) != 0 else { return false }
        return errno == ENOENT || errno == ENOTDIR
    }

    /// 文件的身份（设备号:inode，不跟随符号链接）。同一个卷里移动不会变，用来认出"还是当初那个文件"。
    public static func identity(_ url: URL) -> String? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return "\(st.st_dev):\(st.st_ino)"
    }

    /// 是目录，而且不是指向目录的符号链接。
    public static func isRealDirectory(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    /// 比较路径用的写法：按字面去掉 . 、.. 和末尾的 /，/var /tmp /etc 一律写成 /private/var /private/tmp /private/etc。
    /// 不用 standardizedFileURL：它只在路径存在时才去掉 /private，两条路径一条存在、一条不存在（或者写法不同）就对不上了。
    static func privateFormPath(_ url: URL) -> String {
        var c = url.absoluteURL.standardized.pathComponents
        if c.count >= 2, c[0] == "/", ["var", "tmp", "etc"].contains(c[1]) { c.insert("private", at: 1) }
        return c.count <= 1 ? "/" : "/" + c.dropFirst().joined(separator: "/")
    }
}
