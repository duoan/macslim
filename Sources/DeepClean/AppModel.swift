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
    /// 这个文件夹已经不在了（在别处删掉、移走了）。
    var gone = false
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
    /// trashedOnly：这次全是移到废纸篓的（没有直接删除、移除下载的），界面上就说"移到了废纸篓"。
    var lastClean: (date: Date, bytes: Int64, trashedOnly: Bool)?

    var largeFiles: [LargeFile]?
    var largeFilesChecked = 0
    var isScanningLargeFiles = false

    /// 空间地图里已经算过的层。
    var spaceCache: [URL: SpaceLevel] = [:]
    /// 磁盘每变一次加一：变之前开始量的结果不再写回 spaceCache。
    private var spaceGeneration = 0

    private var scanTask: Task<Void, Never>?
    /// 每开始一次扫描加一：取消掉的旧扫描还在回报进度、或者晚一步扫完时，不让它盖掉新的。
    private var scanGeneration = 0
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
        runScan(quiet: false)
    }

    /// quiet：文件变了之后的重新扫描。旧结果一直显示着，勾选照用户原来的（见 ScanResult.selection）。
    private func runScan(quiet: Bool) {
        scanGeneration += 1
        let generation = scanGeneration
        scanState = .scanning(ScanProgress(finished: 0, total: 0))
        scanTask = Task {
            let scanEnv = env.refreshedScanEnvironment()
            installedApps = scanEnv.installedApps
            hasFullDiskAccess = scanEnv.hasFullDiskAccess
            let result = await env.scanner.scan(env: scanEnv, basePolicy: env.policy) { progress in
                Task { @MainActor in
                    guard self.isScanning, self.scanGeneration == generation else { return }
                    self.scanState = .scanning(progress)
                }
            }
            guard !Task.isCancelled, scanGeneration == generation else { return }
            let known = Set(items.map(\.id))
            lastResult = result
            refreshRunningApps()
            selection = quiet
                ? result.selection(keeping: selection, known: known, running: runningBundleIDs)
                : Set(result.items.filter { $0.isDefaultSelected(running: runningBundleIDs) }.map(\.id))
            scanState = .done(result)
        }
    }

    /// 移动、恢复、删除了文件之后都要调这里（不管在哪一页做的），因为别的页面的结果可能都过时了：
    /// - 一键瘦身（和开发者垃圾、应用缓存）：已经不在的项目马上拿掉，再在后台悄悄重新扫描一次，
    ///   不换页、旧结果一直显示着，扫完换上新的；扫描期间"移到废纸篓"按钮是灰的，不会去清过时的项目；
    /// - 空间地图：整个重新量；大文件：已经不在的拿掉；概览：磁盘空间、废纸篓大小。
    func diskChanged() async {
        spaceGeneration += 1
        spaceCache = [:]
        largeFiles?.removeAll { !FileSystem.lexists($0.url) }
        if let result = lastResult {
            let pruned = result.droppingGoneItems()
            lastResult = pruned
            selection.formIntersection(pruned.items.map(\.id))
            if case .done = scanState { scanState = .done(pruned) }
        }
        if lastResult != nil || isScanning {
            // 正在扫的那次可能是改动之前开始的，结果靠不住：重新来
            scanTask?.cancel()
            runScan(quiet: lastResult != nil)
        }
        await refreshOverview()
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
        // 上一层列着的这一项原来多大：量完以后把变化加到上面各层，不用重新量（整个磁盘要量很久）
        let parent = url.deletingLastPathComponent()
        let before = spaceCache.first { SpaceLens.samePath($0.key, parent) }?
            .value.nodes.first { SpaceLens.samePath($0.url, url) }?.bytes
        // 重新计算：下面各层在它里面，都过时了，走进去时重新量
        if force {
            spaceCache[url] = nil
            dropSpaceLevels(inside: url)
        }
        // 测量整个目录树很慢，放到主线程外面。
        let isDiskRoot = !env.isFixture && url.standardizedFileURL.path == "/"
        // 整个磁盘的地图每一层都要跳过：点进 /System 时 /System/Volumes 会把数据卷再量一遍（设备号和 / 一样）
        let skips = SpaceLens.skips(mapRoot: env.diskMapRoot)
        let generation = spaceGeneration
        let result = await Task.detached(priority: .userInitiated) {
            await SpaceLens.children(of: url, skipping: skips) { done, pending in
                await self.showPartialSpace(url, nodes: done, pending: pending, generation: generation)
            }
        }.value
        // 量的时候在别的页面删了东西：这次的结果可能是删之前的，不要。没有别人在重新量的话自己再量一次。
        guard generation == spaceGeneration else {
            if spaceCache[url] == nil { await loadSpace(url) }
            return
        }
        var level = SpaceLevel(nodes: result.nodes, unreadable: result.unreadable, gone: result.gone)
        if isDiskRoot, let volume = try? VolumeInfo.current() {
            level.hidden = max(0, volume.used - result.nodes.reduce(0) { $0 + $1.bytes })
        }
        if let before {
            let after = result.gone ? 0 : result.nodes.reduce(Int64(0)) { $0 + $1.bytes }
            for (key, ancestor) in spaceCache where SpaceLens.isInside(url, key) {
                spaceCache[key]?.nodes = SpaceLens.adjusting(ancestor.nodes, for: url, by: after - before,
                                                             removing: result.gone)
            }
        }
        // 在别处删掉了：上一层不再列它（上面已经去掉），里面各层也不要了。
        // 连上面几层一起删掉的，那几层也不要了：走回去时重新量，才会说"已经不在了"，而不是"是空的"。
        if result.gone {
            dropSpaceLevels(inside: url)
            spaceCache = spaceCache.filter { !(SpaceLens.isInside(url, $0.key) && SpaceLens.isGone($0.key)) }
        }
        spaceCache[url] = level
    }

    private func dropSpaceLevels(inside url: URL) {
        spaceCache = spaceCache.filter { !SpaceLens.isInside($0.key, url) }
    }

    /// 量完一个先显示一个；这一层已经量完（或者被重新计算清掉了）就不再用半成品覆盖。
    private func showPartialSpace(_ url: URL, nodes: [SpaceNode], pending: [String], generation: Int) {
        guard generation == spaceGeneration else { return }
        if let level = spaceCache[url], level.pending.isEmpty { return }
        spaceCache[url] = SpaceLevel(nodes: nodes, unreadable: [], pending: pending)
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
        // 在别的页面已经清掉的（路径一个都不在了）不交给 Cleaner：不然报告里写"已完成 0 KB"，像是这次处理了它
        let items = items.map { $0.droppingCachesOfRunningApps(bundleIDs: ids, names: names) }.filter { !$0.isGone }
        let report = await env.makeCleaner(extraSoftPaths: lastResult?.softPaths ?? []).clean(items, origin: origin)
        await diskChanged()
        return report
    }

    func uninstall(app: CleanItem, leftovers: [CleanItem]) async -> CleanReport {
        refreshRunningApps()
        let report = await env.makeCleaner(extraSoftPaths: lastResult?.softPaths ?? []).uninstall(app: app, leftovers: leftovers)
        await diskChanged()
        return report
    }

    /// iCloud 文件"移除下载"（大文件页、空间地图共用）。
    func evict(_ files: [LargeFile]) async -> CleanReport {
        let report = await Evictor(ubiquity: SystemUbiquity(), history: env.history).evict(files)
        await diskChanged()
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
        installedApps.first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }?.displayName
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
    static func lastClean(from history: HistoryStore) async -> (date: Date, bytes: Int64, trashedOnly: Bool)? {
        let records = ((try? await history.all()) ?? []).filter { $0.kind == .trashed || $0.kind == .commandRun }
        guard let last = records.last else { return nil }
        let session = records.filter { $0.sessionID == last.sessionID }
        return (last.date, session.reduce(0) { $0 + $1.bytes }, session.allSatisfy { $0.kind == .trashed })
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

