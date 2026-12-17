import Foundation
@testable import DeepCleanCore

struct FakeProvider: ItemProvider {
    let id: String
    var output = ProviderOutput(items: [], softPaths: [])
    var fails = false

    struct Boom: Error {}

    func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        if fails { throw Boom() }
        return output
    }
}

struct FakeRunningApps: RunningAppsProviding {
    var ids: Set<String> = []
    func runningBundleIDs() -> Set<String> { ids }
}

final class FakeCommandRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [ShellCommand] = []
    var responses: [[String]: CommandOutput] = [:]
    var defaultResponse = CommandOutput(status: 0, stdout: Data(), stderr: Data())
    var throwsError = false

    var calls: [ShellCommand] { lock.withLock { _calls } }

    func run(_ c: ShellCommand) async throws -> CommandOutput {
        lock.withLock { _calls.append(c) }
        if throwsError { throw FakeProvider.Boom() }
        return responses[c.arguments] ?? defaultResponse
    }
}

func testEnvironment(_ h: TempHome, apps: [InstalledApp] = [], fda: Bool = false,
                     runner: any CommandRunning = FakeCommandRunner(), now: Date = Date(),
                     running: Set<String> = [], lastUsed: @escaping @Sendable (URL) -> Date? = { _ in nil }) -> ScanEnvironment {
    ScanEnvironment(home: h.root, applicationsDirs: [h.url("Applications")], installedApps: apps,
                    hasFullDiskAccess: fda, commandRunner: runner, now: now, runningBundleIDs: running, lastUsed: lastUsed)
}

func testPolicy(_ h: TempHome) -> ProtectionPolicy {
    ProtectionPolicy(home: h.root, applicationsDirs: [h.url("Applications")])
}

func item(_ id: String, _ urls: [URL], category: CleanCategory = .apps, safety: Safety = .safe,
          owners: [String] = []) -> CleanItem {
    CleanItem(ruleID: id, title: id, category: category, safety: safety, action: .trash, paths: urls,
              ownerBundleIDs: owners, consequence: "")
}

final class FakeUbiquity: UbiquityInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var _evicted: [URL] = []
    var ubiquitousPaths: Set<String> = []
    var failing = false

    var evicted: [URL] { lock.withLock { _evicted } }

    /// 比较时两边都解析符号链接（临时目录有 /var 和 /private/var 两种写法）。
    func isUbiquitous(_ url: URL) -> Bool {
        let resolved = Set(ubiquitousPaths.map { URL(filePath: $0).resolvingSymlinksInPath().path })
        return resolved.contains(url.resolvingSymlinksInPath().path)
    }

    func evict(_ url: URL) throws {
        if failing { throw FakeProvider.Boom() }
        lock.withLock { _evicted.append(url) }
    }
}

/// 给文件加上"从网上下载的"标记（浏览器下载时系统加的 com.apple.quarantine）。
func markDownloaded(_ url: URL) throws {
    let value = "0083;00000000;Safari;"
    let status = value.withCString { setxattr(url.path, "com.apple.quarantine", $0, strlen($0), 0, 0) }
    if status != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}

/// 默认会勾上的项里的所有路径。
func tickedPaths(_ items: [CleanItem]) -> [URL] {
    items.filter { $0.isDefaultSelected(running: []) }.flatMap(\.paths)
}

/// path 就是 folder，或者在它里面（清掉 folder 就会带上 path）。
func isInside(_ path: URL, _ folder: URL) -> Bool {
    let f = folder.standardizedFileURL.path
    let p = path.standardizedFileURL.path
    return p == f || p.hasPrefix(f + "/")
}
