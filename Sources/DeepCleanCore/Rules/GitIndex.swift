import Foundation

/// git 仓库的索引（.git/index）里记着哪些文件。自己读文件，不调用 git：没装命令行工具时 /usr/bin/git 会弹窗让人装 Xcode。
/// 格式见 git 的 Documentation/gitformat-index.txt（版本 2、3、4）。
enum GitIndex {
    /// 仓库的 git 目录。unknown：有 .git，但看不懂它指向哪里。
    enum GitDir: Equatable {
        case at(URL)
        case unknown
    }

    /// dir/.git：没有就是 nil；是文件夹就是 git 目录；是文件（git worktree、子模块）时 git 目录写在里面，
    /// 一行 "gitdir: <路径>"，相对路径从 dir 算起。worktree 自己的索引就在那个目录里。
    static func gitDir(of dir: URL) -> GitDir? {
        let dotGit = dir.appending(path: ".git", directoryHint: .notDirectory)
        guard FileSystem.lexists(dotGit) else { return nil }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return .at(dotGit)
        }
        guard let text = try? String(contentsOf: dotGit, encoding: .utf8), text.hasPrefix("gitdir: ") else { return .unknown }
        let path = String(text.dropFirst("gitdir: ".count)).trimmingCharacters(in: .newlines)
        guard !path.isEmpty else { return .unknown }
        return .at(path.hasPrefix("/") ? URL(filePath: path, directoryHint: .isDirectory)
                                       : dir.appending(path: path, directoryHint: .isDirectory).standardizedFileURL)
    }

    /// folders（相对仓库根目录的文件夹）里哪些有 git 管着的文件。索引只读一遍。
    /// 读不了、看不懂（坏了、不认识的版本、拆分索引）就当全都有：宁可不删。
    /// 每个路径只查它自己的几层上级文件夹（查表），不和每个文件夹逐个比：大仓库（十几万个文件、几百个 node_modules）也快。
    static func trackedFolders(_ folders: [String], gitDir: GitDir) -> Set<String> {
        let all = Set(folders)
        guard case .at(let dir) = gitDir,
              let data = try? Data(contentsOf: dir.appending(path: "index", directoryHint: .notDirectory), options: .mappedIfSafe)
        else { return all }
        // "a/b/" → 叫这个名字的文件夹（不分大小写时几种写法可能是同一个）
        var byKey: [ArraySlice<UInt8>: [String]] = [:]
        // "a/"、"a/b/" → 在它里面（或就是它）的文件夹：稀疏索引把整个文件夹记成一项（"a/"）时用
        var byAncestor: [ArraySlice<UInt8>: [String]] = [:]
        for folder in all {
            let key = comparable(folder + "/")
            byKey[key[...], default: []].append(folder)
            for (i, byte) in key.enumerated() where byte == UInt8(ascii: "/") {
                byAncestor[key[...i], default: []].append(folder)
            }
        }
        var found = Set<String>()
        let readable = forEachPath(in: data) { path in
            let key = comparable(path)
            // 文件在这个文件夹里：它的某一层上级就是这个文件夹
            for (i, byte) in key.enumerated() where byte == UInt8(ascii: "/") {
                if let folders = byKey[key[...i]] { found.formUnion(folders) }
            }
            // 稀疏索引里记成一整个的文件夹（"dir/"）：这个文件夹在它里面
            if key.last == UInt8(ascii: "/"), let folders = byAncestor[key[...]] { found.formUnion(folders) }
            return found.count < all.count
        }
        return readable ? found : all
    }

    /// 比较用的写法：NFC（Foundation 给的文件名是 NFD，git 在 macOS 上记的是 NFC）、不分大小写（macOS 的磁盘默认不分）。
    static func comparable(_ s: String) -> [UInt8] {
        Array(s.precomposedStringWithCanonicalMapping.lowercased().utf8)
    }

    static func comparable(_ bytes: [UInt8]) -> [UInt8] {
        // 绝大多数路径是 ASCII：直接改小写，不用转成字符串
        guard bytes.allSatisfy({ $0 < 0x80 }) else { return comparable(String(decoding: bytes, as: UTF8.self)) }
        return bytes.map { (0x41...0x5A).contains($0) ? $0 | 0x20 : $0 }
    }

    /// 索引里的每个路径（原样的字节，相对仓库根目录）。body 返回 false 就停下。看不懂的索引返回 false。
    static func forEachPath(in data: Data, _ body: ([UInt8]) -> Bool) -> Bool {
        data.withUnsafeBytes { p in
            // 对象名是 20 字节（SHA-1）或 32 字节（SHA-256 的仓库）：先把整个结构检查一遍，对得上的才用
            guard let hashSize = [20, 32].first(where: { parse(p, hashSize: $0) { _ in true } }) else { return false }
            return parse(p, hashSize: hashSize, body)
        }
    }

    /// 按 hashSize 字节的对象名读一遍。结构对不上（读到一半断了、名字长度不符、补齐的不是 NUL、
    /// 扩展接不上最后的校验和）返回 false。
    private static func parse(_ p: UnsafeRawBufferPointer, hashSize: Int, _ body: ([UInt8]) -> Bool) -> Bool {
        let end = p.count - hashSize  // 最后是整个文件的校验和
        guard end >= 12, let base = p.baseAddress, p.prefix(4).elementsEqual("DIRC".utf8) else { return false }
        func u32(_ at: Int) -> Int { Int(UInt32(bigEndian: p.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
        func u16(_ at: Int) -> Int { Int(UInt16(bigEndian: p.loadUnaligned(fromByteOffset: at, as: UInt16.self))) }
        let version = u32(4)
        guard (2...4).contains(version) else { return false }
        var at = 12
        var path: [UInt8] = []
        for _ in 0..<u32(8) {
            // 40 字节的文件信息（时间、设备、inode、权限、大小……），对象名，2 字节标志（低 12 位是名字长度）
            let flagsAt = at + 40 + hashSize
            guard flagsAt + 2 <= end else { return false }
            let flags = u16(flagsAt)
            let extended = flags & 0x4000 != 0  // 后面多 2 字节标志，版本 3 起才有
            guard !extended || version >= 3 else { return false }
            var name = flagsAt + 2 + (extended ? 2 : 0)
            if version == 4 {
                // 上一个路径去掉末尾 strip 个字节，再接上这里以 NUL 结尾的一段
                guard let (strip, next) = varint(p, name, end), strip <= path.count else { return false }
                path.removeLast(strip)
                name = next
            } else {
                path.removeAll(keepingCapacity: true)
            }
            guard name < end, let nul = memchr(base + name, 0, end - name) else { return false }
            let nulAt = base.distance(to: UnsafeRawPointer(nul))
            path.append(contentsOf: UnsafeRawBufferPointer(rebasing: p[name..<nulAt]))
            let length = flags & 0xFFF
            guard length == 0xFFF ? path.count >= 0xFFF : path.count == length else { return false }
            if version == 4 {
                at = nulAt + 1
            } else {
                // 版本 2、3：用 1 到 8 个 NUL 补到 8 的倍数
                let next = at + ((name - at + path.count + 8) & ~7)
                guard next <= end, p[nulAt..<next].allSatisfy({ $0 == 0 }) else { return false }
                at = next
            }
            if !body(path) { return true }
        }
        // 扩展：4 字节签名、4 字节长度、内容，一个接一个，正好接到最后的校验和
        while at < end {
            guard at + 8 <= end else { return false }
            // 拆分索引（core.splitIndex）：大部分路径在另一个文件里，只读这一个会漏
            if p[at..<at + 4].elementsEqual("link".utf8) { return false }
            at += 8 + u32(at + 4)
        }
        return at == end
    }

    /// git 的变长整数（varint.c）：每字节 7 位，最高位是 1 表示后面还有；每多一个字节先加 1 再左移 7 位。
    private static func varint(_ p: UnsafeRawBufferPointer, _ start: Int, _ end: Int) -> (Int, Int)? {
        guard start < end else { return nil }
        var at = start + 1
        var byte = p[start]
        var value = Int(byte & 127)
        while byte & 128 != 0 {
            guard at < end, value < 1 << 48 else { return nil }
            byte = p[at]
            at += 1
            value = ((value + 1) << 7) | Int(byte & 127)
        }
        return (value, at)
    }
}
