import Foundation

/// "系统数据"是系统设置里的杂项分类：不属于应用、文稿、照片的都算进去。这里把它拆开量，
/// 每一部分说清楚是什么、能不能清。
public struct SystemDataPart: Identifiable, Hashable, Sendable {
    public enum Verdict: Sendable {
        /// 可以在 Deep Clean 里清（按钮在页面上）。
        case removable
        /// 是有用的数据，不建议整个删。
        case keep
        /// 系统锁着，任何应用都删不了。
        case locked
    }

    public struct NamedSize: Hashable, Sendable {
        public var name: String
        public var bytes: Int64
    }

    public var id: String
    public var title: String
    /// nil：没权限读。
    public var bytes: Int64?
    public var explanation: String
    public var verdict: Verdict
    /// 占得最多的几个（名字已经换成人能看懂的）。
    public var top: [NamedSize]
}

public struct SystemDataScanner: Sendable {
    let home: URL
    let installedApps: [InstalledApp]
    let assetsDir: URL
    let vmDir: URL
    let tempDirs: [URL]
    /// 用来跑 `diskutil info`；nil（测试家目录）时不读启动卷。
    let runner: (any CommandRunning)?

    public init(home: URL, installedApps: [InstalledApp],
                assetsDir: URL = URL(filePath: "/System/Library/AssetsV2", directoryHint: .isDirectory),
                vmDir: URL = URL(filePath: "/private/var/vm", directoryHint: .isDirectory),
                tempDirs: [URL] = SystemDataScanner.userTempDirs(),
                runner: (any CommandRunning)? = nil) {
        self.home = home
        self.runner = runner
        self.installedApps = installedApps
        self.assetsDir = assetsDir
        self.vmDir = vmDir
        self.tempDirs = tempDirs
    }

    public static func userTempDirs() -> [URL] {
        [_CS_DARWIN_USER_CACHE_DIR, _CS_DARWIN_USER_TEMP_DIR].compactMap { name in
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            guard confstr(name, &buffer, buffer.count) > 0 else { return nil }
            return URL(filePath: String(cString: buffer), directoryHint: .isDirectory)
        }
    }

    /// AssetsV2 里属于 Apple 智能 / Siri / 听写 / 翻译的资源（UAF 是 Apple 的统一 AI 资源框架）。
    static let aiAssetMarkers = ["UAF", "Siri", "Generative", "Translation", "Speech", "ASR", "TTS", "Voice",
                                 "ModelCatalog", "Intelligence", "Trial"]

    /// 常见文件夹名 → 中文名。
    static let friendlyNames: [String: String] = [
        "LarkShell": tr("飞书"), "Lark": tr("飞书"), "Google": tr("Chrome 等 Google 应用"), "JetBrains": "JetBrains IDE",
        "Code": "VS Code", "Sogou": tr("搜狗输入法"), "com.tencent.xinWeChat": tr("微信"), "Claude": "Claude",
        "orca": "Orca", "Zed": "Zed", "obsidian": "Obsidian", "Codex": "Codex", "Antigravity": "Antigravity",
        "com.baidu.BaiduNetdisk-mac": tr("百度网盘"), "Caches": tr("缓存"), "Slack": "Slack", "discord": "Discord",
        "Microsoft": tr("Microsoft 应用"), "Firefox": "Firefox", "zoom.us": "Zoom",
    ]

    func friendly(_ name: String) -> String {
        if let n = Self.friendlyNames[name] { return n }
        let lower = name.lowercased()
        // 沙盒容器的名字常是 bundle ID 或 "TEAMID.bundleID"
        if let app = installedApps.first(where: { lower == $0.bundleID.lowercased() || lower.hasSuffix("." + $0.bundleID.lowercased()) }) {
            return app.name
        }
        if lower.hasPrefix("com.apple.") || lower.contains(".com.apple.") { return tr("系统组件") }
        return name
    }

    /// 文件夹里各子项的大小，同名（换成中文名后）合并，取最大的几个。
    func top(of dirs: [URL], limit: Int = 6) async -> (total: Int64?, top: [SystemDataPart.NamedSize]) {
        var children: [URL] = []
        var readable = false
        for dir in dirs {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { continue }
            readable = true
            children += names.filter { $0 != ".DS_Store" }.map { dir.appending(path: $0, directoryHint: .inferFromPath) }
        }
        guard readable else { return (nil, []) }
        let sizes = await withTaskGroup(of: (String, Int64).self) { group in
            for url in children {
                group.addTask { (url.lastPathComponent, DiskUsage.allocatedSize(of: url).bytes) }
            }
            var all: [(String, Int64)] = []
            for await s in group { all.append(s) }
            return all
        }
        var merged: [String: Int64] = [:]
        for (name, bytes) in sizes { merged[friendly(name), default: 0] += bytes }
        let total = merged.values.reduce(0, +)
        let top = merged.filter { $0.value > 0 }.sorted { $0.value > $1.value }.prefix(limit)
            .map { SystemDataPart.NamedSize(name: $0.key, bytes: $0.value) }
        return (total, Array(top))
    }

    func size(_ urls: [URL]) -> Int64? {
        let existing = urls.filter(FileSystem.lexists)
        guard !existing.isEmpty else { return nil }
        return existing.reduce(0) { $0 + DiskUsage.allocatedSize(of: $1).bytes }
    }

    public func measure() async -> [SystemDataPart] {
        let library = home.appending(path: "Library", directoryHint: .isDirectory)
        async let appData = top(of: [library.appending(path: "Application Support", directoryHint: .isDirectory)])
        async let containers = top(of: [library.appending(path: "Containers", directoryHint: .isDirectory),
                                        library.appending(path: "Group Containers", directoryHint: .isDirectory)])

        // AssetsV2：模拟器系统、macOS 更新包、其余是 Siri / 听写 / 翻译 / Apple 智能等语言和模型资源。
        let assetNames = (try? FileManager.default.contentsOfDirectory(atPath: assetsDir.path)) ?? []
        func assets(_ include: (String) -> Bool) -> [URL] {
            assetNames.filter(include).map { assetsDir.appending(path: $0, directoryHint: .isDirectory) }
        }
        // 模拟器系统不在这里算：页面上方单独列出，可以一键删。
        let update = size(assets { $0.contains("MacSoftwareUpdate") })
        let isAI = { (name: String) in Self.aiAssetMarkers.contains { name.localizedCaseInsensitiveContains($0) } }
        let ai = size(assets(isAI))
        let apple = size(assets { !isAI($0) && !$0.contains("SimulatorRuntime") && !$0.contains("MacSoftwareUpdate") })

        let vm = size(((try? FileManager.default.contentsOfDirectory(atPath: vmDir.path)) ?? [])
            .map { vmDir.appending(path: $0, directoryHint: .notDirectory) })
        let temp = size(tempDirs)
        let devDirs = [".local", ".npm", ".cargo", ".rustup", ".gradle", ".m2", ".docker", ".ollama", ".conda",
                       "miniconda3", "anaconda3", ".pyenv", ".cache", ".bun", ".deno", ".nvm", ".volta"]
            .map { home.appending(path: $0, directoryHint: .isDirectory) }
        let dev = size(devDirs)

        let (appTotal, appTop) = await appData
        let (boxTotal, boxTop) = await containers
        var parts: [SystemDataPart] = [
            SystemDataPart(id: "appData", title: tr("应用数据"), bytes: appTotal,
                           explanation: tr("各应用自己的数据：聊天记录、设置、索引、下载的模型。能清的缓存已经在\"智能扫描\"里列出来了"),
                           verdict: .keep, top: appTop),
            SystemDataPart(id: "containers", title: tr("沙盒应用数据"), bytes: boxTotal,
                           explanation: boxTotal == nil ? tr("需要完全磁盘访问权限才能看")
                               : tr("微信等 App Store 应用的全部数据（聊天记录、文件）。要清就在那个应用自己的\"存储空间\"设置里清"),
                           verdict: .keep, top: boxTop),
        ]
        if let ai {
            parts.append(SystemDataPart(id: "appleAI", title: tr("Apple 智能、Siri、听写和翻译的模型"), bytes: ai,
                                        explanation: tr("系统下载的 AI 模型，受系统完整性保护（SIP），任何应用都删不了。关掉这些功能后，macOS 会在需要空间时自己删"),
                                        verdict: .locked, top: []))
        }
        if let apple {
            parts.append(SystemDataPart(id: "appleAssets", title: tr("字体、词典等系统资源"), bytes: apple,
                                        explanation: tr("macOS 按需下载的字体、词典、语言数据等，受系统保护，系统自己管理"),
                                        verdict: .locked, top: []))
        }
        if let update {
            parts.append(SystemDataPart(id: "macUpdate", title: tr("macOS 更新安装包"), bytes: update,
                                        explanation: tr("系统在后台下载好、还没装的更新。装好更新后会自动删除"),
                                        verdict: .locked, top: []))
        }
        if let preboot = await prebootBytes() {
            parts.append(SystemDataPart(id: "preboot", title: tr("启动文件和待安装的系统更新"), bytes: preboot,
                                        explanation: tr("开机要用的系统文件，加上已经下载、等着安装的 macOS 更新。装完更新并重启后会变小"),
                                        verdict: .locked, top: []))
        }
        if let vm {
            parts.append(SystemDataPart(id: "vm", title: tr("睡眠镜像和虚拟内存"), bytes: vm,
                                        explanation: tr("合盖休眠和内存不够时用的，系统自己管理，不能删"), verdict: .locked, top: []))
        }
        if let temp {
            parts.append(SystemDataPart(id: "temp", title: tr("临时文件"), bytes: temp,
                                        explanation: tr("系统和应用的临时文件，重启后系统会清掉一部分"), verdict: .keep, top: []))
        }
        if let dev {
            parts.append(SystemDataPart(id: "devTools", title: tr("命令行工具和开发环境"), bytes: dev,
                                        explanation: tr("pip、uv、npm 等工具装的东西。其中的缓存在\"开发者垃圾\"里"), verdict: .keep, top: []))
        }
        return parts
    }
}

extension SystemDataScanner {
    /// 启动卷（Preboot）已用空间。
    func prebootBytes() async -> Int64? {
        guard let runner,
              let out = try? await runner.run(ShellCommand(executable: "/usr/sbin/diskutil",
                                                           arguments: ["info", "-plist", "/System/Volumes/Preboot"])),
              out.status == 0,
              let plist = try? PropertyListSerialization.propertyList(from: out.stdout, format: nil) as? [String: Any],
              let used = (plist["CapacityInUse"] as? NSNumber)?.int64Value else { return nil }
        return used
    }
}

/// 每次打开"系统数据"页记一笔，下次告诉用户"比上次多了多少、是谁涨的"。
public struct SystemDataHistory: Sendable {
    public struct Change: Equatable, Sendable {
        public struct Grower: Equatable, Sendable {
            public var title: String
            public var bytes: Int64
        }
        public var since: Date
        public var total: Int64
        /// 涨得最多的在前，只列涨了的。
        public var growers: [Grower]
    }

    private struct Snapshot: Codable {
        var date: Date
        var parts: [String: Int64]
    }

    let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func defaultURL(home: URL) -> URL {
        home.appending(path: "Library/Application Support/Deep Clean/system-data.json", directoryHint: .notDirectory)
    }

    /// 记下这次的大小；和最近一次至少一小时前的记录比较。第一次（或没有够早的记录）返回 nil。
    @discardableResult
    public func record(_ parts: [String: Int64], titles: [String: String], now: Date = Date()) throws -> Change? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var snapshots = (try? decoder.decode([Snapshot].self, from: Data(contentsOf: fileURL))) ?? []
        let previous = snapshots.last { now.timeIntervalSince($0.date) >= 3600 }

        if let last = snapshots.last, now.timeIntervalSince(last.date) < 3600 {
            snapshots[snapshots.count - 1] = Snapshot(date: last.date, parts: parts)
        } else {
            snapshots.append(Snapshot(date: now, parts: parts))
        }
        snapshots = Array(snapshots.suffix(90))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(snapshots).write(to: fileURL, options: .atomic)

        guard let previous else { return nil }
        let shared = Set(parts.keys).intersection(previous.parts.keys)
        let total = shared.reduce(Int64(0)) { $0 + parts[$1]! - previous.parts[$1]! }
        let growers = shared.map { Change.Grower(title: titles[$0] ?? $0, bytes: parts[$0]! - previous.parts[$0]!) }
            .filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        return Change(since: previous.date, total: total, growers: growers)
    }
}
