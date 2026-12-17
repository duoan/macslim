import Foundation
import Testing
@testable import DeepCleanCore

// GitIndex.trackedFolders / ProjectArtifactsProvider.untracked 和真的 `git ls-files` 对照，仓库照真实的样子搭
// （稀疏检出、子模块、Unicode、大小写、暂存和冲突）。git 不读用户的配置（HOME 和 GIT_CONFIG_GLOBAL 指到别处）。
// 要 PATH 里有能用的 git；没有就整组跳过。

/// PATH 里能用的 git。macOS 没装命令行工具时 /usr/bin/git 只是个会弹安装窗口的壳：先问 xcode-select，别去运行它。
private let realGit: URL? = {
    let dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
    guard let git = dirs.map({ URL(filePath: $0).appending(path: "git") })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else { return nil }
    func succeeds(_ tool: URL, _ arguments: [String]) -> Bool {
        let p = Process()
        p.executableURL = tool
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
    if git.path == "/usr/bin/git", !succeeds(URL(filePath: "/usr/bin/xcode-select"), ["-p"]) { return nil }
    return succeeds(git, ["--version"]) ? git : nil
}()

@discardableResult
private func runGit(_ dir: URL, _ args: [String]) throws -> String {
    guard let realGit else { throw POSIXError(.ENOENT) }
    let p = Process()
    p.executableURL = realGit
    p.arguments = ["-c", "user.name=qa", "-c", "user.email=qa@example.com", "-c", "protocol.file.allow=always",
                   "-c", "init.defaultBranch=main"] + args
    p.currentDirectoryURL = dir
    p.environment = ["HOME": dir.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                     "PATH": realGit.deletingLastPathComponent().path + ":/usr/bin:/bin"]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    try p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    if p.terminationStatus != 0 { throw POSIXError(.EIO) }
    return String(decoding: data, as: UTF8.self)
}

/// git's own answer: does the index have anything at or under `folder` (relative to repo)?
private func gitTracks(_ repo: URL, _ folder: String) throws -> Bool {
    !(try runGit(repo, ["ls-files", "--sparse", "-z", "--", folder])).isEmpty
}

@Suite(.enabled(if: realGit != nil, "needs git on PATH")) struct GitIndexRealGitTests {
    private func untracked(_ h: TempHome, _ rels: [String]) -> Set<String> {
        let urls = rels.map { h.url($0) }
        return Set(ProjectArtifactsProvider.untracked(urls, home: h.root).map { String($0.path.dropFirst(h.root.path.count + 1)) })
    }

    /// Cone-mode sparse checkout with a sparse index: folders outside the cone are a single "dir/" entry.
    @Test func sparseIndexAgreesWithGit() throws {
        let h = try TempHome()
        let repo = h.url("Projects/sparse")
        try h.file("Projects/sparse/keep/CMakeLists.txt")
        try h.file("Projects/sparse/keep/build/ci.sh")
        try h.file("Projects/sparse/away/CMakeLists.txt")
        try h.file("Projects/sparse/away/build/tracked.sh")
        try runGit(repo, ["init", "-q"])
        try runGit(repo, ["add", "."])
        try runGit(repo, ["commit", "-qm", "init"])
        try runGit(repo, ["sparse-checkout", "init", "--cone", "--sparse-index"])
        try runGit(repo, ["sparse-checkout", "set", "keep"])
        // build outputs that exist on disk
        try h.file("Projects/sparse/away/CMakeLists.txt")
        try h.file("Projects/sparse/away/build/CMakeCache.txt")
        try h.file("Projects/sparse/keep/build/CMakeCache.txt")
        try h.file("Projects/sparse/keep/sub/CMakeLists.txt")
        try h.file("Projects/sparse/keep/sub/build/CMakeCache.txt")
        let index = try Data(contentsOf: repo.appending(path: ".git/index"))
        try #require(index.range(of: Data("away/\u{0}".utf8)) != nil, "git did not write a sparse directory entry")
        let folders = ["away/build", "keep/build", "keep/sub/build"]
        let got = untracked(h, folders.map { "Projects/sparse/\($0)" })
        for f in folders {
            let gitSays = try gitTracks(repo, f)
            #expect(got.contains("Projects/sparse/\(f)") == !gitSays, "\(f): git tracks=\(gitSays)")
        }
    }

    /// Submodules: artifacts in the submodule are judged by the submodule's own index; a gitlink inside an artifact
    /// keeps it.
    @Test func submodulesAgreeWithGit() throws {
        let h = try TempHome()
        let lib = h.url("src/lib")
        try h.file("src/lib/CMakeLists.txt")
        try h.file("src/lib/build/prebuilt.sh")
        try runGit(lib, ["init", "-q"])
        try runGit(lib, ["add", "."])
        try runGit(lib, ["commit", "-qm", "lib"])
        let sup = h.url("Projects/super")
        try h.file("Projects/super/README")
        try h.file("Projects/super/vendor/package.json")
        try runGit(sup, ["init", "-q"])
        try runGit(sup, ["add", "."])
        try runGit(sup, ["commit", "-qm", "init"])
        try runGit(sup, ["submodule", "add", "-q", lib.path, "deps/lib"])
        try runGit(sup, ["submodule", "add", "-q", lib.path, "vendor/node_modules/forked"])
        try runGit(sup, ["commit", "-qm", "subs"])
        try h.file("Projects/super/deps/lib/build/CMakeCache.txt")
        try h.file("Projects/super/deps/lib/other/CMakeLists.txt")
        try h.file("Projects/super/deps/lib/other/build/CMakeCache.txt")
        try h.file("Projects/super/node_modules/x/index.js")
        let got = untracked(h, ["Projects/super/deps/lib/build", "Projects/super/deps/lib/other/build",
                                "Projects/super/vendor/node_modules", "Projects/super/node_modules"])
        #expect(got == ["Projects/super/deps/lib/other/build", "Projects/super/node_modules"], "\(got.sorted())")
        #expect(try gitTracks(h.url("Projects/super/deps/lib"), "build"))
        #expect(try gitTracks(sup, "vendor/node_modules"))
    }

    /// Paths git stored in NFD (core.precomposeunicode=false), in NFC (default), case-only differences on disk,
    /// staged deletions, unstaged deletions and merge-conflict stages.
    @Test func unicodeCaseAndStagingAgreeWithGit() throws {
        let h = try TempHome()
        let repo = h.url("Projects/mixed")
        try h.file("Projects/mixed/README")
        try runGit(repo, ["init", "-q"])
        try runGit(repo, ["config", "core.precomposeunicode", "false"])
        let nfd = "Mo\u{301}dulo"
        try h.file("Projects/mixed/\(nfd)/CMakeLists.txt")
        try h.file("Projects/mixed/\(nfd)/build/keep.sh")
        try h.file("Projects/mixed/App/CMakeLists.txt")
        try h.file("Projects/mixed/App/build/keep.sh")
        try h.file("Projects/mixed/gone/CMakeLists.txt")
        try h.file("Projects/mixed/gone/build/old.sh")
        try h.file("Projects/mixed/unstaged/CMakeLists.txt")
        try h.file("Projects/mixed/unstaged/build/old.sh")
        try h.file("Projects/mixed/conflict/CMakeLists.txt")
        try h.file("Projects/mixed/conflict/build/c.txt", bytes: 10)
        try runGit(repo, ["add", "."])
        try runGit(repo, ["commit", "-qm", "init"])
        // conflict in conflict/build/c.txt
        try runGit(repo, ["checkout", "-qb", "side"])
        try Data("side".utf8).write(to: h.url("Projects/mixed/conflict/build/c.txt"))
        try runGit(repo, ["commit", "-qam", "side"])
        try runGit(repo, ["checkout", "-q", "main"])
        try Data("main".utf8).write(to: h.url("Projects/mixed/conflict/build/c.txt"))
        try runGit(repo, ["commit", "-qam", "main"])
        _ = try? runGit(repo, ["merge", "-q", "side"])
        // staged deletion of gone/build; unstaged deletion of unstaged/build/old.sh
        try runGit(repo, ["rm", "-q", "-r", "--cached", "gone/build"])
        try FileManager.default.removeItem(at: h.url("Projects/mixed/unstaged/build/old.sh"))
        // case-only rename on disk (git still has App/)
        try FileManager.default.moveItem(at: h.url("Projects/mixed/App"), to: h.url("Projects/mixed/app-tmp"))
        try FileManager.default.moveItem(at: h.url("Projects/mixed/app-tmp"), to: h.url("Projects/mixed/app"))
        for d in [nfd, "app", "gone", "unstaged", "conflict"] { try h.file("Projects/mixed/\(d)/build/CMakeCache.txt") }
        let folders = ["M\u{F3}dulo/build", "app/build", "gone/build", "unstaged/build", "conflict/build"]
        let got = untracked(h, folders.map { "Projects/mixed/\($0)" })
        for f in folders {
            let gitSays = try gitTracks(repo, f) || (try gitTracks(repo, f.replacingOccurrences(of: "M\u{F3}dulo", with: nfd)))
                || (try gitTracks(repo, f.replacingOccurrences(of: "app/", with: "App/")))
            #expect(got.contains("Projects/mixed/\(f)") == !gitSays, "\(f): git tracks=\(gitSays) got=\(got.sorted())")
        }
    }

    /// 提交进 git 的 node_modules，里面有一个读不到的包：真的 provider 加 Scanner 什么都不列（拆出来的块也不列）。
    @Test func trackedArtifactWithALockedPackageIsNotOffered() async throws {
        let h = try TempHome()
        try h.file("Projects/app/package.json")
        try h.file("Projects/app/node_modules/left-pad/index.js", bytes: 12_000_000)
        try h.file("Projects/app/node_modules/locked/x", bytes: 100)
        try runGit(h.url("Projects/app"), ["init", "-q"])
        try runGit(h.url("Projects/app"), ["add", "package.json", "node_modules/left-pad/index.js"])
        try h.chmod("Projects/app/node_modules/locked", 0o000)
        defer { try? h.chmod("Projects/app/node_modules/locked", 0o755) }
        let result = await Scanner(providers: [ProjectArtifactsProvider(minimumBytes: 0, isUbiquitous: { _ in false })])
            .scan(env: testEnvironment(h), basePolicy: testPolicy(h))
        #expect(result.items.isEmpty, "\(result.items.map { paths($0.paths) })")
    }
}
