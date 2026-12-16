import Foundation

/// 用工具自己的清理命令：conda（下载的安装包）、Homebrew（旧版本）、Docker（构建缓存、停止的容器）。
/// 先跑它们的"只看不删"模式算出能腾多少，真正清理由用户点。这些命令删了不能恢复：
/// 只有纯缓存默认勾选，会动到软件或数据的（Homebrew 旧版本、停止的容器）列出来但不勾。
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
        async let docker = dockerItems(env)
        return ProviderOutput(items: ([await brew, await conda].compactMap { $0 }) + (await docker), softPaths: [])
    }

    /// "只看不删"的命令最多等这么久（Docker 没响应、brew 在等锁时）。
    static let scanTimeout: TimeInterval = 20

    private func output(_ command: ShellCommand, _ env: ScanEnvironment) async -> String? {
        guard let out = try? await env.commandRunner.run(command, timeout: Self.scanTimeout), out.status == 0 else { return nil }
        return String(decoding: out.stdout, as: UTF8.self)
    }

    private func condaItem(_ env: ScanEnvironment) async -> CleanItem? {
        guard let conda = locate("conda", env.home),
              let text = await output(ShellCommand(executable: conda.path,
                                                   arguments: ["clean", "--tarballs", "--index-cache", "--dry-run", "--json"]), env),
              let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
        let bytes = ((json["tarballs"] as? [String: Any])?["total_size"] as? NSNumber)?.int64Value ?? 0
        guard bytes > 0 else { return nil }
        return CleanItem(ruleID: "conda.clean", title: tr("conda 下载的安装包"), category: .developer, safety: .safe,
                         action: .run(ShellCommand(executable: conda.path, arguments: ["clean", "--tarballs", "--index-cache", "--yes"])),
                         paths: [], bytes: bytes,
                         consequence: tr("装包时下载的压缩包，装好以后就用不上了，由 conda 自己清理；你的环境不受影响"))
    }

    private func brewItem(_ env: ScanEnvironment) async -> CleanItem? {
        guard let brew = locate("brew", env.home) else { return nil }
        // 新版 Homebrew 的 cleanup 会顺手卸载"没人依赖的依赖"（autoremove），这里不让它这么做
        let base = ["HOMEBREW_NO_AUTOREMOVE=1", brew.path, "cleanup", "--prune=all"]
        guard let text = await output(ShellCommand(executable: "/usr/bin/env", arguments: base + ["--dry-run"]), env),
              let m = text.firstMatch(of: /free approximately ([0-9.]+\s*[KMGT]?B)/),
              let bytes = Self.parseSize(String(m.1)), bytes > 0 else { return nil }
        return CleanItem(ruleID: "homebrew.cleanup", title: tr("Homebrew 旧版本和下载"), category: .developer, safety: .review,
                         action: .run(ShellCommand(executable: "/usr/bin/env", arguments: base)),
                         paths: [], bytes: bytes,
                         consequence: tr("升级后留下的旧版本和安装包，由 Homebrew 自己清理。指向旧版本 Python 的虚拟环境（venv）会失效。删了不能恢复"))
    }

    private func dockerItems(_ env: ScanEnvironment) async -> [CleanItem] {
        guard let docker = locate("docker", env.home),
              // 只清本机的 Docker：docker context use 了远程服务器（ssh://、tcp://）就什么都不做
              let host = await output(ShellCommand(executable: docker.path,
                                                   arguments: ["context", "inspect", "--format", "{{.Endpoints.docker.Host}}"]), env),
              host.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("unix://"),
              let text = await output(ShellCommand(executable: docker.path, arguments: ["system", "df", "--format", "{{json .}}"]), env)
        else { return [] }
        var reclaimable: [String: Int64] = [:]
        for line in text.split(separator: "\n") {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = row["Type"] as? String, let reclaim = row["Reclaimable"] as? String,
                  let size = Self.parseSize(String(reclaim.split(separator: " ").first ?? "")) else { continue }
            reclaimable[type] = size
        }
        var items: [CleanItem] = []
        if let bytes = reclaimable["Build Cache"], bytes > 0 {
            items.append(CleanItem(ruleID: "docker.buildCache", title: tr("Docker 构建缓存"), category: .developer, safety: .safe,
                                   action: .run(ShellCommand(executable: docker.path, arguments: ["builder", "prune", "--force"])),
                                   paths: [], bytes: bytes,
                                   consequence: tr("构建镜像时留下的缓存，下次构建会重新生成；容器、镜像和数据卷不动。删了不能恢复")))
        }
        if let bytes = reclaimable["Containers"], bytes > 0 {
            items.append(CleanItem(ruleID: "docker.containers", title: tr("Docker 停止的容器"), category: .developer, safety: .review,
                                   action: .run(ShellCommand(executable: docker.path, arguments: ["container", "prune", "--force"])),
                                   paths: [], bytes: bytes,
                                   consequence: tr("所有停止了的容器（包括 Dev Container、docker compose stop 的服务）连同里面没存到数据卷的数据一起删掉。删了不能恢复")))
        }
        return items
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
