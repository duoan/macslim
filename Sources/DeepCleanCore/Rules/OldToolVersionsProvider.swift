import Foundation

/// 命令行工具自己更新时留下的旧版本（Claude Code 每个两百多 MB）：只留现在用的那个。
public struct OldToolVersionsProvider: ItemProvider {
    public let id = "oldToolVersions"

    public init() {}

    /// (id, 名字, 版本文件夹, 指向现在用的版本的链接)，都相对家目录。
    static let tools = [
        ("claude", "Claude Code", ".local/share/claude/versions", ".local/bin/claude"),
        ("cursor-agent", "Cursor Agent", ".local/share/cursor-agent/versions", ".local/bin/cursor-agent"),
    ]

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        var items: [CleanItem] = []
        for (id, name, versionsPath, linkPath) in Self.tools {
            let versions = env.home.appending(path: versionsPath, directoryHint: .isDirectory)
            let link = env.home.appending(path: linkPath, directoryHint: .notDirectory)
            // 不知道现在用的是哪个，就一个都不动
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { continue }
            let resolved = URL(filePath: target, relativeTo: link.deletingLastPathComponent()).standardizedFileURL
            guard resolved.deletingLastPathComponent().standardizedFileURL.path == versions.standardizedFileURL.path else { continue }
            let current = resolved.lastPathComponent
            let old = LibraryCachesProvider.children(of: versions).filter { $0 != current && !$0.hasPrefix(".") }
                .map { versions.appending(path: $0, directoryHint: .inferFromPath) }
            guard !old.isEmpty else { continue }
            items.append(CleanItem(ruleID: "oldversions.\(id)", title: tr("\(name) 旧版本"), category: .developer,
                                   safety: .safe, action: .trash, paths: old,
                                   consequence: tr("现在用的是 \(current)，旧版本不会再用")))
        }
        // 自己更新时把旧的可执行文件改名留着：agy.1796916553437748000.old（Unix 时间戳），旁边还有新的 agy。
        // 只认这种带时间戳的：deploy.bak、deploy.old、deploy.20240101.old 是用户自己做的备份
        var backups: [URL] = []
        var tools: Set<String> = []
        for dirPath in [".local/bin", "bin"] {
            let dir = env.home.appending(path: dirPath, directoryHint: .isDirectory)
            let names = Set(LibraryCachesProvider.children(of: dir))
            for name in names.sorted() {
                guard let m = name.wholeMatch(of: /(.+)\.\d{10,19}\.old/), names.contains(String(m.1)) else { continue }
                backups.append(dir.appending(path: name, directoryHint: .notDirectory))
                tools.insert(String(m.1))
            }
        }
        if !backups.isEmpty {
            let tools = tools.sorted().joined(separator: tr("、"))
            items.append(CleanItem(ruleID: "oldversions.backups", title: tr("命令行工具更新后留下的旧文件"), category: .developer,
                                   safety: .safe, action: .trash, paths: backups,
                                   consequence: tr("\(tools) 自己更新时把旧版本改名留着，现在用的是旁边的新版本")))
        }
        return ProviderOutput(items: items, softPaths: [])
    }
}
