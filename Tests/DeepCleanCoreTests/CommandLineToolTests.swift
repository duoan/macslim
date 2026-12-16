import Foundation
import Testing
@testable import DeepCleanCore

/// 命令行工具 macslim：只扫描、只输出，不改动任何文件。
@Suite struct CommandLineToolTests {
    @Test func parsesArguments() {
        #expect(CommandLineTool.parse([]) == .scan(paths: false))
        #expect(CommandLineTool.parse(["--paths"]) == .scan(paths: true))
        #expect(CommandLineTool.parse(["-p"]) == .scan(paths: true))
        #expect(CommandLineTool.parse(["--help"]) == .help)
        #expect(CommandLineTool.parse(["-h"]) == .help)
        #expect(CommandLineTool.parse(["--version"]) == .version)
        #expect(CommandLineTool.parse(["-v"]) == .version)
        // 不认识的参数（比如以为能删东西的 --clean）：不扫描，告诉用户怎么用
        #expect(CommandLineTool.parse(["--clean"]) == .invalid("--clean"))
        #expect(CommandLineTool.parse(["--paths", "x"]) == .invalid("x"))
    }

    /// Homebrew 把 /opt/homebrew/bin/macslim 链接到 MacSlim.app/Contents/Helpers/macslim：
    /// 顺着链接找到应用，翻译和版本号都从应用里取。
    @Test func findsTheAppItShipsIn() throws {
        let h = try TempHome()
        try h.file("Applications/MacSlim.app/Contents/Helpers/macslim")
        try FileManager.default.createDirectory(at: h.url("bin"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: h.url("bin/macslim"),
                                                   withDestinationURL: h.url("Applications/MacSlim.app/Contents/Helpers/macslim"))
        let app = try #require(CommandLineTool.appBundle(containing: h.url("bin/macslim")))
        #expect(app.resolvingSymlinksInPath().path == h.url("Applications/MacSlim.app").resolvingSymlinksInPath().path)
        // swift run 的时候不在应用里
        try h.file(".build/release/macslim")
        #expect(CommandLineTool.appBundle(containing: h.url(".build/release/macslim")) == nil)
    }

    private func result(_ h: TempHome) -> ScanResult {
        let xcode = CleanItem(ruleID: "xcode.derivedData", title: "Xcode 编译缓存", category: .developer, safety: .safe,
                              action: .trash, paths: [h.url("Library/Developer/Xcode/DerivedData/A")], bytes: 7_000_000_000,
                              consequence: "")
        let maven = CleanItem(ruleID: "dev.maven", title: "Maven 本地仓库", category: .developer, safety: .review,
                              action: .trash, paths: [h.url(".m2/repository")], bytes: 1_000_000_000, consequence: "")
        let docker = CleanItem(ruleID: "docker.buildCache", title: "Docker 构建缓存", category: .developer, safety: .safe,
                               action: .run(ShellCommand(executable: "/usr/local/bin/docker", arguments: ["builder", "prune"])),
                               paths: [], bytes: 800_000_000, consequence: "")
        let chrome = CleanItem(ruleID: "chrome.cache", title: "Chrome · 网页缓存", category: .browser, safety: .safe,
                               action: .trash, paths: [h.url("Library/Caches/Google/Chrome/Default/Cache")], bytes: 2_000_000_000,
                               ownerBundleIDs: ["com.google.Chrome"], consequence: "")
        return ScanResult(items: [xcode, maven, docker, chrome], skipped: [], softPaths: [], duration: .milliseconds(1200))
    }

    @Test func reportMarksWhatTheAppWouldTick() throws {
        let h = try TempHome()
        let text = CommandLineTool.report(result(h), home: h.root, running: ["com.google.Chrome"],
                                          showPaths: false, hasFullDiskAccess: true)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.contains { $0.hasPrefix("  ✓") && $0.contains("Xcode 编译缓存") })
        #expect(lines.contains { $0.hasPrefix("   ") && $0.contains("Maven 本地仓库") && $0.contains("不建议清理") })
        #expect(lines.contains { $0.contains("Docker 构建缓存") && $0.contains("不能恢复") })
        // Chrome 开着：应用里不会勾，这里也不打勾，并说要先退出
        #expect(lines.contains { $0.hasPrefix("   ") && $0.contains("Chrome · 网页缓存") && $0.contains("需先退出") })
        #expect(!text.contains(h.root.path))
        #expect(text.contains("没有改动任何文件"))
    }

    /// --paths 列出每个路径，家目录写成 ~，贴到 issue 里不会带出用户名。
    @Test func pathsAreShownRelativeToHome() throws {
        let h = try TempHome()
        let text = CommandLineTool.report(result(h), home: h.root, running: [], showPaths: true, hasFullDiskAccess: false)
        #expect(text.contains("~/Library/Developer/Xcode/DerivedData/A"))
        #expect(!text.contains(h.root.path))
        #expect(text.contains("完全磁盘访问权限"))
    }

    /// --paths 显示的是会被移到废纸篓的那个路径：符号链接是它自己，不是它指向的地方（可能是"文稿"里的论文）。
    @Test func pathsShowTheSymlinkNotItsTarget() throws {
        let h = try TempHome()
        let link = try h.symlink("Library/Caches/thesis-link", to: try h.dir("Documents/Thesis"))
        let item = CleanItem(ruleID: "caches.other", title: "x", category: .systemCache, safety: .safe, action: .trash,
                             paths: [link], bytes: 4096, consequence: "")
        let result = ScanResult(items: [item], skipped: [], softPaths: [], duration: .zero)
        let text = CommandLineTool.report(result, home: h.root, running: [], showPaths: true, hasFullDiskAccess: true)
        #expect(text.contains("~/Library/Caches/thesis-link"))
        #expect(!text.contains("Documents/Thesis"))
        // 家目录换一种写法传进来（/var/… 和 /private/var/…）：照样缩成 ~
        let otherHome = URL(filePath: otherSpelling(of: h.root.path), directoryHint: .isDirectory)
        let other = CommandLineTool.report(result, home: otherHome, running: [], showPaths: true, hasFullDiskAccess: true)
        #expect(other.contains("~/Library/Caches/thesis-link"))
        #expect(!other.contains(h.root.path))
    }
}

@Suite struct CommandLineFixtureTests {
    /// 设置了 DEEPCLEAN_HOME 的话，命令行和应用一样只扫那个假家目录，不扫真的家目录。
    @Test func scansTheTestHomeWhenSet() throws {
        let h = try TempHome()
        let setup = CommandLineTool.scanSetup(processEnvironment: ["DEEPCLEAN_HOME": h.root.path])
        #expect(setup.env.home.resolvingSymlinksInPath() == h.root.resolvingSymlinksInPath())
        #expect(setup.env.applicationsDirs.allSatisfy { $0.path.hasPrefix(setup.env.home.path) })
    }
}
