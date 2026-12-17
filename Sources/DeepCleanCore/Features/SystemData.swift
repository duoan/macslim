import Foundation

/// "系统数据"是系统设置里的杂项分类：不属于应用、文稿、照片的都算进去。这里把它拆开量，
/// 每一部分说清楚是什么、能不能清。
public struct SystemDataPart: Identifiable, Hashable, Sendable {
    public enum Verdict: Sendable {
        /// 可以在 MacSlim 里清（按钮在页面上）。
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
    /// 应用数据两部分：各子文件夹量到的大小（减掉别处列出的可清理项时用）。
    var contents: [URL: Int64] = [:]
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
            let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return URL(filePath: path, directoryHint: .isDirectory)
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
        // 和一键瘦身里的规则（ios.backups）叫同一个名字
        "MobileSync": tr("iPhone、iPad 本地备份"),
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

    /// 文件夹里各子项的大小；一个都读不了时返回 nil。
    func childSizes(of dirs: [URL]) async -> [URL: Int64]? {
        var children: [URL] = []
        var readable = false
        for dir in dirs {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { continue }
            readable = true
            children += names.filter { $0 != ".DS_Store" }.map { dir.appending(path: $0, directoryHint: .inferFromPath) }
        }
        guard readable else { return nil }
        return await withTaskGroup(of: (URL, Int64).self) { group in
            for url in children {
                group.addTask { (url, DiskUsage.allocatedSize(of: url).bytes) }
            }
            var all: [URL: Int64] = [:]
            for await (url, bytes) in group { all[url] = bytes }
            return all
        }
    }

    /// 同名（换成中文名后）合并，取最大的几个。
    func summarize(_ sizes: [URL: Int64], limit: Int = 6) -> (total: Int64, top: [SystemDataPart.NamedSize]) {
        var merged: [String: Int64] = [:]
        for (url, bytes) in sizes { merged[friendly(url.lastPathComponent), default: 0] += bytes }
        let total = merged.values.reduce(0, +)
        let top = merged.filter { $0.value > 0 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map { SystemDataPart.NamedSize(name: $0.key, bytes: $0.value) }
        return (total, Array(top))
    }

    /// 应用数据的一部分：没权限读时 bytes 为 nil。
    func appPart(id: String, sizes: [URL: Int64]?) -> SystemDataPart? {
        guard let sizes else { return Self.part(id: id, bytes: nil, top: []) }
        let (total, top) = summarize(sizes)
        var part = Self.part(id: id, bytes: total, top: top)
        part?.contents = sizes
        return part
    }

    /// 上面（应用内缓存、已卸载应用留下的数据）和一键瘦身里已经列出来能清的，从两部分应用数据里减掉：
    /// 同一份东西不能上面说能清，下面又说是"有用的数据"。整个子文件夹都列了就拿掉，只列了里面的一部分就减掉那部分。
    public func excluding(_ listed: [URL], from parts: [SystemDataPart]) -> [SystemDataPart] {
        let removable = Self.outermost(listed.map { Self.key($0) })
        guard !removable.isEmpty else { return parts }
        return parts.map { part in
            guard !part.contents.isEmpty else { return part }
            var sizes: [URL: Int64] = [:]
            for (url, bytes) in part.contents {
                let path = Self.key(url)
                if removable.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { continue }
                let inside = removable.filter { $0.hasPrefix(path + "/") }
                let removed = inside.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: URL(filePath: $1)).bytes }
                sizes[url] = max(0, bytes - removed)
            }
            var copy = part
            (copy.bytes, copy.top) = summarize(sizes)
            copy.contents = sizes
            return copy
        }
    }

    /// 比较用的路径（APFS 默认不分大小写）。
    private static func key(_ url: URL) -> String { url.standardizedFileURL.path.lowercased() }

    /// 去掉重复的、和已经在别的路径里面的，免得同一块减两次。
    private static func outermost(_ paths: [String]) -> [String] {
        var kept: [String] = []
        for path in Set(paths).sorted() where !kept.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            kept.append(path)
        }
        return kept
    }

    static let minimumShownBytes: Int64 = 1_000_000

    /// 页面上列哪些、按什么顺序：不到 1 MB 的不列（比如没下载更新时留下的空文件夹），
    /// 没权限读的照样列（提醒用户授权），大的在前。
    public static func shown(_ parts: [SystemDataPart]) -> [SystemDataPart] {
        parts.filter { ($0.bytes ?? .max) >= minimumShownBytes }.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
    }

    func size(_ urls: [URL]) async -> Int64? {
        let existing = urls.filter(FileSystem.lexists)
        guard !existing.isEmpty else { return nil }
        return existing.reduce(0) { $0 + DiskUsage.allocatedSize(of: $1).bytes }
    }

    public func measure() async -> [SystemDataPart] {
        let library = home.appending(path: "Library", directoryHint: .isDirectory)
        async let appData = childSizes(of: [library.appending(path: "Application Support", directoryHint: .isDirectory)])
        async let containers = childSizes(of: [library.appending(path: "Containers", directoryHint: .isDirectory),
                                               library.appending(path: "Group Containers", directoryHint: .isDirectory)])

        // AssetsV2：模拟器系统、macOS 更新包、其余是 Siri / 听写 / 翻译 / Apple 智能等语言和模型资源。
        let assetNames = (try? FileManager.default.contentsOfDirectory(atPath: assetsDir.path)) ?? []
        func assets(_ include: (String) -> Bool) -> [URL] {
            assetNames.filter(include).map { assetsDir.appending(path: $0, directoryHint: .isDirectory) }
        }
        // 模拟器系统不在这里算：页面上方单独列出，可以一键删。各部分同时量。
        let isAI = { (name: String) in Self.aiAssetMarkers.contains { name.localizedCaseInsensitiveContains($0) } }
        let updateDirs = assets { $0.contains("MacSoftwareUpdate") }
        let aiDirs = assets(isAI)
        let appleDirs = assets { !isAI($0) && !$0.contains("SimulatorRuntime") && !$0.contains("MacSoftwareUpdate") }
        let vmFiles = ((try? FileManager.default.contentsOfDirectory(atPath: vmDir.path)) ?? [])
            .map { vmDir.appending(path: $0, directoryHint: .notDirectory) }
        let devDirs = [".local", ".npm", ".cargo", ".rustup", ".gradle", ".m2", ".docker", ".ollama", ".conda",
                       "miniconda3", "anaconda3", ".pyenv", ".cache", ".bun", ".deno", ".nvm", ".volta"]
            .map { home.appending(path: $0, directoryHint: .isDirectory) }
        async let update = size(updateDirs)
        async let ai = size(aiDirs)
        async let apple = size(appleDirs)
        async let vm = size(vmFiles)
        async let temp = size(tempDirs)
        async let dev = size(devDirs)
        async let preboot = prebootBytes()

        let apps = [appPart(id: "appData", sizes: await appData), appPart(id: "containers", sizes: await containers)]
        let bytes: [(String, Int64?)] = [
            ("appleAI", await ai), ("appleAssets", await apple), ("macUpdate", await update), ("preboot", await preboot),
            ("vm", await vm), ("temp", await temp), ("devTools", await dev),
        ]
        return apps.compactMap { $0 } + bytes.compactMap { Self.part(id: $0.0, bytes: $0.1, top: []) }
    }

    /// 按 id 写好标题和说明。bytes 为 nil（没有这一部分）时返回 nil，只有两类应用数据会显示"没权限读"。
    public static func part(id: String, bytes: Int64?, top: [SystemDataPart.NamedSize]) -> SystemDataPart? {
        func make(_ title: String, _ explanation: String, _ verdict: SystemDataPart.Verdict) -> SystemDataPart {
            SystemDataPart(id: id, title: title, bytes: bytes, explanation: explanation, verdict: verdict, top: top)
        }
        switch id {
        case "appData":
            return make(tr("应用数据"), tr("各应用自己的数据：聊天记录、设置、索引、下载的模型。上面和\"一键瘦身\"里列出来能清的，不算在这里"), .keep)
        case "containers":
            return make(tr("沙盒应用数据"), bytes == nil ? tr("需要完全磁盘访问权限才能看")
                            : tr("微信等 App Store 应用的全部数据（聊天记录、文件）。要清就在那个应用自己的\"存储空间\"设置里清"), .keep)
        default:
            break
        }
        guard bytes != nil else { return nil }
        switch id {
        case "appleAI":
            return make(tr("Apple 智能、Siri、听写和翻译的模型"), tr("系统下载的 AI 模型，受系统完整性保护（SIP），任何应用都删不了。关掉这些功能后，macOS 会在需要空间时自己删"), .locked)
        case "appleAssets":
            return make(tr("字体、词典等系统资源"), tr("macOS 按需下载的字体、词典、语言数据等，受系统保护，系统自己管理"), .locked)
        case "macUpdate":
            return make(tr("macOS 更新安装包"), tr("系统在后台下载好、还没装的更新。装好更新后会自动删除"), .locked)
        case "preboot":
            return make(tr("启动文件和待安装的系统更新"), tr("开机要用的系统文件，加上已经下载、等着安装的 macOS 更新。装完更新并重启后会变小"), .locked)
        case "vm":
            return make(tr("睡眠镜像和虚拟内存"), tr("合盖休眠和内存不够时用的，系统自己管理，不能删"), .locked)
        case "temp":
            return make(tr("临时文件"), tr("系统和应用的临时文件，重启后系统会清掉一部分"), .keep)
        case "devTools":
            return make(tr("命令行工具和开发环境"), tr("pip、uv、npm 等工具装的东西。其中的缓存在\"开发者垃圾\"里"), .keep)
        default:
            return nil
        }
    }
}

/// 系统数据页上方"一键关掉占空间的功能"里列出来能清的东西：应用内缓存、已卸载应用留下的数据（只要建议清的，量好大小），
/// 和 Chrome 端侧 AI 的模型。下面"系统数据里都有什么"不能再把它们算成有用的数据。
public struct SystemDataRemovables: Sendable {
    public var appCaches: [(item: CleanItem, bytes: Int64)]
    public var leftovers: [(item: CleanItem, bytes: Int64)]
    public var chromeModel: URL

    /// 每份东西只算在一行里：已卸载的应用（Discord）整个文件夹算在"已卸载应用留下的数据"里，
    /// 它里面的缓存（discord/Cache）就不再算在"应用内缓存"里。量出来是 0 的不列（清掉以后剩下的空文件夹）。
    public init(appCaches: [CleanItem], leftovers: [CleanItem], chromeModel: URL) {
        func measured(_ items: [CleanItem]) -> [(item: CleanItem, bytes: Int64)] {
            items.filter { $0.safety == .safe }
                .map { ($0, $0.paths.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: $1).bytes }) }
                .filter { $0.1 > 0 }
        }
        let orphans = measured(leftovers)
        let taken = orphans.flatMap(\.item.paths).map(FileSystem.privateFormPath)
        let caches = appCaches.compactMap { item -> CleanItem? in
            var copy = item
            copy.paths = item.paths.filter { url in
                let path = FileSystem.privateFormPath(url)
                return !taken.contains { path == $0 || path.hasPrefix($0 + "/") }
            }
            return copy.paths.isEmpty ? nil : copy
        }
        self.appCaches = measured(caches)
        self.leftovers = orphans
        self.chromeModel = chromeModel
    }

    /// 两行各用哪个 provider（AppDataCachesProvider、UninstalledLeftoversProvider 的 id）。
    public static let appCachesProviderID = "appDataCaches"
    public static let leftoversProviderID = "uninstalledLeftovers"

    /// 用 scanner 里配好的这两个 provider 找（测试家目录里"装没装"只看它自己），走和一键瘦身一样的 Scanner 流程：
    /// 受保护的路径去掉，有读不到的文件夹的只列读得到的部分，按大小量好。两行分开扫：
    /// 同一份东西在两行里都有时，由 init 决定算在哪一行。
    public static func scan(_ scanner: Scanner, env: ScanEnvironment, policy: ProtectionPolicy,
                            chromeModel: URL) async -> SystemDataRemovables {
        async let caches = scanner.only([appCachesProviderID]).scan(env: env, basePolicy: policy)
        async let leftovers = scanner.only([leftoversProviderID]).scan(env: env, basePolicy: policy)
        let (found, orphans) = await (caches.items, leftovers.items)
        return SystemDataRemovables(appCaches: found, leftovers: orphans, chromeModel: chromeModel)
    }

    /// 下面的应用数据里要减掉的：这两行、Chrome 的模型（上面单独一行），加上 extra（一键瘦身里建议清的）。
    public func paths(plus extra: [URL]) -> [URL] {
        (appCaches + leftovers).flatMap(\.item.paths) + [chromeModel] + extra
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
        AppEnvironment.supportDirectory(home: home).appending(path: "system-data.json", directoryHint: .notDirectory)
    }

    /// 最近一次记下的各部分大小（打开页面时先显示它）。
    public func latest() -> [String: Int64]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Snapshot].self, from: Data(contentsOf: fileURL)))?.last?.parts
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
