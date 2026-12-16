import Foundation

/// 用工具自己的清理命令：Homebrew（旧版本和下载）、conda（没用的包）、Docker（停止的容器和构建缓存）。
/// 先跑它们的"只看不删"模式算出能腾多少，真正清理由用户点。
public struct DevToolCommandsProvider: ItemProvider {
    public let id = "devToolCommands"
    let locate: @Sendable (String, URL) -> URL?

    /// locate(工具名, 家目录)：找到能执行的那个程序。
    public init(locate: @escaping @Sendable (String, URL) -> URL? = DevToolCommandsProvider.defaultLocate) {
        self.locate = locate
    }

    public static func defaultLocate(_ tool: String, _ home: URL) -> URL? {
        var candidates: [String]
        switch tool {
        case "brew": candidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        case "conda":
            candidates = ProcessInfo.processInfo.environment["CONDA_EXE"].map { [$0] } ?? []
            for base in ["miniforge3", "miniconda3", "anaconda3", "mambaforge", "opt/miniconda3", "opt/anaconda3"] {
                candidates.append(home.appending(path: "\(base)/bin/conda").path)
            }
            for prefix in ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"] {
                for cask in ["miniforge", "miniconda", "anaconda", "mambaforge"] {
                    candidates.append("\(prefix)/\(cask)/base/bin/conda")
                }
            }
        case "docker":
            candidates = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", home.appending(path: ".docker/bin/docker").path,
                          home.appending(path: ".orbstack/bin/docker").path,
                          "/Applications/Docker.app/Contents/Resources/bin/docker"]
        default: candidates = []
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(filePath: $0) }
    }

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        async let conda = condaItem(env)
        async let brew = brewItem(env)
        async let docker = dockerItem(env)
        return ProviderOutput(items: [await brew, await conda, await docker].compactMap { $0 }, softPaths: [])
    }

    private func output(_ tool: URL, _ args: [String], _ env: ScanEnvironment) async -> String? {
        guard let out = try? await env.commandRunner.run(ShellCommand(executable: tool.path, arguments: args)),
              out.status == 0 else { return nil }
        return String(decoding: out.stdout, as: UTF8.self)
    }

    private func condaItem(_ env: ScanEnvironment) async -> CleanItem? {
        guard let conda = locate("conda", env.home),
              let text = await output(conda, ["clean", "--all", "--dry-run", "--json"], env),
              let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
        let bytes = json.values.compactMap { ($0 as? [String: Any])?["total_size"] as? NSNumber }.reduce(Int64(0)) { $0 + $1.int64Value }
        guard bytes > 0 else { return nil }
        return CleanItem(ruleID: "conda.clean", title: tr("conda 用不上的包"), category: .developer, safety: .safe,
                         action: .run(ShellCommand(executable: conda.path, arguments: ["clean", "--all", "--yes"])),
                         paths: [], bytes: bytes,
                         consequence: tr("下载的安装包和没有环境在用的包，由 conda 自己清理；你的环境不受影响"))
    }

    private func brewItem(_ env: ScanEnvironment) async -> CleanItem? {
        guard let brew = locate("brew", env.home),
              let text = await output(brew, ["cleanup", "--prune=all", "--dry-run"], env),
              let m = text.firstMatch(of: /free approximately ([0-9.]+\s*[KMGT]?B)/),
              let bytes = Self.parseSize(String(m.1)), bytes > 0 else { return nil }
        return CleanItem(ruleID: "homebrew.cleanup", title: tr("Homebrew 旧版本和下载"), category: .developer, safety: .safe,
                         action: .run(ShellCommand(executable: brew.path, arguments: ["cleanup", "--prune=all"])),
                         paths: [], bytes: bytes,
                         consequence: tr("升级后留下的旧版本和安装包，由 Homebrew 自己清理；装着的软件不受影响"))
    }

    private func dockerItem(_ env: ScanEnvironment) async -> CleanItem? {
        guard let docker = locate("docker", env.home),
              let text = await output(docker, ["system", "df", "--format", "{{json .}}"], env) else { return nil }
        var bytes: Int64 = 0
        for line in text.split(separator: "\n") {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = row["Type"] as? String, ["Containers", "Build Cache"].contains(type),
                  let reclaim = row["Reclaimable"] as? String,
                  let size = Self.parseSize(String(reclaim.split(separator: " ").first ?? "")) else { continue }
            bytes += size
        }
        guard bytes > 0 else { return nil }
        return CleanItem(ruleID: "docker.prune", title: tr("Docker 停止的容器和构建缓存"), category: .developer, safety: .safe,
                         action: .run(ShellCommand(executable: docker.path, arguments: ["system", "prune", "--force"])),
                         paths: [], bytes: bytes,
                         consequence: tr("删停止的容器、没用的网络、没标签的镜像和构建缓存；数据卷和有标签的镜像不动。删了不能恢复"))
    }

    /// "1.2GB"、"512.3 MB"、"10kB" → 字节（按 1000 进位，和工具自己的显示一致）。
    static func parseSize(_ text: String) -> Int64? {
        guard let m = text.wholeMatch(of: /([0-9.]+)\s*([kKMGT]?)B/), let value = Double(m.1) else { return nil }
        let scale: Double = switch m.2.uppercased() {
        case "K": 1e3
        case "M": 1e6
        case "G": 1e9
        case "T": 1e12
        default: 1
        }
        return Int64((value * scale).rounded())
    }
}
