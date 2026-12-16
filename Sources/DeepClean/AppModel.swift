import AppKit
import DeepCleanCore
import Observation
import SwiftUI

enum SidebarSection: Hashable, CaseIterable {
    case overview, smartScan, systemData, developer, appCaches, largeFiles, uninstall, spaceLens, trash, history

    var title: String {
        switch self {
        case .overview: tr("概览")
        case .smartScan: tr("一键瘦身")
        case .systemData: tr("系统数据")
        case .developer: tr("开发者垃圾")
        case .appCaches: tr("应用缓存")
        case .largeFiles: tr("大文件")
        case .uninstall: tr("应用卸载")
        case .spaceLens: tr("空间地图")
        case .trash: tr("废纸篓")
        case .history: tr("清理记录")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "internaldrive"
        case .smartScan: "sparkles"
        case .systemData: "gearshape.2"
        case .developer: "hammer"
        case .appCaches: "square.stack.3d.up"
        case .largeFiles: "doc.badge.ellipsis"
        case .uninstall: "xmark.app"
        case .spaceLens: "chart.pie"
        case .trash: "trash"
        case .history: "clock.arrow.circlepath"
        }
    }
}

struct SpaceLevel {
    var nodes: [SpaceNode]
    var unreadable: [URL]
    /// 整个磁盘那一层：磁盘已用、但哪个文件夹都没算进去的部分（快照、系统保留、没权限读的）。
    var hidden: Int64 = 0
    /// 还在量的子项名字；空表示这一层量完了。
    var pending: [String] = []
}

enum ScanState {
    case idle
    case scanning(ScanProgress)
    case done(ScanResult)
}

@MainActor @Observable
final class AppModel {
    let env: AppEnvironment
    var section: SidebarSection = .overview
    var volume: VolumeInfo?
    var hasFullDiskAccess = false
    var scanState: ScanState = .idle
    /// 最近一次完成的扫描（重新扫描时保留旧结果）。
    var lastResult: ScanResult?
    var selection: Set<CleanItem.ID> = []
    var runningBundleIDs: Set<String> = [] {
        didSet { dropSelectionOfRunningApps() }
    }
    var installedApps: [InstalledApp] = []
    var deepCleanTrashBytes: Int64 = 0
    var lastClean: (date: Date, bytes: Int64)?

    var largeFiles: [LargeFile]?
    var largeFilesChecked = 0
    var isScanningLargeFiles = false

    /// 空间地图里已经算过的层。
    var spaceCache: [URL: SpaceLevel] = [:]

    private var scanTask: Task<Void, Never>?
    private var largeFileTask: Task<[LargeFile], Never>?
    private var observers: [NSObjectProtocol] = []

    init(env: AppEnvironment) {
        self.env = env
        installedApps = env.scanEnvironment.installedApps
        runningBundleIDs = env.runningApps.runningBundleIDs()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunningApps() }
            })
        }
    }

    var isScanning: Bool {
        if case .scanning = scanState { return true }
        return false
    }

    var items: [CleanItem] { lastResult?.items ?? [] }

    func refreshRunningApps() {
        runningBundleIDs = env.runningApps.runningBundleIDs()
    }

    func refreshOverview() async {
        volume = try? VolumeInfo.current()
        hasFullDiskAccess = Permissions.hasFullDiskAccess(probes: Permissions.liveProbes(home: env.home))
        deepCleanTrashBytes = (try? await env.trashManager.deepCleanTrashSize()) ?? 0
        lastClean = await Self.lastClean(from: env.history)
    }

    func startScan() {
        guard !isScanning else { return }
        scanState = .scanning(ScanProgress(finished: 0, total: 0))
        scanTask = Task {
            let scanEnv = env.refreshedScanEnvironment()
            installedApps = scanEnv.installedApps
            hasFullDiskAccess = scanEnv.hasFullDiskAccess
            let result = await env.scanner.scan(env: scanEnv, basePolicy: env.policy) { progress in
                Task { @MainActor in
                    guard self.isScanning else { return }
                    self.scanState = .scanning(progress)
                }
            }
            guard !Task.isCancelled else { return }
            lastResult = result
            refreshRunningApps()
            selection = Set(result.items.filter { $0.isDefaultSelected(running: runningBundleIDs) }.map(\.id))
            scanState = .done(result)
        }
    }

    func scanLargeFiles() {
        guard !isScanningLargeFiles else { return }
        isScanningLargeFiles = true
        largeFilesChecked = 0
        let env = env
        // 遍历整个家目录要几十秒，放到主线程外面跑。
        let task = Task.detached(priority: .userInitiated) {
            await LargeFileScanner(criteria: env.largeFileCriteria, ubiquity: SystemUbiquity())
                .scan(home: env.home, policy: env.policy, now: Date()) { checked in
                    Task { @MainActor in self.largeFilesChecked = checked }
                }
        }
        largeFileTask = task
        Task {
            let files = await task.value
            if !task.isCancelled { largeFiles = files }
            isScanningLargeFiles = false
        }
    }

    func loadSpace(_ url: URL, force: Bool = false) async {
        if !force, spaceCache[url] != nil { return }
        if force { spaceCache[url] = nil }
        // 测量整个目录树很慢，放到主线程外面。
        let isDiskRoot = !env.isFixture && url.standardizedFileURL.path == "/"
        // 整个磁盘的地图每一层都要跳过：点进 /System 时 /System/Volumes 会把数据卷再量一遍（设备号和 / 一样）
        let skips = SpaceLens.skips(mapRoot: env.diskMapRoot)
        let result = await Task.detached(priority: .userInitiated) {
            await SpaceLens.children(of: url, skipping: skips) { done, pending in
                await self.showPartialSpace(url, nodes: done, pending: pending)
            }
        }.value
        var level = SpaceLevel(nodes: result.nodes, unreadable: result.unreadable)
        if isDiskRoot, let volume = try? VolumeInfo.current() {
            level.hidden = max(0, volume.used - result.nodes.reduce(0) { $0 + $1.bytes })
        }
        spaceCache[url] = level
    }

    /// 量完一个先显示一个；这一层已经量完（或者被重新计算清掉了）就不再用半成品覆盖。
    private func showPartialSpace(_ url: URL, nodes: [SpaceNode], pending: [String]) {
        if let level = spaceCache[url], level.pending.isEmpty { return }
        spaceCache[url] = SpaceLevel(nodes: nodes, unreadable: [], pending: pending)
    }

    /// 删了东西之后，这一路上每一层的大小都变了。
    func invalidateSpace(along urls: [URL]) {
        for url in urls { spaceCache[url] = nil }
    }

    func cancelLargeFileScan() {
        largeFileTask?.cancel()
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        scanState = lastResult.map { .done($0) } ?? .idle
    }

    func clean(_ items: [CleanItem], origin: DeleteOrigin) async -> CleanReport {
        refreshRunningApps()
        // 扫描之后才打开的应用：它的缓存这时候不能动
        let running = NSWorkspace.shared.runningApplications
        let ids = Set(running.compactMap(\.bundleIdentifier))
        let names = Set(running.compactMap(\.localizedName))
        let items = items.map { $0.droppingCachesOfRunningApps(bundleIDs: ids, names: names) }
        let report = await env.makeCleaner(extraSoftPaths: lastResult?.softPaths ?? []).clean(items, origin: origin)
        await refreshOverview()
        return report
    }

    func uninstall(app: CleanItem, leftovers: [CleanItem]) async -> CleanReport {
        refreshRunningApps()
        let report = await env.makeCleaner(extraSoftPaths: lastResult?.softPaths ?? []).uninstall(app: app, leftovers: leftovers)
        await refreshOverview()
        return report
    }

    /// 测试家目录里 appQuitter 是假的，绝不退出真实的应用。
    func quitApps(_ bundleIDs: [String]) {
        let quitter = env.appQuitter
        for id in bundleIDs {
            Task { _ = await quitter.quit(id) }
        }
    }

    func appName(for bundleID: String) -> String {
        installedApps.first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }?.name
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName
            ?? bundleID
    }

    /// 可清理部分按类别汇总（来自最近一次扫描）。
    var cleanableByCategory: [(CleanCategory, Int64)] {
        CleanCategory.allCases.compactMap { category in
            let bytes = items.filter { $0.category == category }.reduce(Int64(0)) { $0 + $1.bytes }
            return bytes > 0 ? (category, bytes) : nil
        }
    }

    private func dropSelectionOfRunningApps() {
        let running = runningBundleIDs
        let busy = Set(items.filter { !$0.runningOwners(in: running).isEmpty }.map(\.id))
        if !busy.isDisjoint(with: selection) { selection.subtract(busy) }
    }

    /// 最近一次清理会话（有移到废纸篓或执行命令的记录）的时间和字节数。
    static func lastClean(from history: HistoryStore) async -> (date: Date, bytes: Int64)? {
        let records = ((try? await history.all()) ?? []).filter { $0.kind == .trashed || $0.kind == .commandRun }
        guard let last = records.last else { return nil }
        let session = records.filter { $0.sessionID == last.sessionID }
        return (last.date, session.reduce(0) { $0 + $1.bytes })
    }
}

extension CleanCategory {
    var color: Color {
        switch self {
        case .browser: .blue
        case .developer: .purple
        case .apps: .orange
        case .systemCache: .teal
        case .logs: .brown
        }
    }
}

