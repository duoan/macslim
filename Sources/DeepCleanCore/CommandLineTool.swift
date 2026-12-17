import Foundation

/// 命令行工具 macslim：在终端里跑一遍和应用一样的扫描，只输出，不改动任何文件。清理在应用里做。
public enum CommandLineTool {
    public enum Command: Equatable, Sendable {
        case scan(paths: Bool)
        case help
        case version
        case invalid(String)
    }

    public static func parse(_ arguments: [String]) -> Command {
        var paths = false
        for argument in arguments {
            switch argument {
            case "--paths", "-p": paths = true
            case "--help", "-h": return .help
            case "--version", "-v": return .version
            default: return .invalid(argument)
            }
        }
        return .scan(paths: paths)
    }

    public enum SetupError: Error, Equatable {
        /// DEEPCLEAN_HOME 指向的文件夹不存在（或者不是文件夹）。
        case missingTestHome(String)
        /// DEEPCLEAN_HOME 设置了，但是空的。
        case emptyTestHome
        /// DEEPCLEAN_HOME 指向真实的家目录、它上面的文件夹（/、/Users）或者它的资源库：测试用的规则会动到真实数据。
        case realHomeAsTestHome(String)
    }

    /// 扫哪里：设置了 DEEPCLEAN_HOME 时和应用一样只扫那个测试用的家目录（不跑 brew 之类的命令，"装没装"只看它自己），
    /// 没设置才扫真的家目录。设置了但是空的、指向的文件夹不存在都报错，不当成没设置，也不当成一个空的家目录去扫。
    public static func scanSetup(processEnvironment: [String: String] = ProcessInfo.processInfo.environment,
                                 runningApps: any RunningAppsProviding = WorkspaceRunningApps()) throws(SetupError)
        -> (env: ScanEnvironment, scanner: Scanner) {
        guard let fixture = AppEnvironment.testHome(processEnvironment: processEnvironment) else {
            return (ScanEnvironment.live(), Scanner.live())
        }
        let home = try fixture.get()
        return (ScanEnvironment.fixture(home: home, runningApps: runningApps),
                Scanner.fixture(home: home, searchPath: processEnvironment["PATH"]))
    }

    public static func message(for error: SetupError) -> String {
        switch error {
        case .missingTestHome(let path): tr("DEEPCLEAN_HOME 指向的文件夹不存在：\(path)")
        case .emptyTestHome: tr("DEEPCLEAN_HOME 设置了，但是空的。要扫这台 Mac，就不要设置它")
        case .realHomeAsTestHome(let path):
            tr("DEEPCLEAN_HOME 不能是真实的家目录、它上面的文件夹或者它的资源库：\(path)。要扫这台 Mac，就不要设置它")
        }
    }

    public static func usage() -> String {
        tr("""
        macslim：在终端里用 Mac瘦身 扫描磁盘。只读，不会改动或删除任何文件。

        用法：
          macslim            扫描，列出能清理的东西
          macslim --paths    同时列出每一个路径
          macslim --version  显示版本
          macslim --help     显示这段说明

        清理请在 Mac瘦身 应用里进行。
        """)
    }

    public static func unknownOption(_ argument: String) -> String {
        tr("不认识的参数：\(argument)") + "\n\n" + usage()
    }

    /// 可执行文件所在的应用（Homebrew 的链接会先解析掉）；不在应用里（swift run）就是 nil。
    public static func appBundle(containing executable: URL) -> URL? {
        var dir = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        while dir.path != "/" {
            if dir.pathExtension == "app" { return dir }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    public static func report(_ result: ScanResult, home: URL, running: Set<String>, showPaths: Bool,
                              hasFullDiskAccess: Bool) -> String {
        var lines: [String] = []
        // 显示会被移到废纸篓的那个路径：符号链接是它自己，不是它指向的地方
        func shown(_ url: URL) -> String { AppEnvironment.displayPath(url, home: home) }
        for category in CleanCategory.allCases {
            let items = result.items.filter { $0.category == category }
            guard !items.isEmpty else { continue }
            lines.append("")
            lines.append("== \(category.displayName)  \(formatBytes(items.reduce(0) { $0 + $1.bytes }))")
            for item in items {
                let mark = item.isDefaultSelected(running: running) ? "  ✓ " : "    "
                let size = formatBytes(item.bytes)
                var line = mark + String(repeating: " ", count: max(0, 10 - size.count)) + size + "  " + item.title
                if item.safety == .review { line += "  [" + tr("不建议清理") + "]" }
                if !item.isReversible { line += "  [" + tr("不能恢复") + "]" }
                let owners = item.runningOwners(in: running)
                if !owners.isEmpty { line += "  [" + tr("需先退出 \(owners.joined(separator: ", "))") + "]" }
                lines.append(line)
                if showPaths { lines += item.paths.map { "                " + shown($0) } }
            }
        }
        let ticked = result.items.filter { $0.isDefaultSelected(running: running) }.reduce(Int64(0)) { $0 + $1.bytes }
        let review = result.items.filter { $0.safety == .review }.reduce(Int64(0)) { $0 + $1.bytes }
        let took = result.duration.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated))
        lines.append("")
        lines.append(tr("✓ 建议清理（应用里默认勾选）：\(formatBytes(ticked))"))
        lines.append(tr("不建议清理：\(formatBytes(review))"))
        lines.append(hasFullDiskAccess
            ? tr("完全磁盘访问权限：有")
            : tr("完全磁盘访问权限：没有。~/Library/Containers 里的应用数据扫不到；在\"系统设置 › 隐私与安全性 › 完全磁盘访问权限\"里给你的终端打开"))
        lines.append(tr("扫描用时：\(took)"))
        lines.append(tr("这只是扫描，没有改动任何文件。要清理，请打开 Mac瘦身。"))
        return lines.joined(separator: "\n")
    }
}
