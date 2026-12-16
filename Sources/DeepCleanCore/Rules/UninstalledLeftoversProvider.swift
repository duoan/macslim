import AppKit
import Foundation

/// 已经卸载的应用留下的数据：沙盒容器、共享容器、设置文件、应用支持文件夹。
/// 只认按 bundle ID 命名的（com.tencent.xinWeChat 这种），而且确认这个应用、它的扩展和登录项都不在了。
public struct UninstalledLeftoversProvider: ItemProvider {
    public let id = "uninstalledLeftovers"
    let minimumBytes: Int64
    let isRegistered: @Sendable (String) -> Bool
    let ownName: String

    /// isRegistered：系统还知道有这个应用（装在别处、Xcode 编出来的都算）。
    public init(minimumBytes: Int64 = 5_000_000, ownName: String = NSUserName(),
                isRegistered: @escaping @Sendable (String) -> Bool = UninstalledLeftoversProvider.launchServicesKnows) {
        self.minimumBytes = minimumBytes
        self.isRegistered = isRegistered
        self.ownName = ownName.lowercased()
    }

    public static func launchServicesKnows(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    static let displayNames: [String: String] = [
        "com.tencent.xinwechat": tr("微信"), "com.microsoft.teams2": "Microsoft Teams",
        "com.pdfeditor.pdfeditormac": "PDFgear", "com.openai.codex": "Codex", "com.duckduckgo.macos": "DuckDuckGo",
        "com.canva.affinity": "Affinity", "com.adobe.growthsdk": "Adobe", "com.adobe.ngl": "Adobe",
    ]
    /// 和 bundle ID 同名的其他资料文件夹。
    static let otherDirs = ["Application Support", "Caches", "Preferences", "Saved Application State",
                            "HTTPStorages", "WebKit", "Logs"]

    /// 去掉团队号前缀（UBF8T346G9.）和 group. 前缀。
    static func strip(_ name: String) -> String {
        var s = name
        while true {
            if s.hasPrefix("group.") { s.removeFirst(6); continue }
            if s.hasPrefix("groups.") { s.removeFirst(7); continue }
            let parts = s.split(separator: ".", maxSplits: 1)
            if parts.count == 2, parts[0].count == 10, parts[0].allSatisfy({ $0.isUppercase || $0.isNumber }),
               parts[0].contains(where: \.isNumber) || parts[0].allSatisfy(\.isUppercase) {
                s = String(parts[1]); continue
            }
            return s
        }
    }

    static func components(_ id: String, _ n: Int) -> String? {
        let parts = id.split(separator: ".")
        return parts.count >= n ? parts.prefix(n).joined(separator: ".") : nil
    }

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        guard env.hasFullDiskAccess else { return ProviderOutput(items: [], softPaths: []) }
        let known = Set((env.installedApps.map(\.bundleID) + env.installedApps.flatMap { Self.embeddedBundleIDs(of: $0.url) }
                         + env.runningBundleIDs).map { $0.lowercased() })
        let knownKeys = Set(known.compactMap { Self.components($0, 3) })
        let vendors = Set(known.compactMap { Self.components($0, 2) })
        let names = Set(env.installedApps.flatMap { [$0.name.lowercased(), $0.url.deletingPathExtension().lastPathComponent.lowercased()] })

        func inUse(_ id: String) -> Bool {
            let l = id.lowercased()
            // Apple 的（快捷指令还用着旧名字 is.workflow）、我们自己的、用户自己编的应用都不算
            if l.contains("com.apple") || l.hasPrefix("is.workflow") || l.contains("deepclean") { return true }
            if ownName.count >= 3, l.contains(ownName) { return true }
            // 同一家还有应用装着：扩展、辅助程序常换名字，宁可不动
            if let vendor = Self.components(l, 2), vendors.contains(vendor) { return true }
            if known.contains(where: { l == $0 || l.hasPrefix($0 + ".") || $0.hasPrefix(l + ".") }) { return true }
            if let key = Self.components(l, 3), knownKeys.contains(key) { return true }
            if l.split(separator: ".").contains(where: { names.contains(String($0)) }) { return true }
            var parts = id.split(separator: ".")
            while parts.count >= 3 {
                if isRegistered(parts.joined(separator: ".")) { return true }
                parts.removeLast()
            }
            return false
        }

        let library = env.home.appending(path: "Library", directoryHint: .isDirectory)
        var order: [String] = []
        var keys: [String: String] = [:]  // 小写 key → 第一次见到的写法
        var paths: [String: [URL]] = [:]
        func add(_ url: URL, key: String) {
            let l = key.lowercased()
            if keys[l] == nil { keys[l] = key; order.append(l) }
            paths[l, default: []].append(url)
        }
        let containers = library.appending(path: "Containers", directoryHint: .isDirectory)
        for name in LibraryCachesProvider.children(of: containers) {
            let id = Self.strip(name)
            guard let key = Self.components(id, 3), !inUse(id) else { continue }
            add(containers.appending(path: name, directoryHint: .isDirectory), key: key)
        }
        // 共享容器常被几个应用一起用（WhatsApp 用 Facebook 的）：只跟着确认卸载了的应用走
        let groups = library.appending(path: "Group Containers", directoryHint: .isDirectory)
        for name in LibraryCachesProvider.children(of: groups) {
            let id = Self.strip(name)
            guard let key = Self.components(id, 3)?.lowercased(), keys[key] != nil, !inUse(id) else { continue }
            add(groups.appending(path: name, directoryHint: .isDirectory), key: keys[key]!)
        }
        for dir in Self.otherDirs {
            let parent = library.appending(path: dir, directoryHint: .isDirectory)
            for name in LibraryCachesProvider.children(of: parent) {
                let l = name.lowercased()
                guard let key = order.first(where: { l == $0 || l.hasPrefix($0 + ".") }) else { continue }
                add(parent.appending(path: name, directoryHint: .inferFromPath), key: keys[key]!)
            }
        }

        var items: [CleanItem] = []
        for l in order {
            let found = paths[l]!.sorted { $0.path < $1.path }
            let bytes = found.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: $1).bytes }
            guard bytes >= minimumBytes else { continue }
            let key = keys[l]!
            let name = Self.displayNames[l] ?? key
            items.append(CleanItem(
                ruleID: "leftover.\(key)", title: tr("\(name)（已卸载）留下的数据"), category: .apps,
                safety: .safe, action: .trash, paths: found,
                consequence: tr("\(name) 已经卸载了，这是它留下的数据（包括聊天记录和设置）。先移到废纸篓，清空前都能找回")))
        }
        return ProviderOutput(items: items, softPaths: [])
    }

    /// 应用里自带的扩展、登录项、辅助程序的 bundle ID：它们的容器也算这个应用的。
    static func embeddedBundleIDs(of app: URL) -> [String] {
        let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
        var ids: [String] = []
        for sub in ["PlugIns", "Extensions", "Library/LoginItems", "XPCServices", "Helpers", "Library/LaunchServices"] {
            let dir = contents.appending(path: sub, directoryHint: .isDirectory)
            for name in LibraryCachesProvider.children(of: dir) {
                let plist = dir.appending(path: "\(name)/Contents/Info.plist", directoryHint: .notDirectory)
                if let data = try? Data(contentsOf: plist),
                   let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                   let id = info["CFBundleIdentifier"] as? String {
                    ids.append(id)
                }
            }
        }
        return ids
    }
}
