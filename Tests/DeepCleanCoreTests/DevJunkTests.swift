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
        try h.file("Projects/tracked/.git/HEAD")
        try Data("DIRC\0\0\0\u{2}build/ci/deploy.sh\0".utf8).write(to: h.url("Projects/tracked/.git/index"))
        try h.file("Projects/real/CMakeLists.txt")
        try h.file("Projects/real/build/CMakeCache.txt")
        try h.file("Projects/real/build/CMakeFiles/x")
        try backdate(h.url("Projects"), to: Date() - 90 * day)
        let items = try await scan(h)
        #expect(items["project.Projects/cm"] == nil)
        #expect(items["project.Projects/tracked"] == nil)
        #expect(names(items["project.Projects/real"], h, "Projects/real") == ["build"])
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
        #expect(out.status != 0)
        #expect(Date().timeIntervalSince(start) < 5)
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

