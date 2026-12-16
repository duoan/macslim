import Foundation

/// 代码项目里能重建的东西：依赖（node_modules、.venv）和编译产物（target、.build、DerivedData、各种 __pycache__）。
/// 只认带对应标记的（.venv 里有 pyvenv.cfg、target 旁边有 Cargo.toml……），按项目合成一项。
/// 很久没动的项目建议清；最近还在改的列出来但不勾。
public struct ProjectArtifactsProvider: ItemProvider {
    public let id = "projectArtifacts"
    let minimumBytes: Int64

    public init(minimumBytes: Int64 = 10_000_000) {
        self.minimumBytes = minimumBytes
    }

    /// 放代码的地方（相对家目录）。
    static let roots = ["Projects", "Code", "code", "dev", "Developer", "Development", "src", "GitHub", "Repos", "repos",
                        "Workspace", "workspace", "www", "Documents/GitHub", "Documents/Projects", "Documents/Code"]
    /// 名字就够确定的。
    static let byName: Set<String> = [
        "node_modules", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox", ".nox", ".next", ".nuxt",
        ".turbo", ".parcel-cache", ".svelte-kit", ".angular", ".dart_tool", ".gradle", "DerivedData", ".cxx", ".expo",
    ]
    /// 要看旁边的标记才算：名字 → 旁边（或里面）要有的文件之一。
    static let byMarker: [String: [String]] = [
        "target": ["../Cargo.toml", "../pom.xml"],
        ".build": ["../Package.swift"],
        "build": ["../build.gradle", "../build.gradle.kts", "../CMakeLists.txt", "../setup.py", "../pyproject.toml"],
        ".venv": ["pyvenv.cfg"], "venv": ["pyvenv.cfg"], "env": ["pyvenv.cfg"],
    ]
    static let idleDays = 30
    static let maxDepth = 6

    public static func isArtifact(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if byName.contains(name) { return FileSystem.isRealDirectory(url) }
        guard let markers = byMarker[name], FileSystem.isRealDirectory(url) else { return false }
        return markers.contains { FileSystem.lexists(url.appending(path: $0).standardizedFileURL) }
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
            guard FileSystem.isRealDirectory(dir), seen.insert(Self.identity(dir)).inserted else { continue }
            for project in LibraryCachesProvider.children(of: dir) where !project.hasPrefix(".") {
                let url = dir.appending(path: project, directoryHint: .isDirectory)
                guard FileSystem.isRealDirectory(url) else { continue }
                let found = Self.artifacts(in: url)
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
                if byName.contains(name) || byMarker[name] != nil { continue }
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
