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
    /// 项目文件夹的标记：产物旁边有其中一个，它所在的就是代码项目。
    static let projectMarkers: Set<String> = Set(byMarker.values.flatMap(\.beside)).union([
        "package.json", "Cargo.toml", "Package.swift", "go.mod", "Gemfile", "composer.json", "pubspec.yaml",
        "requirements.txt", "Pipfile", "setup.cfg", "settings.gradle", "settings.gradle.kts", "deno.json", ".git",
    ])

    /// 产物旁边（同一个文件夹里）有项目的标记文件。
    static func hasProjectMarker(beside artifact: URL) -> Bool {
        let parent = artifact.deletingLastPathComponent()
        return projectMarkers.contains { FileSystem.lexists(parent.appending(path: $0)) }
    }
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

    /// 去掉 git 管着里面文件的（仓库把 build/ 或者 node_modules 提交了）。仓库是往上最近的有 .git 的文件夹，
    /// 一直找到家目录为止（家目录自己不算：有人用 git 管 dotfiles）——整个 ~/Projects 是一个仓库时，项目文件夹里没有 .git。
    /// 从产物自己找起：它自己有 .git（本身就是一个仓库），里面就有提交记录，不能删。
    /// 每个仓库的索引只读一遍。索引读不了、看不懂就当被管着：宁可不删。
    static func untracked(_ artifacts: [URL], home: URL) -> [URL] {
        var result: [URL] = []
        var repos: [String: (root: String, gitDir: GitIndex.GitDir, artifacts: [URL])] = [:]
        for artifact in artifacts {
            guard let (root, gitDir) = repository(containing: artifact, below: home) else {
                result.append(artifact)
                continue
            }
            if root == FileSystem.privateFormPath(artifact) { continue }
            repos[root, default: (root, gitDir, [])].artifacts.append(artifact)
        }
        for repo in repos.values {
            // 仓库和产物用同一种写法算相对路径（家目录写成 /private/var/… 还是 /var/… 都一样）
            func rel(_ url: URL) -> String { String(FileSystem.privateFormPath(url).dropFirst(repo.root.count + 1)) }
            let tracked = GitIndex.trackedFolders(repo.artifacts.map(rel), gitDir: repo.gitDir)
            result += repo.artifacts.filter { !tracked.contains(rel($0)) }
        }
        return result.sorted { $0.path < $1.path }
    }

    /// 从 dir（含它自己）往上最近的 git 仓库：有 .git 的文件夹（写成 FileSystem.privateFormPath 的样子）和它的 git 目录。
    /// 只找家目录里面的、不含家目录自己。
    static func repository(containing dir: URL, below home: URL) -> (root: String, gitDir: GitIndex.GitDir)? {
        let top = FileSystem.privateFormPath(home)
        var repo = FileSystem.privateFormPath(dir)
        while repo.hasPrefix(top + "/") {
            if let gitDir = GitIndex.gitDir(of: URL(filePath: repo, directoryHint: .isDirectory)) { return (repo, gitDir) }
            repo = (repo as NSString).deletingLastPathComponent
        }
        return nil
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
            let projects = LibraryCachesProvider.children(of: dir).filter { !$0.hasPrefix(".") }
                .map { (name: $0, url: dir.appending(path: $0, directoryHint: .isDirectory)) }
                .filter { FileSystem.isRealDirectory($0.url) }
                .map { (name: $0.name, url: $0.url, artifacts: Self.artifacts(in: $0.url)) }
            // 所有项目一起查 git：整个文件夹是一个大仓库时，它的索引只读一遍
            let kept = Set(Self.untracked(projects.flatMap(\.artifacts), home: env.home).map(\.path))
            for (project, url, artifacts) in projects {
                let found = artifacts.filter { kept.contains($0.path) }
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
    /// 只看文件，不看文件夹自己的修改时间：把 node_modules 移到废纸篓再放回来，项目文件夹的修改时间也会变。
    static func lastWorkedOn(_ project: URL) -> Date? {
        var newest: Date?
        func note(_ url: URL) {
            if let d = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               newest.map({ d > $0 }) ?? true { newest = d }
        }
        func walk(_ dir: URL, _ depth: Int) {
            guard depth < 4 else { return }
            for name in entries(of: dir) {
                let url = dir.appending(path: name, directoryHint: .inferFromPath)
                if name == ".git" {
                    // git worktree、子模块的 .git 是个文件，记录在它指向的 git 目录里
                    if case .at(let gitDir)? = GitIndex.gitDir(of: dir) {
                        for f in ["index", "HEAD", "FETCH_HEAD", "logs/HEAD"] { note(gitDir.appending(path: f)) }
                    }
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
