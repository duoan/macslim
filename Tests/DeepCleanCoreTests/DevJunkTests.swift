import Foundation
import Testing
@testable import DeepCleanCore

private let day: TimeInterval = 86_400

/// 把文件夹和里面所有东西的修改时间改到 date。
private func backdate(_ url: URL, to date: Date) throws {
    let fm = FileManager.default
    if let e = fm.enumerator(at: url, includingPropertiesForKeys: nil) {
        for case let child as URL in e { try? fm.setAttributes([.modificationDate: date], ofItemAtPath: child.path) }
    }
    try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
}

/// 按 git 的格式（Documentation/gitformat-index.txt）造一个索引文件：每个路径一项，按字节排序，最后是校验和。
/// extended 里的路径带扩展标志（`git add -N` 会这样，版本 3 起才有）。版本 4 压缩路径：
/// "去掉上一个路径末尾几个字节"（git 的变长整数）+ 剩下的部分 + NUL，不补齐。
private func gitIndex(version: UInt32, _ paths: [String], extended: Set<String> = [],
                      extensions: [(String, Data)] = [], hashSize: Int = 20) -> Data {
    func u32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
    func u16(_ v: UInt16) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
    func varint(_ value: Int) -> [UInt8] {  // git 的 encode_varint
        var v = value
        var bytes = [UInt8(v & 127)]
        while v >> 7 > 0 {
            v = (v >> 7) - 1
            bytes.insert(UInt8(128 | (v & 127)), at: 0)
        }
        return bytes
    }
    var data = Data("DIRC".utf8) + u32(version) + u32(UInt32(paths.count))
    var previous: [UInt8] = []
    for path in paths.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
        let name = Array(path.utf8)
        let isExtended = extended.contains(path)
        // ctime、mtime、dev、ino，mode，uid、gid、大小，对象名，标志（低 12 位是名字长度）
        var entry = Data(count: 24) + u32(0o100644) + Data(count: 12) + Data(repeating: 0xAB, count: hashSize)
        entry += u16((isExtended ? 0x4000 : 0) | UInt16(min(name.count, 0xFFF)))
        if isExtended { entry += u16(0x2000) }  // intent-to-add
        if version == 4 {
            let common = zip(previous, name).prefix { $0 == $1 }.count
            entry += varint(previous.count - common) + name[common...] + [0]
        } else {
            entry += name
            entry += Data(count: 8 - entry.count % 8)  // 1 到 8 个 NUL，补到 8 的倍数
        }
        data += entry
        previous = name
    }
    for (signature, body) in extensions { data += Data(signature.utf8) + u32(UInt32(body.count)) + body }
    return data + Data(count: hashSize)  // 校验和（index.skipHash 时就是全 0）
}

/// 把 repo 变成 git 仓库：.git/HEAD 和 .git/index（index 为 nil 就不放索引）。
private func gitRepo(_ h: TempHome, _ repo: String, _ index: Data?) throws {
    try h.file("\(repo)/.git/HEAD")
    if let index { try index.write(to: h.url("\(repo)/.git/index")) }
}

/// 装了 Xcode 命令行工具才用真的 git（没装时 /usr/bin/git 会弹窗让人装）。
private let gitInstalled: Bool = {
    let p = Process()
    p.executableURL = URL(filePath: "/usr/bin/xcode-select")
    p.arguments = ["-p"]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0 && FileManager.default.isExecutableFile(atPath: "/usr/bin/git")
}()

/// 在 dir 里跑 git，不读用户自己的 git 配置。
private func git(_ dir: URL, _ arguments: String...) throws {
    let p = Process()
    p.executableURL = URL(filePath: "/usr/bin/git")
    p.arguments = ["-c", "user.name=test", "-c", "user.email=test@example.com"] + arguments
    p.currentDirectoryURL = dir
    p.environment = ["HOME": dir.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "PATH": "/usr/bin:/bin"]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    if p.terminationStatus != 0 { throw POSIXError(.EIO) }
}

@Suite struct ProjectArtifactsTests {
    private func scan(_ h: TempHome) async throws -> [String: CleanItem] {
        let out = try await ProjectArtifactsProvider(minimumBytes: 0).items(in: testEnvironment(h))
        return Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
    }

    private func names(_ item: CleanItem?, _ h: TempHome, _ project: String) -> [String] {
        (item?.paths ?? []).map { String($0.path.dropFirst(h.url(project).path.count + 1)) }.sorted()
    }

    /// 很久没动的项目：.venv、node_modules、target、.build 都能删，要用时重装、重编译。
    /// 没有对应标记的同名文件夹（不是虚拟环境的 .venv、没有 Cargo.toml 的 target、普通的 build）不碰。
    @Test func idleProjectsArtifactsAreRecommended() async throws {
        let h = try TempHome()
        try h.file("Projects/oldpy/.venv/pyvenv.cfg")
        try h.file("Projects/oldpy/.venv/lib/x", bytes: 1_000)
        try h.file("Projects/oldpy/src/__pycache__/m.pyc")
        try h.file("Projects/oldpy/main.py")
        try h.file("Projects/oldjs/package.json")
        try h.file("Projects/oldjs/node_modules/a/index.js")
        try h.file("Projects/oldrs/Cargo.toml")
        try h.file("Projects/oldrs/target/debug/x")
        try h.file("Projects/oldswift/Package.swift")
        try h.file("Projects/oldswift/.build/workspace-state.json")
        try h.file("Projects/fake/.venv/notes.txt")
        try h.file("Projects/fake/target/x")
        try h.file("Projects/fake/build/x")
        try backdate(h.url("Projects"), to: Date() - 90 * day)

        let items = try await scan(h)
        let py = try #require(items["project.Projects/oldpy"])
        #expect(names(py, h, "Projects/oldpy") == [".venv", "src/__pycache__"])
        #expect(py.title == "oldpy · 依赖和编译产物")
        #expect(py.safety == .safe)
        #expect(py.consequence.contains("90 天"))
        #expect(names(items["project.Projects/oldjs"], h, "Projects/oldjs") == ["node_modules"])
        #expect(names(items["project.Projects/oldrs"], h, "Projects/oldrs") == ["target"])
        #expect(names(items["project.Projects/oldswift"], h, "Projects/oldswift") == [".build"])
        #expect(items["project.Projects/fake"] == nil)
    }

    /// 最近还在改的项目（文件、提交）：列出来但不替用户勾。
    @Test func activeProjectIsNotPreselected() async throws {
        let h = try TempHome()
        try h.file("Projects/live/.venv/pyvenv.cfg")
        try h.file("Projects/live/pkg/deep/main.py")
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        try FileManager.default.setAttributes([.modificationDate: Date() - 2 * day],
                                              ofItemAtPath: h.url("Projects/live/pkg/deep/main.py").path)
        let live = try #require(try await scan(h)["project.Projects/live"])
        #expect(live.safety == .review)
        #expect(live.consequence.contains("还在改"))
    }

    /// 一个文件夹里放了好几个小项目（课程作业）：按最上层的文件夹合成一项。
    @Test func nestedProjectsGroupUnderTopFolder() async throws {
        let h = try TempHome()
        try h.file("code/course/hw1/.venv/pyvenv.cfg")
        try h.file("code/course/hw2/package.json")
        try h.file("code/course/hw2/node_modules/x")
        let items = try await scan(h)
        #expect(names(items["project.code/course"], h, "code/course") == ["hw1/.venv", "hw2/node_modules"])
        #expect(items.count == 1)
    }

    /// 审查 I3：build 文件夹不一定是编译产物（有的仓库把脚本、工具链配置放在 build/ 里提交）。
    /// 里面没有编译系统留下的标记（CMakeCache.txt 之类），或者文件被 git 管着，都不动。
    @Test func handMadeOrTrackedBuildFoldersStay() async throws {
        let h = try TempHome()
        try h.file("Projects/cm/CMakeLists.txt")
        try h.file("Projects/cm/build/release.sh")
        try h.file("Projects/cm/build/toolchains/ios.cmake")
        try h.file("Projects/tracked/CMakeLists.txt")
        try h.file("Projects/tracked/build/CMakeCache.txt")
        try h.file("Projects/tracked/build/ci/deploy.sh")
        try gitRepo(h, "Projects/tracked", gitIndex(version: 2, ["CMakeLists.txt", "build/ci/deploy.sh"]))
        try h.file("Projects/real/CMakeLists.txt")
        try h.file("Projects/real/build/CMakeCache.txt")
        try h.file("Projects/real/build/CMakeFiles/x")
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        let items = try await scan(h)
        #expect(items["project.Projects/cm"] == nil)
        #expect(items["project.Projects/tracked"] == nil)
        #expect(names(items["project.Projects/real"], h, "Projects/real") == ["build"])
    }

    /// 对照：仓库里别的文件被 git 管着、build/ 没有（最常见的情况）：索引版本 2、3、4 都照样列出来。
    @Test func untrackedBuildFolderInRepoIsOffered() async throws {
        for version: UInt32 in [2, 3, 4] {
            let h = try TempHome()
            try h.file("Projects/app/CMakeLists.txt")
            try h.file("Projects/app/build/CMakeCache.txt")
            try h.file("Projects/app/buildtools/gen.sh")
            // 名字以 build 开头的别的文件夹不算；很长的路径让版本 4 的"去掉几个字节"用上两个字节
            let tracked = ["CMakeLists.txt", "buildtools/gen.sh", "src/\(String(repeating: "a", count: 150)).c", "src/main.c"]
            try gitRepo(h, "Projects/app", gitIndex(version: version, tracked, extended: version >= 3 ? ["src/main.c"] : [],
                                                    extensions: [("TREE", Data(count: 30))]))
            try backdate(h.url("Projects"), to: Date() - 90 * day)
            #expect(names(try await scan(h)["project.Projects/app"], h, "Projects/app") == ["build"], "index v\(version)")
        }
    }

    /// git 的索引版本 4（index.version=4、feature.manyFiles）压缩路径：src/build/ci/deploy.sh 记成
    /// "去掉上一个路径末尾 N 个字节" + "build/ci/deploy.sh"。要按格式还原出完整路径，不能在文件里直接找字。
    @Test func trackedBuildFolderInIndexV4Stays() async throws {
        let h = try TempHome()
        for dir in ["src", "lib"] {
            try h.file("Projects/cm/\(dir)/CMakeLists.txt")
            try h.file("Projects/cm/\(dir)/build/CMakeCache.txt")
        }
        try h.file("Projects/cm/src/build/ci/deploy.sh")
        let long = "src/\(String(repeating: "a", count: 150))/x.c"
        try gitRepo(h, "Projects/cm", gitIndex(version: 4, ["lib/CMakeLists.txt", "src/CMakeLists.txt", long,
                                                            "src/build/ci/deploy.sh"]))
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        #expect(names(try await scan(h)["project.Projects/cm"], h, "Projects/cm") == ["lib/build"])
    }

    /// git worktree 和子模块里 .git 是个文件，写着 "gitdir: <路径>"（worktree 是绝对路径，子模块是相对路径）：
    /// 索引在那个目录里。
    @Test func trackedBuildFolderInWorktreeOrSubmoduleStays() async throws {
        let h = try TempHome()
        for project in ["main", "feature", "plain", "super/sub"] {
            try h.file("Projects/\(project)/CMakeLists.txt")
            try h.file("Projects/\(project)/build/CMakeCache.txt")
            try h.file("Projects/\(project)/build/ci/deploy.sh")
        }
        let tracksBuild = gitIndex(version: 2, ["CMakeLists.txt", "build/ci/deploy.sh"])
        try gitRepo(h, "Projects/main", tracksBuild)
        try tracksBuild.write(to: h.file("Projects/main/.git/worktrees/feature/index"))
        try gitIndex(version: 2, ["CMakeLists.txt"]).write(to: h.file("Projects/main/.git/worktrees/plain/index"))
        for wt in ["feature", "plain"] {
            try Data("gitdir: \(h.url("Projects/main/.git/worktrees/\(wt)").path)\n".utf8).write(to: h.url("Projects/\(wt)/.git"))
        }
        // 外面的仓库只记着子模块本身（"sub"），子模块里的文件在 .git/modules/sub/index 里
        try gitRepo(h, "Projects/super", gitIndex(version: 2, ["sub"]))
        try tracksBuild.write(to: h.file("Projects/super/.git/modules/sub/index"))
        try Data("gitdir: ../.git/modules/sub\n".utf8).write(to: h.url("Projects/super/sub/.git"))
        try backdate(h.url("Projects"), to: Date() - 90 * day)

        let items = try await scan(h)
        #expect(items["project.Projects/main"] == nil)
        #expect(items["project.Projects/feature"] == nil)
        #expect(items["project.Projects/super"] == nil)
        #expect(names(items["project.Projects/plain"], h, "Projects/plain") == ["build"])  // 对照：这个 worktree 没提交 build/
    }

    /// 带重音的文件夹名：磁盘上（Foundation 建的）是 NFD，git 在 macOS 上记的是 NFC（core.precomposeunicode）。
    /// 大小写不同也是同一个文件夹（macOS 的磁盘默认不分大小写）。
    @Test func trackedBuildFolderUnderAccentedFolderStays() async throws {
        let h = try TempHome()
        for sub in ["M\u{F3}dulo", "Tools", "Libre"] {
            try h.file("Projects/p/\(sub)/CMakeLists.txt")
            try h.file("Projects/p/\(sub)/build/CMakeCache.txt")
            try h.file("Projects/p/\(sub)/build/ci/deploy.sh")
        }
        try gitRepo(h, "Projects/p", gitIndex(version: 2, ["Libre/CMakeLists.txt", "M\u{F3}dulo/build/ci/deploy.sh",
                                                           "tools/build/ci/deploy.sh"]))
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        #expect(names(try await scan(h)["project.Projects/p"], h, "Projects/p") == ["Libre/build"])
    }

    /// 稀疏索引（index.sparse）把没检出的整个文件夹记成一项 "vendor/"：里面的 build/ 也算被 git 管着。
    @Test func sparseIndexFolderEntryCoversBuildFolder() async throws {
        let h = try TempHome()
        try h.file("Projects/mono/CMakeLists.txt")
        try h.file("Projects/mono/vendor/lib/CMakeLists.txt")
        try h.file("Projects/mono/vendor/lib/build/CMakeCache.txt")
        try gitRepo(h, "Projects/mono", gitIndex(version: 2, ["CMakeLists.txt", "vendor/"], extensions: [("sdir", Data())]))
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        #expect(try await scan(h).isEmpty)
    }

    /// 索引读不了、看不懂（坏了、截断了、不认识的版本、拆分索引、没有索引、.git 文件指向不存在的地方）：
    /// 宁可不列，当成被 git 管着。
    @Test func unreadableGitIndexKeepsBuildFolders() async throws {
        let h = try TempHome()
        let valid = gitIndex(version: 2, ["CMakeLists.txt"])
        let cases: [String: Data?] = [
            "garbage": Data("DIRC\0\0\0\u{2}build/ci/deploy.sh\0".utf8),
            "truncated": valid.prefix(valid.count - 30),
            "v5": gitIndex(version: 5, ["CMakeLists.txt"]),
            "split": gitIndex(version: 2, ["CMakeLists.txt"], extensions: [("link", Data(count: 20))]),
            "noIndex": nil,
        ]
        for (name, index) in cases { try gitRepo(h, "Projects/\(name)", index) }
        try h.file("Projects/dangling/.git")
        try Data("gitdir: \(h.url("nowhere").path)\n".utf8).write(to: h.url("Projects/dangling/.git"))
        try h.file("Projects/notGitdir/.git")
        for name in Array(cases.keys) + ["dangling", "notGitdir"] {
            try h.file("Projects/\(name)/CMakeLists.txt")
            try h.file("Projects/\(name)/build/CMakeCache.txt")
        }
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        let items = try await scan(h)
        #expect(items.isEmpty, "\(items.keys.sorted())")
    }

    /// 装了命令行工具时用真的 git 对一遍：索引版本 2、3、4，git worktree，带重音的文件夹。
    @Test(.enabled(if: gitInstalled)) func realGitIndexesAgree() async throws {
        let h = try TempHome()
        let repo = h.url("Projects/repo")
        for sub in ["", "M\u{F3}dulo/"] {
            try h.file("Projects/repo/\(sub)CMakeLists.txt")
            try h.file("Projects/repo/\(sub)build/ci/deploy.sh")
        }
        try h.file("Projects/repo/other/CMakeLists.txt")
        try git(repo, "init", "-q")
        try git(repo, "add", ".")
        try git(repo, "commit", "-qm", "init")
        try git(repo, "worktree", "add", "-q", "../wt")
        try h.file("Projects/repo/new.txt")
        try git(repo, "add", "-N", "new.txt")  // 带扩展标志的一项
        // 编译以后才有的，没提交
        for project in ["repo", "wt"] {
            for sub in ["", "M\u{F3}dulo/", "other/"] { try h.file("Projects/\(project)/\(sub)build/CMakeCache.txt") }
        }
        for version in ["2", "3", "4"] {
            try git(repo, "update-index", "--index-version", version)
            try git(h.url("Projects/wt"), "update-index", "--index-version", version)
            let items = try await scan(h)
            #expect(names(items["project.Projects/repo"], h, "Projects/repo") == ["other/build"], "index v\(version)")
            #expect(names(items["project.Projects/wt"], h, "Projects/wt") == ["other/build"], "worktree, index v\(version)")
        }
    }

    /// 整个 ~/Projects 是一个 git 仓库（把放代码的文件夹整个克隆下来的大仓库），索引里有 app/node_modules（依赖提交进去了）。
    /// 找仓库要一直往上找到家目录为止（家目录自己不算），不能停在项目文件夹：被管着的依赖不列。
    @Test func artifactsTrackedByRepoAboveProjectStay() async throws {
        let h = try TempHome()
        try gitRepo(h, "Projects", gitIndex(version: 2, ["app/package.json", "app/node_modules/left-pad/index.js", "README.md"]))
        try h.file("Projects/README.md")
        try h.file("Projects/app/package.json")
        try h.file("Projects/app/node_modules/left-pad/index.js", bytes: 20_000)
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        let items = try await scan(h)
        #expect(items.isEmpty, "\(items.values.map { ($0.ruleID, paths($0.paths)) })")
    }

    /// 家目录自己是 git 仓库（用 git 管 dotfiles）：不当成项目的仓库，项目里的产物照样列出来。
    @Test func gitRepoAtHomeIsIgnored() async throws {
        let h = try TempHome()
        try h.file(".git/HEAD")
        try gitIndex(version: 2, ["Projects/app/node_modules/left-pad/index.js"]).write(to: h.url(".git/index"))
        try h.file("Projects/app/package.json")
        try h.file("Projects/app/node_modules/left-pad/index.js", bytes: 20_000)
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        let items = try await scan(h)
        #expect(names(items["project.Projects/app"], h, "Projects/app") == ["node_modules"])
    }

    /// 真的 git 仓库：放代码的文件夹 ~/dev 整个是一个仓库，故意提交了 build 文件夹里预编译的库。
    @Test(.enabled(if: gitInstalled)) func trackedBuildInMonorepoAtCodeRootStays() async throws {
        let h = try TempHome()
        try h.file("dev/services/api/CMakeLists.txt")
        try h.file("dev/services/api/build/lib.vendor/prebuilt.a", bytes: 20_000)  // 故意提交的
        try h.file("dev/services/web/CMakeLists.txt")
        try git(h.url("dev"), "init", "-q")
        try git(h.url("dev"), "add", ".")
        try git(h.url("dev"), "commit", "-qm", "init")
        try h.file("dev/services/web/build/CMakeCache.txt", bytes: 20_000)  // 编译出来的，没提交
        try backdate(h.url("dev/services"), to: Date() - 90 * day)
        let items = try await scan(h)
        #expect(names(items["project.dev/services"], h, "dev/services") == ["web/build"])
    }

    /// 真的 git 写出来的各种索引：SHA-256 对象格式、未跟踪缓存（UNTR）、索引结尾和偏移表扩展（EOIE/IEOT）、skipHash、
    /// manyFiles 都读得懂（提交了的 build 留下，没提交的列出来）；拆分索引（link 扩展）单独读不全，就当全都被管着。
    @Test(.enabled(if: gitInstalled)) func realGitIndexExtensionsAreUnderstood() async throws {
        let h = try TempHome()
        let setups: [(name: String, initArgs: [String], config: [[String]], splitIndex: Bool)] = [
            ("sha256", ["--object-format=sha256"], [], false),
            ("untr", [], [["config", "core.untrackedCache", "true"]], false),
            ("eoie", [], [["config", "index.recordEndOfIndexEntries", "true"], ["config", "index.recordOffsetTable", "true"]], false),
            ("skiphash", [], [["config", "index.skipHash", "true"]], false),
            ("manyfiles", [], [["config", "feature.manyFiles", "true"]], false),
            ("split", [], [["config", "core.splitIndex", "true"]], true),
        ]
        for s in setups {
            let repo = h.url("Projects/\(s.name)")
            try h.file("Projects/\(s.name)/CMakeLists.txt")
            try h.file("Projects/\(s.name)/build/ci/deploy.sh")
            try h.file("Projects/\(s.name)/other/CMakeLists.txt")
            let p = Process()
            p.executableURL = URL(filePath: "/usr/bin/git")
            p.arguments = ["init", "-q"] + s.initArgs
            p.currentDirectoryURL = repo
            p.environment = ["HOME": repo.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"]
            try p.run()
            p.waitUntilExit()
            for c in s.config {
                let q = Process()
                q.executableURL = URL(filePath: "/usr/bin/git")
                q.arguments = c
                q.currentDirectoryURL = repo
                q.environment = p.environment
                try q.run()
                q.waitUntilExit()
            }
            try git(repo, "add", ".")
            try git(repo, "commit", "-qm", "init")
            try h.file("Projects/\(s.name)/build/CMakeCache.txt")
            try h.file("Projects/\(s.name)/other/build/CMakeCache.txt")
            try git(repo, "status", "--porcelain")  // writes the untracked cache / refreshes the index
            try git(repo, "update-index", "--refresh")
            if s.splitIndex { try git(repo, "update-index", "--split-index") }
        }
        let split = try Data(contentsOf: h.url("Projects/split/.git/index"))
        try #require(split.range(of: Data("link".utf8)) != nil, "git did not write a split index")
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        let out = try await ProjectArtifactsProvider(minimumBytes: 0).items(in: testEnvironment(h))
        let byID = Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
        for s in setups {
            let offered = (byID["project.Projects/\(s.name)"]?.paths ?? [])
                .map { String($0.path.dropFirst(h.url("Projects/\(s.name)").path.count + 1)) }
            #expect(offered == (s.splitIndex ? [] : ["other/build"]), "\(s.name): \(offered)")
        }
    }

    /// 坏掉的 .git/index（改了几个字节、截断、条目数乱写、扩展长度离谱）读的时候都不会崩；读不全的就当全都被管着。
    @Test func mangledGitIndexNeverCrashes() {
        var rng = SystemRandomNumberGenerator()
        let base = gitIndex(version: 2, ["a/build/x", "b/node_modules/y/index.js", "c/target/debug/z", String(repeating: "d", count: 300)])
        var unreadable = 0
        for round in 0..<20_000 {
            var bytes = [UInt8](base)
            switch round % 4 {
            case 0:  // flip a few bytes
                for _ in 0..<Int.random(in: 1...6, using: &rng) {
                    bytes[Int.random(in: 0..<bytes.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng)
                }
            case 1:  // truncate
                bytes = Array(bytes.prefix(Int.random(in: 0..<bytes.count, using: &rng)))
            case 2:  // huge entry count / version 4 with junk varints
                bytes[4..<8] = [0, 0, 0, UInt8.random(in: 2...5, using: &rng)][...]
                bytes[8..<12] = [UInt8.random(in: 0...255, using: &rng), 0xFF, 0xFF, 0xFF][...]
            default:  // random extension block with a giant length
                bytes = Array(bytes.dropLast(20)) + Array("TREE".utf8) + [0xFF, 0xFF, 0xFF, 0xF0] + Array(repeating: 0, count: 20)
            }
            let ok = GitIndex.forEachPath(in: Data(bytes)) { _ in true }
            if !ok { unreadable += 1 }
        }
        #expect(unreadable > 0)
    }

    /// 在 Mac瘦身 里把 node_modules 移到废纸篓再恢复，项目文件夹自己的修改时间就变成了现在：
    /// 这不是在改项目。只看文件的修改时间，不看文件夹的。
    @Test func restoringArtifactsDoesNotMakeProjectLookActive() async throws {
        let h = try TempHome()
        try h.file("Projects/web/package.json")
        try h.file("Projects/web/src/app.js")
        try h.file("Projects/web/node_modules/a/index.js")
        try h.file("Projects/web/src/__pycache__/m.pyc")
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        for dir in ["Projects/web", "Projects/web/src"] {
            try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: h.url(dir).path)
        }
        let web = try #require(try await scan(h)["project.Projects/web"])
        #expect(web.safety == .safe)
        #expect(web.consequence.contains("90 天"))
    }

    /// 审查 I3：新手常把自己的脚本存在虚拟环境文件夹里。除了标准结构还有别的文件，就不当成能删的。
    @Test func venvWithOwnFilesStays() async throws {
        let h = try TempHome()
        try h.file("Projects/v/.venv/pyvenv.cfg")
        try h.file("Projects/v/.venv/lib/x")
        try h.file("Projects/v/.venv/my_script.py")
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        #expect(try await scan(h).isEmpty)
    }

    /// 审查 I3："文稿"放在 iCloud 里时，删了会从所有设备上删掉：iCloud 里的项目不碰。
    @Test func projectsInICloudAreSkipped() async throws {
        let h = try TempHome()
        try h.file("Documents/Projects/a/package.json")
        try h.file("Documents/Projects/a/node_modules/x")
        try h.file("Projects/b/package.json")
        try h.file("Projects/b/node_modules/x")
        let provider = ProjectArtifactsProvider(minimumBytes: 0, isUbiquitous: { $0.path.contains("/Documents/") })
        let out = try await provider.items(in: testEnvironment(h))
        #expect(out.items.map { $0.ruleID } == ["project.Projects/b"])
    }

    /// 项目文件夹受保护，但里面认出来的依赖和编译产物可以删。
    @Test func artifactsInsideProtectedProjectsCanBeTrashed() throws {
        let h = try TempHome()
        try h.file("Projects/p/.venv/pyvenv.cfg")
        try h.file("Projects/p/target/x")
        let policy = testPolicy(h)
        #expect(policy.protection(of: h.url("Projects/p/.venv")) == .none)
        #expect(policy.protection(of: h.url("Projects/p/target")) == .soft)  // 没有 Cargo.toml
        #expect(policy.protection(of: h.url("Projects/p/src")) == .soft)
    }

    /// 家目录写成 /private/var/…（测试家目录、DEEPCLEAN_HOME）时，仓库根目录和产物的路径要用同一种写法比：
    /// 否则算出来的相对路径是错的，git 管着的 build/ 会被当成没人管、列出来。
    @Test func trackedBuildStaysWhenHomeIsSpelledWithPrivatePrefix() async throws {
        let h = try TempHome()
        try #require(h.root.path.hasPrefix("/var/") || h.root.path.hasPrefix("/tmp/"))
        try h.file("Projects/app/CMakeLists.txt")
        try h.file("Projects/app/build/CMakeCache.txt", bytes: 20_000)
        try h.file("Projects/app/build/ci/deploy.sh")  // 故意提交的
        try gitRepo(h, "Projects/app", gitIndex(version: 2, ["CMakeLists.txt", "build/ci/deploy.sh"]))
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        var env = testEnvironment(h)
        env.home = URL(filePath: "/private" + h.root.path, directoryHint: .isDirectory)
        let out = try await ProjectArtifactsProvider(minimumBytes: 0).items(in: env)
        #expect(out.items.isEmpty, "tracked build/ offered: \(out.items.map { paths($0.paths) })")
    }

    /// 叫 build 的文件夹自己就是一个 git 仓库（有自己的 .git）：里面有提交记录，不能当编译产物删。
    /// 找仓库要从产物自己找起，不是从它的上一层。
    @Test func artifactFolderThatIsItselfARepoIsNotOffered() async throws {
        let h = try TempHome()
        try h.file("Projects/app/build.gradle")
        try h.file("Projects/app/build/generated/x", bytes: 20_000)
        try h.file("Projects/app/build/NOTES.md")
        try gitRepo(h, "Projects/app/build", gitIndex(version: 2, ["generated/x", "NOTES.md"]))
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        let items = try await scan(h)
        #expect(items.isEmpty, "\(items.values.map { paths($0.paths) })")
    }

    /// 一个大仓库（约 15 万个文件）里 400 个产物：每个路径只查自己的几层上级，不和每个产物逐个比
    /// （以前要几十秒）。时间上限只防卡死。
    @Test func bigMonorepoIndexIsReadQuickly() throws {
        let h = try TempHome()
        var tracked: [String] = []
        for p in 0..<400 { for f in 0..<375 { tracked.append("pkg\(p)/src/file\(f).ts") } }
        try gitRepo(h, "repo", gitIndex(version: 2, tracked + ["pkg7/node_modules/kept/index.js"]))
        let folders = (0..<400).map { "pkg\($0)/node_modules" }
        let clock = ContinuousClock()
        let start = clock.now
        let result = GitIndex.trackedFolders(folders, gitDir: .at(h.url("repo/.git")))
        let took = clock.now - start
        #expect(result == ["pkg7/node_modules"])
        #expect(took < .seconds(20), "took \(took)")
    }

    /// 1500 个项目，每个都是自己的仓库、有 node_modules：扫得快。
    @Test func manyProjectsScanQuickly() async throws {
        let h = try TempHome()
        for i in 0..<1500 {
            try h.file("Projects/p\(i)/package.json", bytes: 10)
            try h.file("Projects/p\(i)/node_modules/a/index.js", bytes: 10)
            try gitRepo(h, "Projects/p\(i)", gitIndex(version: 2, ["package.json", "src/index.js"]))
        }
        let clock = ContinuousClock()
        let start = clock.now
        let out = try await ProjectArtifactsProvider(minimumBytes: 0).items(in: testEnvironment(h))
        let took = clock.now - start
        #expect(out.items.count == 1500)
        #expect(took < .seconds(10), "took \(took)")
    }

    /// 家目录的 .git 是个文件（yadm、vcsh 这类 "gitdir:"）：也是家目录自己的仓库，不管；项目里的产物照样列出来。
    @Test func homeGitFileIsIgnored() async throws {
        let h = try TempHome()
        try h.file(".dotfiles.git/HEAD")
        try gitIndex(version: 2, ["Projects/app/node_modules/left-pad/index.js"]).write(to: h.url(".dotfiles.git/index"))
        try Data("gitdir: .dotfiles.git\n".utf8).write(to: h.url(".git"))
        try h.file("Projects/app/package.json")
        try h.file("Projects/app/node_modules/left-pad/index.js", bytes: 20_000)
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        let items = try await scan(h)
        #expect(names(items["project.Projects/app"], h, "Projects/app") == ["node_modules"])
    }

    /// 项目里还套着一个仓库（不是子模块），它的 build/ 没提交：离产物最近的那个仓库说了算。
    @Test func nestedRepoDecidesForItsOwnArtifacts() async throws {
        let h = try TempHome()
        try gitRepo(h, "Projects/outer", gitIndex(version: 2, ["CMakeLists.txt", "build/keep.txt"]))
        try h.file("Projects/outer/CMakeLists.txt")
        try h.file("Projects/outer/build/CMakeCache.txt")
        try h.file("Projects/outer/build/keep.txt")
        try gitRepo(h, "Projects/outer/inner", gitIndex(version: 2, ["CMakeLists.txt"]))
        try h.file("Projects/outer/inner/CMakeLists.txt")
        try h.file("Projects/outer/inner/build/CMakeCache.txt", bytes: 20_000)
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        let items = try await scan(h)
        #expect(names(items["project.Projects/outer"], h, "Projects/outer") == ["inner/build"])
    }

    /// ~/Projects 里的东西受保护，node_modules 是能重建的产物所以不算。node_modules 里有一个读不到的包时扫描只列
    /// 读得到的那几块（node_modules/left-pad），这几块和整个 node_modules 一样能清：勾上的清理时不会被拒绝成"受保护"。
    @Test func piecesOfAnArtifactInProjectsCanBeCleaned() async throws {
        let h = try TempHome()
        try h.file("Projects/app/package.json")
        try h.file("Projects/app/node_modules/left-pad/index.js", bytes: 20_000)
        try h.file("Projects/app/node_modules/locked/x", bytes: 100)
        try h.chmod("Projects/app/node_modules/locked", 0o000)
        defer { try? h.chmod("Projects/app/node_modules/locked", 0o755) }
        let nm = h.url("Projects/app/node_modules")
        let result = await scanItems(h, [item("project.Projects/app", [nm], category: .developer)])
        let offered = try #require(result.items.first)
        #expect(paths(offered.paths) == [h.url("Projects/app/node_modules/left-pad").path])
        let report = await testCleaner(h).clean(result.items, origin: .rule)
        #expect(report.bytes > 0, "\(String(describing: report.outcomes.first?.status))")
        // 项目自己的文件照旧受保护
        #expect(testPolicy(h).protection(of: h.url("Projects/app/package.json")) == .soft)
    }

    /// node_modules 里有一个读不到的包和一个指到 ~/Documents/secret 的符号链接：链接本身可以列（移走的只是链接），
    /// 经过它够到的东西都不能清，清完 ~/Documents 原封不动。
    @Test func symlinkInAnArtifactToDocumentsOnlyMovesTheLink() async throws {
        let h = try TempHome()
        try h.file("Projects/app/package.json")
        try h.file("Projects/app/node_modules/left-pad/index.js", bytes: 20_000)
        try h.file("Projects/app/node_modules/locked/x", bytes: 100)
        try h.file("Documents/secret/thesis.docx", bytes: 30_000)
        try h.symlink("Projects/app/node_modules/evil", to: h.url("Documents/secret"))
        try h.chmod("Projects/app/node_modules/locked", 0o000)
        defer { try? h.chmod("Projects/app/node_modules/locked", 0o755) }
        let policy = testPolicy(h)
        #expect(!policy.permits(h.url("Projects/app/node_modules/evil/thesis.docx"), origin: .rule))
        let result = await scanItems(h, [item("project.Projects/app", [h.url("Projects/app/node_modules")], category: .developer)])
        _ = await testCleaner(h).clean(result.items, origin: .rule)
        #expect(FileSystem.lexists(h.url("Documents/secret/thesis.docx")))
        #expect(!FileSystem.lexists(h.url("Projects/app/node_modules/left-pad")))
    }

    /// 从产物里用 .. 走出去就到了受保护的项目里：规则照样不能清，经过的那一层产物不存在也一样。
    @Test func dotDotOutOfAnArtifactStaysProtected() throws {
        let h = try TempHome()
        try h.file("Projects/app/package.json")
        try h.file("Projects/app/src/main.js")
        try h.file("Projects/app/node_modules/left-pad/index.js")
        let policy = testPolicy(h)
        for rel in ["Projects/app/node_modules/../src", "Projects/app/node_modules/left-pad/../../src/main.js",
                    "Projects/app/node_modules/nope/../../src", "Projects/app/node_modules/./../src/main.js",
                    "Projects/app/node_modules/.."] {
            let url = URL(filePath: h.root.path + "/" + rel)
            #expect(!policy.permits(url, origin: .rule), "\(rel) is permitted for rules")
        }
    }

    /// node_modules 自己是指到 ~/Documents 的符号链接：不是产物，它和它里面的东西（拆出来的块也一样）规则都不能清。
    @Test func symlinkedArtifactIsNotAnArtifact() async throws {
        let h = try TempHome()
        try h.file("Projects/app/package.json")
        try h.file("Documents/deps/left-pad/index.js", bytes: 20_000)
        try h.file("Documents/deps/locked/x", bytes: 100)
        try h.symlink("Projects/app/node_modules", to: h.url("Documents/deps"))
        try h.chmod("Documents/deps/locked", 0o000)
        defer { try? h.chmod("Documents/deps/locked", 0o755) }
        let policy = testPolicy(h)
        #expect(!policy.permits(h.url("Projects/app/node_modules/left-pad"), origin: .rule))
        let result = await scanItems(h, [item("p", [h.url("Projects/app/node_modules/left-pad"),
                                                    h.url("Projects/app/node_modules/locked")])])
        #expect(result.items.isEmpty, "\(result.items.map { paths($0.paths) })")
    }

    /// 在第一级保护的地方（iCloud 云盘、照片图库）里叫产物名字的文件夹和拆出来的块：谁都不能清。
    @Test func artifactsInHardProtectedAreasStayRefused() async throws {
        let h = try TempHome()
        let icloud = "Library/Mobile Documents/com~apple~CloudDocs/proj"
        let photos = "Pictures/Photos Library.photoslibrary/resources/proj"
        for base in [icloud, photos] {
            try h.file("\(base)/package.json")
            try h.file("\(base)/node_modules/left-pad/index.js", bytes: 20_000)
            try h.file("\(base)/node_modules/locked/x", bytes: 100)
            try h.chmod("\(base)/node_modules/locked", 0o000)
        }
        defer { for base in [icloud, photos] { try? h.chmod("\(base)/node_modules/locked", 0o755) } }
        let policy = testPolicy(h)
        for base in [icloud, photos] {
            #expect(!policy.permits(h.url("\(base)/node_modules/left-pad"), origin: .rule))
            #expect(!policy.permits(h.url("\(base)/node_modules/left-pad"), origin: .manual))
        }
        let result = await scanItems(h, [item("p", [h.url("\(icloud)/node_modules"), h.url("\(photos)/node_modules")])])
        #expect(result.items.isEmpty)
    }
}

@Suite struct DevToolCommandsTests {
    private func provider(_ h: TempHome) -> DevToolCommandsProvider {
        DevToolCommandsProvider(locate: { tool, _ in h.url("bin/\(tool)") })
    }

    private func runner(dockerHost: String = "unix:///Users/x/.docker/run/docker.sock") -> FakeCommandRunner {
        let runner = FakeCommandRunner()
        runner.responses[["clean", "--tarballs", "--index-cache", "--dry-run", "--json"]] = CommandOutput(status: 0, stdout: Data(
            #"{"success":true,"tarballs":{"total_size":153914049},"index_cache":null}"#.utf8), stderr: Data())
        runner.responses[["HOMEBREW_NO_AUTOREMOVE=1", "/h/bin/brew", "cleanup", "--prune=all", "--dry-run"]] = CommandOutput(status: 0, stdout: Data(
            "Would remove: /x (1KB)\n==> This operation would free approximately 1.2GB of disk space.\n".utf8), stderr: Data())
        runner.responses[["context", "inspect", "--format", "{{.Endpoints.docker.Host}}"]] =
            CommandOutput(status: 0, stdout: Data((dockerHost + "\n").utf8), stderr: Data())
        runner.responses[["system", "df", "--format", "{{json .}}"]] = CommandOutput(status: 0, stdout: Data("""
            {"Type":"Images","Reclaimable":"5GB (80%)"}
            {"Type":"Containers","Reclaimable":"200MB (100%)"}
            {"Type":"Local Volumes","Reclaimable":"1GB (50%)"}
            {"Type":"Build Cache","Reclaimable":"800MB"}
            """.utf8), stderr: Data())
        return runner
    }

    /// 审查 C2 / I5：
    /// - conda 只清下载的安装包（纯缓存，建议清）；
    /// - Homebrew 不顺手卸载依赖（HOMEBREW_NO_AUTOREMOVE），删旧版本会让指向它的 venv 失效：不默认勾；
    /// - Docker 构建缓存建议清；停止的容器里可能有没存到数据卷的数据：不默认勾。
    @Test func toolCleanupsTickOnlyPureCaches() async throws {
        let h = try TempHome()
        let provider = DevToolCommandsProvider(locate: { tool, _ in URL(filePath: "/h/bin/\(tool)") })
        let out = try await provider.items(in: testEnvironment(h, runner: runner()))
        let byID = Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
        let conda = try #require(byID["conda.clean"])
        #expect(conda.bytes == 153_914_049)
        #expect(conda.action == .run(ShellCommand(executable: "/h/bin/conda", arguments: ["clean", "--tarballs", "--index-cache", "--yes"])))
        #expect(conda.safety == .safe)
        let brew = try #require(byID["homebrew.cleanup"])
        #expect(brew.bytes == 1_200_000_000)
        #expect(brew.action == .run(ShellCommand(executable: "/usr/bin/env",
                                                 arguments: ["HOMEBREW_NO_AUTOREMOVE=1", "/h/bin/brew", "cleanup", "--prune=all"])))
        #expect(brew.safety == .review)
        let cache = try #require(byID["docker.buildCache"])
        #expect(cache.bytes == 800_000_000)
        #expect(cache.action == .run(ShellCommand(executable: "/h/bin/docker", arguments: ["builder", "prune", "--force"])))
        #expect(cache.safety == .safe)
        let containers = try #require(byID["docker.containers"])
        #expect(containers.bytes == 200_000_000)
        #expect(containers.action == .run(ShellCommand(executable: "/h/bin/docker", arguments: ["container", "prune", "--force"])))
        #expect(containers.safety == .review)
        #expect(byID["docker.prune"] == nil)
    }

    /// Docker 连的是别的机器（docker context use 了 ssh:// 或 tcp://）：什么都不提供，免得清到远程服务器上。
    @Test func remoteDockerEngineIsLeftAlone() async throws {
        let h = try TempHome()
        let provider = DevToolCommandsProvider(locate: { tool, _ in tool == "docker" ? URL(filePath: "/h/bin/docker") : nil })
        let out = try await provider.items(in: testEnvironment(h, runner: runner(dockerHost: "ssh://me@build-server")))
        #expect(out.items.isEmpty)
    }

    /// 审查 I8：卡住的命令（Docker 没响应、brew 在等锁）不能让扫描一直等下去。
    @Test func stuckCommandIsKilledAfterTimeout() async throws {
        let start = Date()
        let out = try await ProcessCommandRunner().run(ShellCommand(executable: "/bin/sleep", arguments: ["10"]), timeout: 0.5)
        // 是被停掉的（SIGTERM），不是睡满 10 秒自己退出（那样是 0）
        #expect(out.status == SIGTERM)
        // 用了多久只在开发用的 Mac 上看：GitHub 的构建机只有三个核，别的测试把 Swift 并发的线程占着时，
        // 命令早停了，这个测试也要等十几二十秒才轮得到接着跑
        if ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == nil {
            #expect(Date().timeIntervalSince(start) < 5)
        }
    }

    /// 构建机上测试一起跑、GCD 的公共线程全被占着的时候，超时照样准时：计时、读输出不能排在别人后面等线程。
    /// 压测：只在开发用的 Mac 上跑。GitHub 的构建机只有三个核、测试又一起跑，慢多少说不准（这台 Mac 上不改是 2.3 秒）。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == nil))
    func timeoutHoldsWhileSharedThreadsAreBusy() async throws {
        let busy = DispatchGroup()
        for _ in 0..<34 {
            DispatchQueue.global().async(group: busy) { Thread.sleep(forTimeInterval: 2) }
            DispatchQueue.global(qos: .userInitiated).async(group: busy) { Thread.sleep(forTimeInterval: 2) }
        }
        try await Task.sleep(for: .milliseconds(100))
        let start = Date()
        let out = try await ProcessCommandRunner().run(ShellCommand(executable: "/bin/sleep", arguments: ["10"]), timeout: 0.3)
        let elapsed = Date().timeIntervalSince(start)
        await withCheckedContinuation { c in busy.notify(queue: DispatchQueue(label: "test.busy")) { c.resume() } }
        #expect(out.status != 0)
        #expect(elapsed < 1.5, "\(elapsed)")
    }

    @Test func nothingToFreeOrToolMissingMeansNoItem() async throws {
        let h = try TempHome()
        let runner = FakeCommandRunner()
        runner.defaultResponse = CommandOutput(status: 1, stdout: Data(), stderr: Data("Cannot connect".utf8))
        let out = try await DevToolCommandsProvider(locate: { _, _ in nil }).items(in: testEnvironment(h, runner: runner))
        #expect(out.items.isEmpty)
        let failing = try await provider(h).items(in: testEnvironment(h, runner: runner))
        #expect(failing.items.isEmpty)
    }

    /// 工具算好的大小直接用，不再去量路径。
    @Test func scannerKeepsSizeTheToolReported() async throws {
        let h = try TempHome()
        let item = CleanItem(ruleID: "conda.clean", title: "", category: .developer, safety: .safe,
                             action: .run(ShellCommand(executable: "/bin/true", arguments: [])), paths: [], bytes: 5_000,
                             consequence: "")
        let result = await Scanner(providers: [FakeProvider(id: "x", output: ProviderOutput(items: [item], softPaths: []))])
            .scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.items.first?.bytes == 5_000)
    }
}

@Suite struct OldToolVersionsTests {
    /// Claude Code 每次升级都留一份旧的（两百多 MB）：只留现在用的那个。
    @Test func keepsOnlyTheVersionInUse() async throws {
        let h = try TempHome()
        try h.file(".local/share/claude/versions/2.1.19", bytes: 10_000)
        try h.file(".local/share/claude/versions/2.1.341", bytes: 10_000)
        try h.dir(".local/bin")
        try FileManager.default.createSymbolicLink(atPath: h.url(".local/bin/claude").path,
                                                   withDestinationPath: h.url(".local/share/claude/versions/2.1.341").path)
        let out = try await OldToolVersionsProvider().items(in: testEnvironment(h))
        let item = try #require(out.items.first { $0.ruleID == "oldversions.claude" })
        #expect(item.paths.map(\.lastPathComponent) == ["2.1.19"])
        #expect(item.safety == .safe)
        #expect(item.consequence.contains("2.1.341"))
    }

    @Test func unknownCurrentVersionMeansNoItem() async throws {
        let h = try TempHome()
        try h.file(".local/share/claude/versions/2.1.19")
        try h.file(".local/share/claude/versions/2.1.341")
        #expect(try await OldToolVersionsProvider().items(in: testEnvironment(h)).items.isEmpty)
    }
}

/// 命令行工具自己更新时把旧的可执行文件改名留着（agy.1796916553437748000.old）：建议清。
@Suite struct OldBinaryBackupsTests {
    @Test func selfUpdateBackupsNextToTheToolAreJunk() async throws {
        let h = try TempHome()
        try h.file(".local/bin/agy", bytes: 2_000)
        try h.file(".local/bin/agy.1796916553437748000.old", bytes: 2_000)
        try h.file(".local/bin/notes.old", bytes: 2_000)          // 旁边没有 notes：不知道是什么，不动
        try h.file(".local/bin/uv", bytes: 2_000)
        let out = try await OldToolVersionsProvider().items(in: testEnvironment(h))
        let item = try #require(out.items.first { $0.ruleID == "oldversions.backups" })
        #expect(item.paths.map(\.lastPathComponent) == ["agy.1796916553437748000.old"])
        #expect(item.safety == .safe)
    }

    /// QA #2：自己手动做的备份（deploy.bak、deploy.old、带日期的 deploy.20240101.old）不是更新留下的，不动。
    @Test func handMadeScriptBackupsStay() async throws {
        let h = try TempHome()
        try h.file("bin/deploy", bytes: 2_000)
        for name in ["deploy.bak", "deploy.old", "deploy.20240101.old", "deploy.1796916553.bak", "deploy.old.1796916553"] {
            try h.file("bin/\(name)", bytes: 2_000)
        }
        let out = try await OldToolVersionsProvider().items(in: testEnvironment(h))
        #expect(out.items.isEmpty, "\(out.items.flatMap(\.paths).map(\.lastPathComponent))")
    }
}

