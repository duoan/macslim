import Foundation

/// 一条"写成数据"的清理规则。以后加规则，就是往 `BuiltInRules.all` 里加一条。
public struct StaticRule: Sendable {
    public enum Target: Sendable {
        /// 删匹配到的路径本身。
        case matched
        /// 删匹配到的文件夹里的内容，文件夹本身留着。
        case contents
    }

    public var id: String
    public var title: String
    public var category: CleanCategory
    public var safety: Safety
    public var patterns: [String]
    public var target: Target
    public var ownerBundleIDs: [String]
    public var consequence: String

    public init(id: String, title: String, category: CleanCategory, safety: Safety, patterns: [String],
                target: Target, ownerBundleIDs: [String], consequence: String) {
        self.id = id
        self.title = title
        self.category = category
        self.safety = safety
        self.patterns = patterns
        self.target = target
        self.ownerBundleIDs = ownerBundleIDs
        self.consequence = consequence
    }
}

/// 每条规则最多产出一个 CleanItem，paths = 所有匹配到的路径。
public struct StaticRuleProvider: ItemProvider {
    public let id = "static"
    private let rules: [StaticRule]

    public init(rules: [StaticRule]) {
        self.rules = rules
    }

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        var items: [CleanItem] = []
        for rule in rules {
            var found: [URL] = []
            for pattern in rule.patterns {
                for match in PathPattern.expand(pattern, home: env.home) {
                    switch rule.target {
                    case .matched:
                        found.append(match)
                    case .contents:
                        guard FileSystem.isRealDirectory(match) else { continue }
                        let names = (try? FileManager.default.contentsOfDirectory(atPath: match.path)) ?? []
                        found += names.sorted().map { match.appending(path: $0, directoryHint: .inferFromPath) }
                    }
                }
            }
            var seen = Set<String>()
            let unique = found.filter { seen.insert($0.path).inserted }
            guard !unique.isEmpty else { continue }
            var item = CleanItem(ruleID: rule.id, title: rule.title, category: rule.category, safety: rule.safety,
                                 action: .trash, paths: unique, ownerBundleIDs: rule.ownerBundleIDs,
                                 consequence: rule.consequence)
            Self.advise(&item, env: env)
            items.append(item)
        }
        return ProviderOutput(items: items, softPaths: [])
    }

    /// 有些规则的建议取决于现在的情况，在这里替用户决定。
    static func advise(_ item: inout CleanItem, env: ScanEnvironment) {
        switch item.ruleID {
        case "claude.vmBundles":
            let used = item.paths.compactMap(Verdict.newestModification).max()
            (item.safety, item.consequence) = Verdict.byRecentUse(
                used, now: env.now, withinDays: 14,
                inUse: { tr("\(Verdict.ago($0))还在用（Claude 本地任务的虚拟机），删了下次用要重新下载") },
                idle: { $0.map { tr("已经 \($0) 天没用了，需要时 Claude 会重新下载") } ?? tr("需要时 Claude 会重新下载") })
        case "chrome.onDeviceModel":
            if ChromeOnDeviceAI(home: env.home).isDisabled {
                item.safety = .safe
                item.consequence = tr("Chrome 里已经关掉端侧 AI，删了不会再下载回来")
            } else {
                item.safety = .review
                item.consequence = tr("只删文件 Chrome 会自动再下载回来。到\"系统数据\"页一键关掉，才能真正腾出空间")
            }
        default:
            break
        }
    }
}

/// 设计 §9 的静态规则。
public enum BuiltInRules {
    private static let chrome = "~/Library/Application Support/Google/Chrome"
    private static let chromeID = ["com.google.Chrome"]
    private static let xcodeID = ["com.apple.dt.Xcode"]
    private static let redownload = tr("按需重新下载")

    public static let all: [StaticRule] = [
        StaticRule(id: "chrome.serviceWorker", title: tr("Chrome · 网站离线数据"), category: .browser, safety: .safe,
                   patterns: ["\(chrome)/*/Service Worker/CacheStorage", "\(chrome)/*/Service Worker/ScriptCache"],
                   target: .matched, ownerBundleIDs: chromeID, consequence: tr("网站会重新下载离线数据")),
        StaticRule(id: "chrome.cache", title: tr("Chrome · 网页缓存"), category: .browser, safety: .safe,
                   patterns: ["\(chrome)/*/Cache", "\(chrome)/*/Code Cache", "\(chrome)/*/GPUCache",
                              "~/Library/Caches/Google/Chrome/*/Cache", "~/Library/Caches/Google/Chrome/*/Code Cache"],
                   target: .matched, ownerBundleIDs: chromeID, consequence: tr("网页会重新缓存，首次打开稍慢")),
        StaticRule(id: "chrome.onDeviceModel", title: tr("Chrome · 端侧 AI 模型"), category: .browser, safety: .review,
                   patterns: ["\(chrome)/OptGuideOnDeviceModel"],
                   target: .matched, ownerBundleIDs: chromeID, consequence: tr("Chrome 会自动重新下载")),
        StaticRule(id: "claude.vmBundles", title: tr("Claude 虚拟机镜像"), category: .apps, safety: .review,
                   patterns: ["~/Library/Application Support/Claude/vm_bundles"],
                   target: .matched, ownerBundleIDs: ["com.anthropic.claudefordesktop"],
                   consequence: tr("用到本地 agent 时会重新下载")),
        StaticRule(id: "mail.downloads", title: tr("邮件 · 打开过的附件副本"), category: .apps, safety: .safe,
                   patterns: ["~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"],
                   target: .contents, ownerBundleIDs: ["com.apple.mail"],
                   consequence: tr("在邮件里点开附件时存的副本，附件本身还在邮件里，邮件不受影响")),
        StaticRule(id: "podcasts.downloads", title: tr("播客 · 下载的节目"), category: .apps, safety: .safe,
                   patterns: ["~/Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Library/Cache/*.mp3",
                              "~/Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Library/Cache/*.m4a"],
                   target: .matched, ownerBundleIDs: ["com.apple.podcasts"],
                   consequence: tr("想再听时播客会重新下载，订阅不受影响")),
        StaticRule(id: "vscode.shipIt", title: tr("VS Code 更新包"), category: .apps, safety: .safe,
                   patterns: ["~/Library/Caches/com.microsoft.VSCode.ShipIt"],
                   target: .matched, ownerBundleIDs: ["com.microsoft.VSCode"], consequence: tr("下次更新时会重新下载")),
        StaticRule(id: "lark.updates", title: tr("飞书更新包"), category: .apps, safety: .safe,
                   patterns: ["~/Library/Application Support/LarkShell/update/update.noindex",
                              "~/Library/Application Support/LarkShell/update/update_downloading"],
                   target: .matched, ownerBundleIDs: ["com.electron.lark"], consequence: tr("飞书会在需要时重新下载更新")),
        StaticRule(id: "xcode.derivedData", title: tr("Xcode 编译缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Developer/Xcode/DerivedData"],
                   target: .contents, ownerBundleIDs: xcodeID, consequence: tr("下次编译会慢一些")),
        StaticRule(id: "xcode.archives", title: tr("Xcode 归档"), category: .developer, safety: .review,
                   patterns: ["~/Library/Developer/Xcode/Archives"],
                   target: .contents, ownerBundleIDs: xcodeID, consequence: tr("删了就不能再从这些归档导出或重新上传 App")),
        StaticRule(id: "simulator.caches", title: tr("模拟器缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Developer/CoreSimulator/Caches"],
                   target: .contents, ownerBundleIDs: ["com.apple.iphonesimulator"], consequence: tr("会自动重建")),
        StaticRule(id: "npm.cache", title: tr("npm 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.npm/_cacache"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "pip.cache", title: tr("pip 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/pip"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "uv.cache", title: tr("uv 缓存（Python）"), category: .developer, safety: .safe,
                   patterns: ["~/.cache/uv"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "homebrew.cache", title: tr("Homebrew 下载缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/Homebrew"], target: .contents, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "user.logs", title: tr("用户日志"), category: .logs, safety: .safe,
                   patterns: ["~/Library/Logs/*"], target: .matched, ownerBundleIDs: [], consequence: tr("只删日志，不影响应用")),
    ]
}
