import AppKit
import DeepCleanCore
import SwiftUI

struct UninstallView: View {
    @Environment(AppModel.self) private var model

    struct AppEntry: Identifiable, Hashable {
        var app: InstalledApp
        var bytes: Int64?
        var lastUsed: Date?
        var id: URL { app.url }
    }

    enum SortOrder: CaseIterable {
        case size, lastUsed, name

        var title: String {
            switch self {
            case .size: tr("按大小")
            case .lastUsed: tr("按最后使用")
            case .name: tr("按名称")
            }
        }
    }

    @State private var apps: [AppEntry] = []
    @State private var sort: SortOrder = .size
    @State private var selectedApp: URL?
    @State private var leftovers: [Leftover]?
    @State private var checked: Set<URL> = []
    @State private var confirm = false
    @State private var busy = false
    @State private var report: ReportBox?
    @State private var hint: UninstallFailureHint?

    private var sortedApps: [AppEntry] {
        switch sort {
        case .size: apps.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
        case .lastUsed: apps.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        case .name: apps.sorted { $0.app.displayName.localizedStandardCompare($1.app.displayName) == .orderedAscending }
        }
    }

    private var current: AppEntry? { apps.first { $0.id == selectedApp } }

    var body: some View {
        HStack(spacing: 0) {
            appList.frame(width: 300)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
        .task { await loadApps() }
        .onChange(of: selectedApp) { _, _ in Task { await loadLeftovers() } }
        .sheet(item: $report) { box in CleanReportSheet(report: box.report) }
        .alert("没能把应用移到废纸篓", isPresented: Binding(get: { hint != nil }, set: { if !$0 { hint = nil } })) {
            if hint == .needsAppManagement {
                Button("打开系统设置") { NSWorkspace.shared.open(Permissions.appManagementSettings) }
            }
            Button("好", role: .cancel) {}
        } message: {
            Text(hintText)
        }
    }

    // MARK: - 左边：应用列表

    private var appList: some View {
        VStack(spacing: 0) {
            Picker("排序", selection: $sort) {
                ForEach(SortOrder.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            List(sortedApps, selection: $selectedApp) { entry in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: entry.app.url.path))
                        .resizable()
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.app.displayName).lineLimit(1)
                        Text(entry.lastUsed.map { tr("上次使用 ") + $0.formatted(date: .abbreviated, time: .omitted) } ?? tr("没有使用记录"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(entry.bytes.map(formatBytes) ?? "…").monospacedDigit().foregroundStyle(.secondary)
                }
                .tag(entry.id)
            }
        }
    }

    // MARK: - 右边：要删的东西

    @ViewBuilder
    private var detail: some View {
        if let entry = current {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: entry.app.url.path))
                        .resizable()
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.app.displayName).font(.title2.bold())
                        Text(entry.app.bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                Divider()
                List {
                    Section("应用本身") {
                        HStack {
                            Toggle("", isOn: .constant(true)).labelsHidden().toggleStyle(.checkbox).disabled(true)
                            Text(model.env.displayPath(entry.app.url)).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(entry.bytes.map(formatBytes) ?? "…").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    Section("残留文件") {
                        if let leftovers {
                            // 同一个应用装了两份：~/Library 里的数据两份共用，LeftoverFinder 不列，这里说明为什么
                            if let copy = LeftoverFinder.otherCopies(of: entry.app, among: apps.map(\.app)).first {
                                Text("另一份 \(entry.app.name) 还装着（\(model.env.displayPath(copy.url))），两份共用的设置和数据留给它，不算残留。")
                                    .foregroundStyle(.secondary)
                            } else if leftovers.isEmpty {
                                Text("没有找到残留").foregroundStyle(.secondary)
                            }
                            ForEach(leftovers) { leftoverRow($0) }
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                Divider()
                footer(entry)
            }
            .confirmationDialog("卸载 \(entry.app.displayName)？", isPresented: $confirm, titleVisibility: .visible) {
                Button("卸载", role: .destructive) { uninstall(entry) }
                Button("取消", role: .cancel) {}
            } message: {
                if checked.isEmpty {
                    Text("应用会移到废纸篓，之后可以在\"清理记录\"里恢复。")
                } else {
                    Text("应用和勾选的 \(checked.count) 项残留会移到废纸篓，之后可以在\"清理记录\"里恢复。")
                }
            }
        } else {
            ContentUnavailableView("选择一个应用", systemImage: "xmark.app",
                                   description: Text("这里只列出不是 Apple 自带的应用。"))
        }
    }

    private func leftoverRow(_ l: Leftover) -> some View {
        HStack(alignment: .top) {
            Toggle("", isOn: Binding(get: { checked.contains(l.url) },
                                     set: { on in if on { checked.insert(l.url) } else { checked.remove(l.url) } }))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(l.protection == .hard)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(l.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    if l.match == .name { Badge(text: tr("按名字猜的"), color: .orange) }
                    if l.protection == .soft { Badge(text: tr("个人数据"), color: .orange) }
                    if l.protection == .hard { Badge(text: tr("受保护"), color: .red) }
                }
                Text(model.env.displayPath(l.url.deletingLastPathComponent()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(formatBytes(l.bytes)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func footer(_ entry: AppEntry) -> some View {
        let running = !CleanItem(ruleID: "", title: "", category: .apps, safety: .review, action: .trash, paths: [],
                                 ownerBundleIDs: [entry.app.bundleID], consequence: "")
            .runningOwners(in: model.runningBundleIDs).isEmpty
        let total = (entry.bytes ?? 0) + (leftovers ?? []).filter { checked.contains($0.url) }.reduce(0) { $0 + $1.bytes }
        return HStack {
            if running {
                Text("\(entry.app.displayName) 正在运行，需先退出").foregroundStyle(.orange)
                Button("退出") { model.quitApps([entry.app.bundleID]) }
            }
            Spacer()
            Text("合计 \(formatBytes(total))").monospacedDigit()
            if busy { ProgressView().controlSize(.small) }
            Button("卸载") { confirm = true }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(running || busy || leftovers == nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var hintText: String {
        switch hint {
        case .ownedByRoot: tr("这个应用属于系统管理员（通常是 App Store 安装的），请在 Finder 或启动台里删除")
        case .needsAppManagement: tr("需要在\"系统设置 › 隐私与安全性 › App 管理\"里允许 Mac瘦身")
        case .other(let message): message
        case nil: ""
        }
    }

    // MARK: - 加载和卸载

    private func loadApps() async {
        let dirs = model.env.scanEnvironment.applicationsDirs
        let me = Bundle.main.bundleIdentifier?.lowercased()
        let found = await Task.detached { InstalledApps.scan(dirs: dirs) }.value
            .filter { !$0.isApple && $0.bundleID.lowercased() != me }
        apps = found.map { AppEntry(app: $0) }
        // 大小和最后使用时间在后台并发测，测好一个更新一个。
        await withTaskGroup(of: (URL, Int64, Date?).self) { group in
            for app in found {
                group.addTask {
                    (app.url, DiskUsage.allocatedSize(of: app.url).bytes, InstalledApps.lastUsedDate(app.url))
                }
            }
            for await (url, bytes, used) in group {
                if let i = apps.firstIndex(where: { $0.id == url }) {
                    apps[i].bytes = bytes
                    apps[i].lastUsed = used
                }
            }
        }
    }

    private func loadLeftovers() async {
        leftovers = nil
        checked = []
        guard let app = current?.app else { return }
        let finder = LeftoverFinder(home: model.env.home)
        let policy = model.env.policy.adding(softPaths: model.lastResult?.softPaths ?? [])
        let others = apps.map(\.app)
        let found = await Task.detached { finder.leftovers(for: app, otherApps: others, policy: policy) }.value
        guard current?.app == app else { return }
        leftovers = found
        checked = Set(found.filter(\.isDefaultSelected).map(\.url))
    }

    private func uninstall(_ entry: AppEntry) {
        let app = entry.app
        let appItem = CleanItem(ruleID: "uninstall.app", title: app.displayName, category: .apps, safety: .review, action: .trash,
                                paths: [app.url], bytes: entry.bytes ?? 0, ownerBundleIDs: [app.bundleID],
                                consequence: tr("应用会移到废纸篓"))
        var items: [CleanItem] = []
        for l in (leftovers ?? []) where checked.contains(l.url) {
            items.append(CleanItem(ruleID: "uninstall.leftover", title: l.title(for: app),
                                   category: .apps, safety: .review, action: .trash, paths: [l.url], bytes: l.bytes,
                                   ownerBundleIDs: [app.bundleID], consequence: tr("\(app.displayName) 的残留文件")))
        }
        busy = true
        Task {
            let r = await model.uninstall(app: appItem, leftovers: items)
            busy = false
            if let appOutcome = r.outcomes.first, case .failed = appOutcome.status, let error = appOutcome.error {
                hint = UninstallFailureHint.classify(error, appURL: app.url)
            }
            report = ReportBox(report: r)
            selectedApp = nil
            await loadApps()
        }
    }
}
