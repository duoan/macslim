import Foundation

public enum SkipReason: Hashable, Sendable {
    /// 这些关联应用正在运行（bundle ID 按 item 里写的原样给出）。
    case appRunning([String])
    /// 路径受保护，或不在允许的根目录下。
    case protected(URL)
    /// 卸载时应用本身没删掉，所以没动它的残留文件。
    case appNotRemoved
}

/// 一条没能移到废纸篓的路径，和原因（没有权限、受保护……）。
public struct PathFailure: Hashable, Sendable {
    public var url: URL
    public var reason: String

    public init(url: URL, reason: String) {
        self.url = url
        self.reason = reason
    }
}

public enum CleanStatus: Hashable, Sendable {
    case done(bytes: Int64)
    /// 一部分路径移到了废纸篓（腾出 bytes），另一部分没有：不能报成全部完成。
    case partial(bytes: Int64, failures: [PathFailure])
    case skipped(SkipReason)
    case failed(String)

    /// 真正移走的大小（.done 和 .partial）。
    public var freedBytes: Int64 {
        switch self {
        case .done(let bytes), .partial(let bytes, _): bytes
        case .skipped, .failed: 0
        }
    }
}

public struct CleanOutcome: Sendable {
    public var item: CleanItem
    public var status: CleanStatus
    /// status 为 .failed 或 .partial 时第一个原始错误（卸载页用它判断是权限问题还是别的）。
    public var error: (any Error)?

    public init(item: CleanItem, status: CleanStatus, error: (any Error)? = nil) {
        self.item = item
        self.status = status
        self.error = error
    }
}

public struct CleanReport: Sendable {
    public var sessionID: UUID
    public var outcomes: [CleanOutcome]
    public var bytes: Int64

    public init(sessionID: UUID, outcomes: [CleanOutcome], bytes: Int64) {
        self.sessionID = sessionID
        self.outcomes = outcomes
        self.bytes = bytes
    }
}

/// 所有"移到废纸篓"和删除命令都从这里走。每条路径动手前都会重新检查：关联应用、保护策略、路径是否还在。
public struct Cleaner: Sendable {
    private let policy: ProtectionPolicy
    private let trasher: any Trasher
    private let history: HistoryStore
    private let runningApps: any RunningAppsProviding
    private let commandRunner: any CommandRunning

    public init(policy: ProtectionPolicy, trasher: any Trasher, history: HistoryStore,
                runningApps: any RunningAppsProviding, commandRunner: any CommandRunning) {
        self.policy = policy
        self.trasher = trasher
        self.history = history
        self.runningApps = runningApps
        self.commandRunner = commandRunner
    }

    public func clean(_ items: [CleanItem], origin: DeleteOrigin) async -> CleanReport {
        await clean(items, origin: origin, sessionID: UUID())
    }

    /// 卸载：先删应用本身。应用还在（删失败、正在运行、受保护），残留文件一个都不动——
    /// 否则应用还装着，它的数据却进了废纸篓。
    public func uninstall(app: CleanItem, leftovers: [CleanItem]) async -> CleanReport {
        let sessionID = UUID()
        var report = await clean([app], origin: .uninstall, sessionID: sessionID)
        // 查不了还在不在（上一层读不到）也当成还在
        if app.paths.contains(where: { !FileSystem.isMissing($0) }) {
            report.outcomes += leftovers.map { CleanOutcome(item: $0, status: .skipped(.appNotRemoved)) }
            return report
        }
        let rest = await clean(leftovers, origin: .uninstall, sessionID: sessionID)
        report.outcomes += rest.outcomes
        report.bytes += rest.bytes
        return report
    }

    private func clean(_ items: [CleanItem], origin: DeleteOrigin, sessionID: UUID) async -> CleanReport {
        var outcomes: [CleanOutcome] = []
        for item in items {
            let running = item.runningOwners(in: runningApps.runningBundleIDs())
            var status: CleanStatus
            var error: (any Error)?
            if !running.isEmpty {
                status = .skipped(.appRunning(running))
            } else {
                switch item.action {
                case .trash:
                    (status, error) = await trash(item, origin: origin, sessionID: sessionID)
                case .run(let command):
                    status = await run(command, item: item, sessionID: sessionID)
                }
            }
            outcomes.append(CleanOutcome(item: item, status: status, error: error))
        }
        let bytes = outcomes.reduce(Int64(0)) { $0 + $1.status.freedBytes }
        return CleanReport(sessionID: sessionID, outcomes: outcomes, bytes: bytes)
    }

    private func trash(_ item: CleanItem, origin: DeleteOrigin, sessionID: UUID) async -> (CleanStatus, (any Error)?) {
        var records: [HistoryRecord] = []
        var bytes: Int64 = 0
        var succeeded = 0
        var protected: [URL] = []
        var unreadable: [PathFailure] = []
        var failures: [any Error] = []
        // 按 item 里的顺序记下每条没动的路径：有的移走了、有的没有时要逐条报出来。
        var notMoved: [PathFailure] = []

        for url in item.paths {
            // 已经不在了（在别处删掉了）：没什么要做的
            guard !FileSystem.isMissing(url) else { continue }
            // 上一层读不到（扫描以后改了权限）：查不了它还在不在，不能当成已经不在、报"完成"
            guard FileSystem.lexists(url) else {
                let failure = PathFailure(url: url, reason: Self.cannotCheckReason)
                unreadable.append(failure)
                notMoved.append(failure)
                continue
            }
            // 照片图库在量大小时顺便找（不为它再把文件夹走一遍）
            let measured = policy.permits(url, origin: origin, findingPhotosLibraries: false) ? DiskUsage.allocatedSize(of: url) : nil
            guard let measured, !measured.holdsPhotosLibrary else {
                protected.append(url)
                notMoved.append(PathFailure(url: url, reason: tr("受保护")))
                continue
            }
            // 里面有读不到的文件夹：看不到里面有没有照片图库，整个移走就可能把图库一起带走
            guard measured.unreadable.isEmpty else {
                let failure = PathFailure(url: url, reason: Self.unreadableReason)
                unreadable.append(failure)
                notMoved.append(failure)
                continue
            }
            let size = measured.bytes
            do {
                let trashed = try trasher.trash(url)
                bytes += size
                succeeded += 1
                records.append(HistoryRecord(sessionID: sessionID, kind: .trashed, ruleID: item.ruleID, title: item.title,
                                             originalPath: url.path, trashPath: trashed.path, bytes: size,
                                             fileID: FileSystem.identity(trashed)))
            } catch {
                failures.append(error)
                notMoved.append(PathFailure(url: url, reason: error.localizedDescription))
                records.append(HistoryRecord(sessionID: sessionID, kind: .failed, ruleID: item.ruleID, title: item.title,
                                             originalPath: url.path, trashPath: nil, bytes: 0,
                                             message: error.localizedDescription))
            }
        }
        try? await history.append(records)

        if succeeded > 0 {
            return notMoved.isEmpty ? (.done(bytes: bytes), nil) : (.partial(bytes: bytes, failures: notMoved), failures.first)
        }
        if let first = failures.first { return (.failed(first.localizedDescription), first) }
        if let first = unreadable.first { return (.failed(first.reason), nil) }
        if let first = protected.first { return (.skipped(.protected(first)), nil) }
        return (.done(bytes: 0), nil)
    }

    static var unreadableReason: String { tr("有读不到的文件夹，为安全起见没有移动") }
    static var cannotCheckReason: String { tr("读不到，没有移动") }

    private func run(_ command: ShellCommand, item: CleanItem, sessionID: UUID) async -> CleanStatus {
        let status: CleanStatus
        let record: HistoryRecord
        do {
            let output = try await commandRunner.run(command)
            if output.status == 0 {
                status = .done(bytes: item.bytes)
                record = HistoryRecord(sessionID: sessionID, kind: .commandRun, ruleID: item.ruleID, title: item.title,
                                       originalPath: item.paths.first?.path, trashPath: nil, bytes: item.bytes,
                                       message: ([command.executable] + command.arguments).joined(separator: " "))
            } else {
                let message = String(decoding: output.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                status = .failed(message.isEmpty ? tr("命令退出码 \(output.status)") : message)
                record = HistoryRecord(sessionID: sessionID, kind: .failed, ruleID: item.ruleID, title: item.title,
                                       originalPath: item.paths.first?.path, trashPath: nil, bytes: 0, message: message)
            }
        } catch {
            status = .failed(error.localizedDescription)
            record = HistoryRecord(sessionID: sessionID, kind: .failed, ruleID: item.ruleID, title: item.title,
                                   originalPath: item.paths.first?.path, trashPath: nil, bytes: 0,
                                   message: error.localizedDescription)
        }
        try? await history.append([record])
        return status
    }
}
