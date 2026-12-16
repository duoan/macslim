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
        try h.file("Projects/oldswift/.build/x")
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

    @Test func condaHomebrewAndDockerReportWhatTheirOwnCleanupWouldFree() async throws {
        let h = try TempHome()
        let runner = FakeCommandRunner()
        runner.responses[["clean", "--all", "--dry-run", "--json"]] = CommandOutput(status: 0, stdout: Data(
            #"{"success":true,"tarballs":{"total_size":153914049},"packages":{"total_size":10464362},"index_cache":null}"#.utf8), stderr: Data())
        runner.responses[["cleanup", "--prune=all", "--dry-run"]] = CommandOutput(status: 0, stdout: Data(
            "Would remove: /x (1KB)\n==> This operation would free approximately 1.2GB of disk space.\n".utf8), stderr: Data())
        runner.responses[["system", "df", "--format", "{{json .}}"]] = CommandOutput(status: 0, stdout: Data("""
            {"Type":"Images","Reclaimable":"5GB (80%)"}
            {"Type":"Containers","Reclaimable":"200MB (100%)"}
            {"Type":"Local Volumes","Reclaimable":"1GB (50%)"}
            {"Type":"Build Cache","Reclaimable":"800MB"}
            """.utf8), stderr: Data())
        let out = try await provider(h).items(in: testEnvironment(h, runner: runner))
        let byID = Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
        let conda = try #require(byID["conda.clean"])
        #expect(conda.bytes == 153_914_049 + 10_464_362)
        #expect(conda.action == .run(ShellCommand(executable: h.url("bin/conda").path, arguments: ["clean", "--all", "--yes"])))
        #expect(conda.safety == .safe)
        let brew = try #require(byID["homebrew.cleanup"])
        #expect(brew.bytes == 1_200_000_000)
        #expect(brew.action == .run(ShellCommand(executable: h.url("bin/brew").path, arguments: ["cleanup", "--prune=all"])))
        let docker = try #require(byID["docker.prune"])
        #expect(docker.bytes == 1_000_000_000)  // 只算停止的容器和构建缓存：镜像、数据卷不删
        #expect(docker.action == .run(ShellCommand(executable: h.url("bin/docker").path, arguments: ["system", "prune", "--force"])))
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
