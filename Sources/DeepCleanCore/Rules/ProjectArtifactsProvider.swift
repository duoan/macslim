import Foundation

/// 代码项目里能重建的东西：依赖（node_modules、.venv）和编译产物（target、.build、DerivedData、各种 __pycache__）。
/// 只认带对应标记的（.venv 里有 pyvenv.cfg、target 旁边有 Cargo.toml……），按项目合成一项。
/// 很久没动的项目建议清；最近还在改的列出来但不勾。
public struct ProjectArtifactsProvider: ItemProvider {
    public let id = "projectArtifacts"
    let minimumBytes: Int64
    let isUbiquitous: @Sendable (URL) -> Bool

    /// isUbiquitous：这个文件夹在 iCloud 云盘里（"桌面与文稿"同步时 ~/Documents 就是），删了会从所有设备上删掉。
    public init(minimumBytes: Int64 = 10_000_000, isUbiquitous: @escaping @Sendable (URL) -> Bool = ProjectArtifactsProvider.inICloud) {
        self.minimumBytes = minimumBytes
        self.isUbiquitous = isUbiquitous
    }

    public static func inICloud(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
    }

    /// 放代码的地方（相对家目录）。
    static let roots = ["Projects", "Code", "code", "dev", "Developer", "Development", "src", "GitHub", "Repos", "repos",
                        "Workspace", "workspace", "www", "Documents/GitHub", "Documents/Projects", "Documents/Code"]
    /// 名字就够确定的。
    static let byName: Set<String> = [
        "node_modules", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox", ".nox", ".next", ".nuxt",
        ".turbo", ".parcel-cache", ".svelte-kit", ".angular", ".dart_tool", ".gradle", "DerivedData", ".cxx", ".expo",
    ]
    /// 要看标记才算：名字 → (旁边要有的文件之一, 里面要有的编译系统留下的东西之一；"xxx*" 表示前缀)。
    /// 两个都要有：同名的文件夹可能是用户自己建的（有的仓库把脚本放在 build/ 里提交）。
    static let byMarker: [String: (beside: [String], inside: [String])] = [
        "target": (["Cargo.toml", "pom.xml"],
                   ["CACHEDIR.TAG", ".rustc_info.json", "debug", "release", "classes", "maven-status", "maven-archiver"]),
        ".build": (["Package.swift"], ["workspace-state.json", "checkouts", "repositories", "debug", "release", "artifacts"]),
        "build": (["build.gradle", "build.gradle.kts", "CMakeLists.txt", "setup.py", "pyproject.toml"],
                  ["CMakeCache.txt", "CMakeFiles", "intermediates", "tmp", "classes", "generated", "kotlin", "libs",
                   "bdist.*", "lib.*", "temp.*"]),
        ".venv": ([], ["pyvenv.cfg"]), "venv": ([], ["pyvenv.cfg"]), "env": ([], ["pyvenv.cfg"]),
    ]
    /// 虚拟环境的标准结构：除了这些还有别的（用户自己的脚本），就不当成能删的。
    static let venvLayout: Set<String> = ["bin", "lib", "lib64", "include", "Include", "Lib", "Scripts", "share", "etc", "man",
                                          "pyvenv.cfg", ".gitignore", "CACHEDIR.TAG", ".lock", ".DS_Store"]
    static let idleDays = 30
    static let maxDepth = 6

    public static func isArtifact(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if byName.contains(name) { return FileSystem.isRealDirectory(url) }
        guard let markers = byMarker[name], FileSystem.isRealDirectory(url) else { return false }
        let parent = url.deletingLastPathComponent()
        guard markers.beside.isEmpty || markers.beside.contains(where: { FileSystem.lexists(parent.appending(path: $0)) }) else { return false }
        let inside = entries(of: url)
        guard markers.inside.contains(where: { marker in
            marker.hasSuffix("*") ? inside.contains { $0.hasPrefix(String(marker.dropLast())) } : inside.contains(marker)
        }) else { return false }
        if inside.contains("pyvenv.cfg") { return inside.allSatisfy { venvLayout.contains($0) } }
        return true
    }

    /// git 管着里面的文件（仓库把 build/ 或者 node_modules 提交了）：git 的索引里有 "<相对路径>/" 就算。
    /// 只是在索引文件里找这串字，宁可多认几个（不删）也不漏。
    static func isTracked(_ artifact: URL, within top: URL) -> Bool {
        var repo = artifact.deletingLastPathComponent()
        while repo.path.count >= top.path.count {
            let index = repo.appending(path: ".git/index", directoryHint: .notDirectory)
            if let data = try? Data(contentsOf: index, options: .mappedIfSafe) {
                let rel = String(artifact.path.dropFirst(repo.path.count + 1)) + "/"
                return data.range(of: Data(rel.utf8)) != nil
            }
            repo = repo.deletingLastPathComponent()
        }
        return false
    }

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        var seen = Set<String>()
        var items: [CleanItem] = []
        for wanted in Self.roots {
            // 用磁盘上真实的写法（不区分大小写的磁盘上 Code 和 code 是同一个）
            let parentPath = (wanted as NSString).deletingLastPathComponent
            let parent = parentPath.isEmpty ? env.home : env.home.appending(path: parentPath, directoryHint: .isDirectory)
            let last = (wanted as NSString).lastPathComponent
            guard let actual = Self.entries(of: parent).first(where: { $0 == last })
                    ?? Self.entries(of: parent).first(where: { $0.lowercased() == last.lowercased() }) else { continue }
            let root = parentPath.isEmpty ? actual : "\(parentPath)/\(actual)"
            let dir = env.home.appending(path: root, directoryHint: .isDirectory)
            guard FileSystem.isRealDirectory(dir), !isUbiquitous(dir), seen.insert(Self.identity(dir)).inserted else { continue }
            for project in LibraryCachesProvider.children(of: dir) where !project.hasPrefix(".") {
                let url = dir.appending(path: project, directoryHint: .isDirectory)
                guard FileSystem.isRealDirectory(url) else { continue }
                let found = Self.artifacts(in: url).filter { !Self.isTracked($0, within: url) }
                guard !found.isEmpty else { continue }
                let bytes = found.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: $1).bytes }
                guard bytes >= minimumBytes else { continue }
                let (safety, why) = Verdict.byRecentUse(
                    Self.lastWorkedOn(url), now: env.now, withinDays: Self.idleDays,
                    inUse: { tr("\(Verdict.ago($0))还在改这个项目；删了要重新装依赖、重新编译") },
                    idle: { $0.map { tr("已经 \($0) 天没动这个项目了。要用时重新装依赖、重新编译就回来了") }
                        ?? tr("要用时重新装依赖、重新编译就回来了") })
                items.append(CleanItem(ruleID: "project.\(root)/\(project)", title: tr("\(project) · 依赖和编译产物"),
                                       category: .developer, safety: safety, action: .trash, paths: found,
                                       consequence: why))
            }
        }
        return ProviderOutput(items: items, softPaths: [])
    }

    /// 往下找，找到就不再往里走；不进 .git 和别的隐藏文件夹，不跟随符号链接。
    static func artifacts(in project: URL) -> [URL] {
        var found: [URL] = []
        func walk(_ dir: URL, _ depth: Int) {
            guard depth < maxDepth else { return }
            for name in entries(of: dir) {
                let url = dir.appending(path: name, directoryHint: .isDirectory)
                if isArtifact(url) {
                    found.append(url)
                } else if !name.hasPrefix("."), FileSystem.isRealDirectory(url) {
                    walk(url, depth + 1)
                }
            }
        }
        walk(project, 0)
        return found.sorted { $0.path < $1.path }
    }

    /// 最后一次改这个项目：几层以内的文件（不算依赖和编译产物）和 git 的提交记录，取最新的。
    static func lastWorkedOn(_ project: URL) -> Date? {
        var newest: Date?
        func note(_ url: URL) {
            if let d = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               newest.map({ d > $0 }) ?? true { newest = d }
        }
        func walk(_ dir: URL, _ depth: Int) {
            note(dir)
            guard depth < 4 else { return }
            for name in entries(of: dir) {
                let url = dir.appending(path: name, directoryHint: .inferFromPath)
                if name == ".git" {
                    for f in ["index", "HEAD", "FETCH_HEAD", "logs/HEAD"] { note(url.appending(path: f)) }
                    continue
                }
                if isArtifact(url) { continue }
                if FileSystem.isRealDirectory(url) { walk(url, depth + 1) } else { note(url) }
            }
        }
        walk(project, 0)
        return newest
    }

    /// 文件夹里的所有名字，包括隐藏的（.venv、.build、.git）。
    static func entries(of dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0 != ".DS_Store" }
    }

    /// 不区分大小写的磁盘上 ~/Code 和 ~/code 是同一个文件夹。
    static func identity(_ url: URL) -> String {
        var s = stat()
        guard stat(url.path, &s) == 0 else { return url.path }
        return "\(s.st_dev):\(s.st_ino)"
    }
}
