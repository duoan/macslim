import AppKit
import Foundation

/// 退出、重新打开应用（测试里换成假的，绝不碰真实应用）。
public protocol AppQuitting: Sendable {
    func isRunning(_ bundleID: String) -> Bool
    /// 请应用正常退出，最多等一会儿；返回它是否已经不在运行。
    func quit(_ bundleID: String) async -> Bool
    func relaunch(_ bundleID: String)
}

public struct WorkspaceQuitter: AppQuitting {
    public init() {}

    private func apps(_ id: String) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier?.caseInsensitiveCompare(id) == .orderedSame }
    }

    public func isRunning(_ bundleID: String) -> Bool { !apps(bundleID).isEmpty }

    public func quit(_ bundleID: String) async -> Bool {
        for app in apps(bundleID) { app.terminate() }
        for _ in 0..<60 {
            if apps(bundleID).isEmpty { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return apps(bundleID).isEmpty
    }

    public func relaunch(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}

/// 测试家目录用：当作应用都没在运行，什么都不退出、不打开。
public struct NoAppQuitter: AppQuitting {
    public init() {}
    public func isRunning(_ bundleID: String) -> Bool { false }
    public func quit(_ bundleID: String) async -> Bool { true }
    public func relaunch(_ bundleID: String) {}
}

/// 一键关掉 Chrome 端侧 AI：退出 Chrome → 关掉设置（以后不再下载）→ 模型移到废纸篓 → 原来开着就重新打开。
public struct ChromeAISwitch: Sendable {
    public enum Result: Sendable {
        case done(freed: Int64)
        /// Chrome 没能退出（比如有没保存的表单），什么都没改。
        case chromeStillRunning
        case failed(String)
    }

    let ai: ChromeOnDeviceAI
    let quitter: any AppQuitting
    let cleaner: Cleaner
    let backupDir: URL

    public init(ai: ChromeOnDeviceAI, quitter: any AppQuitting, cleaner: Cleaner, backupDir: URL) {
        self.ai = ai
        self.quitter = quitter
        self.cleaner = cleaner
        self.backupDir = backupDir
    }

    public func disableAndRemove() async -> Result {
        let id = ChromeOnDeviceAI.bundleID
        // 已经关掉了：Chrome 自己不会再下载，直接删模型就行，不用退出 Chrome
        if ai.isDisabled { return await trashModel(relaunch: false) }
        let wasRunning = quitter.isRunning(id)
        if wasRunning, await !quitter.quit(id) { return .chromeStillRunning }
        do {
            if ai.isPresent { try ai.disable(backupDir: backupDir) }
        } catch {
            if wasRunning { quitter.relaunch(id) }
            return .failed(tr("改不了 Chrome 的设置：\(error.localizedDescription)"))
        }
        return await trashModel(relaunch: wasRunning)
    }

    private func trashModel(relaunch: Bool) async -> Result {
        let id = ChromeOnDeviceAI.bundleID
        var freed: Int64 = 0
        if FileSystem.lexists(ai.modelDir) {
            let item = CleanItem(ruleID: "feature.chromeAI", title: tr("Chrome 端侧 AI 模型"), category: .browser, safety: .safe,
                                 action: .trash, paths: [ai.modelDir], consequence: tr("Chrome 端侧 AI 已关闭，不会再下载"))
            let report = await cleaner.clean([item], origin: .manual)
            switch report.outcomes.first?.status {
            case .failed(let message):
                if relaunch { quitter.relaunch(id) }
                return .failed(tr("设置已经关掉，但模型没能移到废纸篓：\(message)"))
            case .skipped:
                if relaunch { quitter.relaunch(id) }
                return .failed(tr("设置已经关掉，但模型所在的位置受保护，没有删"))
            default:
                freed = report.bytes
            }
        }
        if relaunch { quitter.relaunch(id) }
        return .done(freed: freed)
    }
}

/// Apple 智能。模型文件在 /System/Library/AssetsV2，受系统完整性保护（SIP），任何应用（包括 root）都删不了，
/// 也没有公开的接口能替用户关掉它，所以这里只读状态。
public enum AppleIntelligence {
    /// 读"Apple 智能"开关（系统设置写在这个偏好里，键是一串数字）。读不出来返回 nil。
    public static func isEnabled(home: URL) -> Bool? {
        let url = home.appending(path: "Library/Preferences/com.apple.CloudSubscriptionFeatures.optIn.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let flags = plist.filter { $0.key.allSatisfy(\.isNumber) }.compactMap { ($0.value as? NSNumber)?.intValue }
        if flags.contains(1) { return true }
        if flags.contains(0) { return false }
        return nil
    }

    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!
}

/// Xcode 下载的模拟器系统（iOS 运行时），一个就有好几 GB。用 simctl 删，需要时 Xcode 会重新下载。
public struct SimulatorRuntime: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var bytes: Int64
    public var lastUsed: Date?

    public var deleteItem: CleanItem {
        CleanItem(ruleID: "feature.simRuntime.\(id)", title: tr("模拟器系统 \(name)"), category: .developer, safety: .safe,
                  action: .run(ShellCommand(executable: "/usr/bin/xcrun", arguments: ["simctl", "runtime", "delete", id])),
                  paths: [], bytes: bytes, consequence: tr("需要时在 Xcode 里重新下载"))
    }
}

public enum SimulatorRuntimes {
    private struct Entry: Decodable {
        let identifier: String
        let version: String?
        let platformIdentifier: String?
        let sizeBytes: Int64?
        let lastUsedAt: String?
        let deletable: Bool?
    }

    public static func list(runner: any CommandRunning) async -> [SimulatorRuntime] {
        let cmd = ShellCommand(executable: "/usr/bin/xcrun", arguments: ["simctl", "runtime", "list", "-j"])
        guard let out = try? await runner.run(cmd), out.status == 0,
              let entries = try? JSONDecoder().decode([String: Entry].self, from: out.stdout) else { return [] }
        return entries.values.filter { $0.deletable != false }.map { e in
            let platform = e.platformIdentifier?.split(separator: ".").last.map(String.init) ?? ""
            let os = platform.replacingOccurrences(of: "simulator", with: "")
                .replacingOccurrences(of: "iphone", with: "iOS").replacingOccurrences(of: "appletv", with: "tvOS")
                .replacingOccurrences(of: "watch", with: "watchOS").replacingOccurrences(of: "xr", with: "visionOS")
            return SimulatorRuntime(id: e.identifier, name: "\(os) \(e.version ?? "")".trimmingCharacters(in: .whitespaces),
                                    bytes: e.sizeBytes ?? 0,
                                    lastUsed: e.lastUsedAt.flatMap { ISO8601DateFormatter().date(from: $0) })
        }.sorted { $0.bytes > $1.bytes }
    }
}

/// 一键清理应用内缓存：先退出用到这些缓存的应用，清完再把它们打开。
/// Claude 和 MacSlim 自己绝不退出：它们的缓存这次跳过。
public struct AppCacheCleanup: Sendable {
    public static let neverQuit: Set<String> = ["com.anthropic.claudefordesktop", "io.github.duoan.MacSlim", "local.deepclean.app", "local.deepclean.test"]

    public struct Result: Sendable {
        public var freed: Int64
        /// 因为应用还开着而没清的项目标题。
        public var skipped: [String]
    }

    let quitter: any AppQuitting
    let cleaner: Cleaner

    public init(quitter: any AppQuitting, cleaner: Cleaner) {
        self.quitter = quitter
        self.cleaner = cleaner
    }

    public func run(_ items: [CleanItem]) async -> Result {
        var quitted: [String] = []
        var ready: [CleanItem] = []
        var skipped: [String] = []
        for item in items {
            var clear = true
            for id in item.ownerBundleIDs where !quitted.contains(id) && quitter.isRunning(id) {
                guard !Self.neverQuit.contains(id.lowercased()) else {
                    clear = false
                    continue
                }
                if await quitter.quit(id) { quitted.append(id) } else { clear = false }
            }
            if clear { ready.append(item) } else { skipped.append(item.title) }
        }
        let report = await cleaner.clean(ready, origin: .rule)
        for id in quitted { quitter.relaunch(id) }
        // 清了一部分的不算"还开着"：空间已经算进 freed，没移走的路径在清理记录里。
        let failed = report.outcomes.filter {
            switch $0.status {
            case .done, .partial: false
            default: true
            }
        }.map(\.item.title)
        return Result(freed: report.bytes, skipped: skipped + failed)
    }
}
