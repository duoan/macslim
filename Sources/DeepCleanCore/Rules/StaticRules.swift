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
        StaticRule(id: "mail.downloads", title: tr("邮件 · 打开过的附件副本"), category: .apps, safety: .review,
                   patterns: ["~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"],
                   target: .contents, ownerBundleIDs: ["com.apple.mail"],
                   consequence: tr("在邮件里点开附件时存的副本，附件本身还在邮件里。但打开附件改过再存的，改过的版本只在这里")),
        StaticRule(id: "podcasts.downloads", title: tr("播客 · 下载的节目"), category: .apps, safety: .safe,
                   patterns: ["mp3", "m4a", "mp4", "m4v", "mov"].map {
                       "~/Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Library/Cache/*.\($0)"
                   },
                   target: .matched, ownerBundleIDs: ["com.apple.podcasts"],
                   consequence: tr("想再听时播客会重新下载，订阅不受影响")),
        StaticRule(id: "messages.attachments", title: tr("信息 · 收发过的图片、视频和文件"), category: .apps, safety: .review,
                   patterns: ["~/Library/Messages/Attachments"],
                   target: .contents, ownerBundleIDs: ["com.apple.MobileSMS"],
                   consequence: tr("聊天记录还在，但这台 Mac 上的这些附件会显示为丢失。iPhone 上的不受影响")),
        StaticRule(id: "messages.previews", title: tr("信息 · 预览缩略图"), category: .apps, safety: .safe,
                   patterns: ["~/Library/Messages/Caches"],
                   target: .contents, ownerBundleIDs: ["com.apple.MobileSMS"],
                   consequence: tr("打开聊天时会重新生成")),
        StaticRule(id: "music.appleMusicDownloads", title: tr("音乐 · Apple Music 离线下载的歌"), category: .apps, safety: .review,
                   patterns: ["~/Music/Music/Media.localized/Apple Music", "~/Music/iTunes/iTunes Media/Apple Music"],
                   target: .contents, ownerBundleIDs: ["com.apple.Music"],
                   consequence: tr("订阅 Apple Music 期间可以重新下载；没网时就听不了这些歌了。你自己导入的歌不在这里")),
        StaticRule(id: "music.previousLibraries", title: tr("音乐 · 旧资料库备份"), category: .apps, safety: .safe,
                   patterns: ["~/Music/iTunes/Previous iTunes Libraries", "~/Music/Music/Previous Libraries"],
                   target: .contents, ownerBundleIDs: ["com.apple.Music"],
                   consequence: tr("升级时自动留下的旧资料库副本，现在用的资料库不受影响")),
        StaticRule(id: "music.oldIOSApps", title: tr("iTunes 同步过的旧 iOS 应用安装包"), category: .apps, safety: .safe,
                   patterns: ["~/Music/iTunes/iTunes Media/Mobile Applications", "~/Music/iTunes/Mobile Applications"],
                   target: .contents, ownerBundleIDs: ["com.apple.Music"],
                   consequence: tr("现在的 Mac 已经不用它们给 iPhone 装应用了")),
        StaticRule(id: "ios.firmware", title: tr("iPhone、iPad 系统更新包"), category: .apps, safety: .safe,
                   patterns: ["iPhone", "iPad", "iPod"].map { "~/Library/iTunes/\($0) Software Updates/*.ipsw" },
                   target: .matched, ownerBundleIDs: [],
                   consequence: tr("更新或恢复设备时会重新下载")),
        StaticRule(id: "ios.backups", title: tr("iPhone、iPad 本地备份"), category: .apps, safety: .review,
                   patterns: ["~/Library/Application Support/MobileSync/Backup"],
                   target: .contents, ownerBundleIDs: [],
                   consequence: tr("没开 iCloud 云备份的话，这可能是设备唯一的备份。下次连接 Mac 时可以重新备份")),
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
        StaticRule(id: "dev.yarn", title: tr("Yarn 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/Yarn"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.yarnBerry", title: tr("Yarn 全局缓存（Yarn 2 以上）"), category: .developer, safety: .review,
                   patterns: ["~/.yarn/berry/cache"], target: .matched, ownerBundleIDs: [],
                   consequence: tr("用 Plug'n'Play 的项目直接从这里加载依赖，删了以后要在每个项目里重新 yarn install")),
        StaticRule(id: "dev.pnpm", title: tr("pnpm 仓库"), category: .developer, safety: .safe,
                   patterns: ["~/Library/pnpm/store", "~/.pnpm-store", "~/.local/share/pnpm/store", "~/Library/Caches/pnpm"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.bun", title: tr("Bun 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.bun/install/cache"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.deno", title: tr("Deno 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/deno/remote", "~/Library/Caches/deno/npm", "~/Library/Caches/deno/deps",
                              "~/Library/Caches/deno/gen", "~/Library/Caches/deno/registries"],
                   target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.corepack", title: tr("Corepack 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.cache/node/corepack"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.nodeGyp", title: tr("node-gyp 头文件"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/node-gyp", "~/.node-gyp", "~/.cache/node-gyp"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.electron", title: tr("Electron 下载缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/electron", "~/Library/Caches/electron-builder", "~/.cache/electron"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.typescript", title: tr("TypeScript 类型缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/typescript", "~/.cache/typescript"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.playwright", title: tr("Playwright 浏览器"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/ms-playwright/chromium*", "~/Library/Caches/ms-playwright/firefox*",
                              "~/Library/Caches/ms-playwright/webkit*", "~/Library/Caches/ms-playwright/ffmpeg*"],
                   target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.puppeteer", title: tr("Puppeteer 浏览器"), category: .developer, safety: .safe,
                   patterns: ["~/.cache/puppeteer"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.goBuild", title: tr("Go 编译缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/go-build"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.goMod", title: tr("Go 模块下载缓存"), category: .developer, safety: .safe,
                   patterns: ["~/go/pkg/mod/cache/download"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.cargo", title: tr("Rust（Cargo）下载缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.cargo/registry/cache", "~/.cargo/registry/src", "~/.cargo/git/checkouts"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.gradle", title: tr("Gradle 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.gradle/caches", "~/.gradle/wrapper/dists", "~/.gradle/daemon"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.maven", title: tr("Maven 本地仓库"), category: .developer, safety: .review,
                   patterns: ["~/.m2/repository"], target: .matched, ownerBundleIDs: [],
                   consequence: tr("大部分能重新下载；但 mvn install 装的自己的模块、手动装进来的 jar（比如数据库驱动）只在这里")),
        StaticRule(id: "dev.ivy", title: tr("Ivy / sbt / Coursier 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.ivy2/cache", "~/.sbt/boot", "~/Library/Caches/Coursier"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.cocoapods", title: tr("CocoaPods 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/CocoaPods"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.carthage", title: tr("Carthage 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/org.carthage.CarthageKit"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.swiftpm", title: tr("Swift Package Manager 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/org.swift.swiftpm"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.poetry", title: tr("Poetry 缓存（Python）"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/pypoetry"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.pdm", title: tr("PDM 缓存（Python）"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/pdm"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.pipenv", title: tr("Pipenv 缓存（Python）"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/pipenv"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.condaUser", title: tr("conda 用户包缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.conda/pkgs"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.preCommit", title: tr("pre-commit 环境"), category: .developer, safety: .safe,
                   patterns: ["~/.cache/pre-commit"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.composer", title: tr("Composer 缓存（PHP）"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/composer", "~/.composer/cache"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.bundler", title: tr("Bundler / RubyGems 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.bundle/cache", "~/.gem/specs"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.nuget", title: tr("NuGet 包缓存（.NET）"), category: .developer, safety: .safe,
                   patterns: ["~/.nuget/packages", "~/.local/share/NuGet"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.pub", title: tr("Dart / Flutter 包缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.pub-cache/hosted"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.cpan", title: tr("CPAN 下载和编译目录（Perl）"), category: .developer, safety: .safe,
                   patterns: ["~/.cpan/build", "~/.cpan/sources"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.android", title: tr("Android 构建缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.android/cache", "~/.android/build-cache"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.lima", title: tr("Lima / Colima 镜像下载缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/lima", "~/Library/Caches/colima"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.tart", title: tr("Tart 镜像缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.tart/cache"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.mise", title: tr("mise 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Caches/mise"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.xctestDevices", title: tr("Xcode 测试用模拟器"), category: .developer, safety: .safe,
                   patterns: ["~/Library/Developer/XCTestDevices"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        StaticRule(id: "dev.bazel", title: tr("Bazel 缓存"), category: .developer, safety: .safe,
                   patterns: ["~/.cache/bazel"], target: .matched, ownerBundleIDs: [], consequence: redownload),
        // JetBrains 的日志按版本分文件夹，旧版本的归 JetBrains 规则（"旧版本数据"）。整个 JetBrains 文件夹里有被认领的，
        // Scanner 就整个不给：再按版本文件夹列一遍，正在用的版本、Toolbox 的日志和别的应用的一样是用户日志，
        // 有没有旧版本都照样给。没有被认领的时候整个文件夹先认领，这些就重叠掉了
        StaticRule(id: "user.logs", title: tr("用户日志"), category: .logs, safety: .safe,
                   patterns: ["~/Library/Logs/*", "~/Library/Logs/JetBrains/*"], target: .matched, ownerBundleIDs: [],
                   consequence: tr("只删日志，不影响应用")),
    ]
}
