import AppKit
import DeepCleanCore
import SwiftUI

/// "系统数据"页：一键关掉占空间的功能，再把系统数据拆开说清楚是什么。
struct SystemDataView: View {
    @Environment(AppModel.self) private var model

    @State private var parts: [SystemDataPart]?
    @State private var measuring = false
    @State private var change: SystemDataHistory.Change?
    @State private var chrome = ChromeState()
    /// Chrome 的模型是 Mac瘦身移到废纸篓的，现在还在废纸篓里。
    @State private var chromeModelInTrash = false
    @State private var runtimes: [SimulatorRuntime] = []
    @State private var appleAI: Bool?
    @State private var busy: String?
    @State private var message: String?
    /// 什么都没做成（比如应用都还开着）是警告，本来就没什么要做是中性的：都不用绿色的对勾。
    @State private var messageTone = MessageTone.success
    @State private var confirmChrome = false
    @State private var confirmRuntime: SimulatorRuntime?
    @State private var appCaches: [(item: CleanItem, bytes: Int64)] = []
    @State private var confirmAppCaches = false
    @State private var leftovers: [(item: CleanItem, bytes: Int64)] = []
    @State private var confirmLeftovers = false
    @State private var appleApps: [AppleAppData] = []
    @State private var confirmApple: AppleAppData?

    struct ChromeState {
        var present = false
        var disabled = false
        var modelBytes: Int64 = 0
    }

    var body: some View {
        // 分组的 Form，不用 List：List 的节头滚动时钉在顶上、盖住下面的内容，节脚也只显示一行
        Form {
            Section {
                Text("系统设置里的\"系统数据\"是个杂项：不属于应用、文稿、照片的都算在里面，所以一直在涨。下面先把能关的占空间功能一键关掉，再把剩下的拆开说清楚。")
                    .foregroundStyle(.secondary)
                if let message {
                    switch messageTone {
                    case .success: Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .warning: Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    case .neutral: Label(message, systemImage: "info.circle").foregroundStyle(.secondary)
                    }
                }
                if let change, change.total != 0 {
                    growthBanner(change)
                }
            }
            Section("一键关掉占空间的功能") {
                appCachesRow
                if !leftovers.isEmpty { leftoversRow }
                chromeRow
                simulatorRows
                appleIntelligenceRow
            }
            if !appleApps.isEmpty {
                Section {
                    ForEach(appleApps) { appleAppRow($0) }
                } header: {
                    Text("苹果自带应用的数据")
                } footer: {
                    Text("这些应用是 macOS 自带的，删不掉；不用它们的话，可以把它们在这台 Mac 上的数据整个删掉。会先退出应用，文件先进废纸篓。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                if let parts {
                    ForEach(SystemDataScanner.shown(parts)) { partRow($0) }
                } else {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("正在测量（要十几秒）…").foregroundStyle(.secondary)
                    }
                }
            } header: {
                HStack {
                    Text("系统数据里都有什么")
                    if measuring && parts != nil {
                        ProgressView().controlSize(.mini)
                        Text("正在更新…").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            Button("重新测量", systemImage: "arrow.clockwise") { Task { await load() } }
                .disabled(measuring || busy != nil)
        }
        .task { await load() }
        .confirmationDialog("关掉 Chrome 端侧 AI？", isPresented: $confirmChrome, titleVisibility: .visible) {
            Button("关闭并删除") { Task { await disableChromeAI() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text(chromeConfirmText)
        }
        .confirmationDialog("清理应用内缓存？", isPresented: $confirmAppCaches, titleVisibility: .visible) {
            Button("清理 \(formatBytes(appCachesToClean))") { Task { await cleanAppCaches() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text(appCachesConfirmText)
        }
        .confirmationDialog("清理已卸载应用留下的数据？", isPresented: $confirmLeftovers, titleVisibility: .visible) {
            Button("清理 \(formatBytes(leftovers.reduce(0) { $0 + $1.bytes }))") { Task { await cleanLeftovers() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text(tr("这些应用已经卸载了：\(leftovers.map { appName($0.item) }.joined(separator: tr("、")))。它们留下的数据（包括聊天记录和设置）会移到废纸篓，清空前都能找回。"))
        }
        .confirmationDialog(Text(confirmApple.map { tr("删除\($0.name)的全部数据？") } ?? ""),
                            isPresented: Binding(get: { confirmApple != nil }, set: { if !$0 { confirmApple = nil } }),
                            titleVisibility: .visible, presenting: confirmApple) { app in
            Button("删除 \(formatBytes(app.bytes))", role: .destructive) { Task { await removeData(of: app) } }
            Button("取消", role: .cancel) {}
        } message: { app in
            Text(tr("\(app.consequence)。\n\n会先退出\(app.name)。文件先移到废纸篓，清空废纸篓之前都能放回去。"))
        }
        .confirmationDialog("删除这个模拟器系统？", isPresented: Binding(get: { confirmRuntime != nil },
                                                                 set: { if !$0 { confirmRuntime = nil } }),
                            titleVisibility: .visible, presenting: confirmRuntime) { runtime in
            Button("删除 \(formatBytes(runtime.bytes))", role: .destructive) { Task { await delete(runtime) } }
            Button("取消", role: .cancel) {}
        } message: { runtime in
            Text("\(runtime.name) 模拟器系统会被直接删除，不进废纸篓。用这个系统的模拟器会变成\"已失效\"，重新下载这个系统（约 \(formatBytes(runtime.bytes))）后又能用。")
        }
    }

    // MARK: - 功能

    private var appCachesTotal: Int64 { appCaches.reduce(0) { $0 + $1.bytes } }

    /// 哪些应用会先退出、清完再打开，哪些开着却不能退出、这次跳过。
    private var appCachesPlan: AppCacheCleanup.Plan {
        AppCacheCleanup(quitter: model.env.appQuitter, cleaner: model.env.makeCleaner(extraSoftPaths: []))
            .plan(appCaches.map(\.item), running: model.runningBundleIDs)
    }

    /// 跳过的、已经不在了的不算在"清理 …"里。
    private var appCachesToClean: Int64 {
        let clean = Set(appCachesPlan.clean.map(\.id))
        return appCaches.filter { clean.contains($0.item.id) }.reduce(0) { $0 + $1.bytes }
    }

    private var appCachesConfirmText: String {
        let plan = appCachesPlan
        var text = tr("把这些应用的网页、图形和脚本缓存移到废纸篓，聊天记录、登录和设置不动。")
        if !plan.quit.isEmpty {
            text += tr("\n\n会先退出 \(plan.quit.map(appName).joined(separator: tr("、")))，清完自动重新打开。")
        }
        if !plan.skip.isEmpty {
            text += tr("\n\n\(plan.skip.map(appName).joined(separator: tr("、"))) 还开着，这次跳过，退出后再清。")
        }
        return text
    }

    private func appName(_ item: CleanItem) -> String {
        let name = item.title.components(separatedBy: " · ").first ?? item.title
        return name.components(separatedBy: tr("（已卸载）")).first ?? name
    }

    private var leftoversRow: some View {
        let total = leftovers.reduce(0) { $0 + $1.bytes }
        let top = leftovers.sorted { $0.bytes > $1.bytes }.prefix(5)
            .map { "\(appName($0.item)) \(formatBytes($0.bytes))" }.joined(separator: " · ")
        return featureRow(icon: "trash.square", title: tr("已卸载应用留下的数据"),
                          detail: tr("应用删了，它的容器、设置和缓存还留着，算在\"系统数据\"里。") + "\n" + top,
                          bytes: total) {
            actionButton(id: "leftovers", title: tr("清理")) { confirmLeftovers = true }
        }
    }

    private var appCachesRow: some View {
        let top = appCaches.sorted { $0.bytes > $1.bytes }.prefix(5)
            .map { "\(appName($0.item)) \(formatBytes($0.bytes))" }.joined(separator: " · ")
        return featureRow(icon: "square.stack.3d.up", title: tr("应用内缓存"),
                          detail: appCaches.isEmpty ? tr("没有找到能清的应用内缓存")
                              : tr("飞书、VS Code 这类应用存在自己文件夹里的网页和图形缓存，算在\"系统数据\"里。") + "\n" + top,
                          bytes: appCachesTotal) {
            if !appCaches.isEmpty {
                actionButton(id: "appcache", title: tr("清理")) {
                    model.refreshRunningApps()
                    // 什么都清不了（只剩开着的应用的缓存）：不给"清理 0 KB"，说剩下什么、为什么
                    let plan = appCachesPlan
                    if let reason = plan.nothingToClean {
                        showAlert(reason, "")
                        if plan.skip.isEmpty { Task { await load() } }
                    } else {
                        confirmAppCaches = true
                    }
                }
            }
        }
    }

    private var chromeConfirmText: String {
        var steps = [tr("关掉 Chrome 设置里的\"端侧 AI\"，以后不再下载模型")]
        if chrome.modelBytes > 0 { steps.append(tr("把已经下载的模型（\(formatBytes(chrome.modelBytes))）移到废纸篓")) }
        if model.env.appQuitter.isRunning(ChromeOnDeviceAI.bundleID) {
            steps.insert(tr("先退出 Chrome，改完再打开（标签页没恢复的话按 ⌘⇧T 找回）"), at: 0)
        }
        return steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            + tr("\n\nChrome 的设置文件会先备份。以后想用，可以在 Chrome 设置 › 系统 › 端侧 AI 里再打开。")
    }

    private var chromeRow: some View {
        featureRow(icon: "globe", title: tr("Chrome 端侧 AI（Gemini Nano）"),
                   detail: !chrome.present ? tr("没有装 Chrome")
                       : chrome.disabled ? (chrome.modelBytes > 0 ? tr("已经关掉，但模型文件还在")
                           : chromeModelInTrash ? tr("已经关掉，模型已移到废纸篓（清空废纸篓后才腾出空间）")
                           : tr("已经关掉，没有模型文件"))
                       : tr("开着。Chrome 会在后台下载约 4 GB 的模型，只删文件会再下载回来"),
                   bytes: chrome.modelBytes) {
            if chrome.present && !(chrome.disabled && chrome.modelBytes == 0) {
                actionButton(id: "chrome", title: chrome.disabled ? tr("删除模型") : tr("关闭并删除")) { confirmChrome = true }
            } else if chrome.present {
                Badge(text: tr("已关闭"), color: .green)
            }
        }
    }

    @ViewBuilder
    private var simulatorRows: some View {
        if model.env.isFixture && !model.env.isDemo {
            featureRow(icon: "iphone", title: tr("iOS 模拟器系统"), detail: tr("测试家目录里不列（不会跑真实的 simctl）"), bytes: 0) {}
        } else if runtimes.isEmpty {
            featureRow(icon: "iphone", title: tr("iOS 模拟器系统"), detail: tr("没有下载的模拟器系统"), bytes: 0) {
                Badge(text: tr("没有"), color: .green)
            }
        } else {
            ForEach(runtimes) { runtime in
                featureRow(icon: "iphone", title: tr("\(runtime.name) 模拟器系统"),
                           detail: tr("Xcode 下载的，模拟器跑 App 用。") + (runtime.lastUsed.map { tr("上次使用：\(formatDate($0))") } ?? tr("没用过")),
                           bytes: runtime.bytes) {
                    actionButton(id: runtime.id, title: tr("删除")) { confirmRuntime = runtime }
                }
            }
        }
    }

    private var appleIntelligenceRow: some View {
        let locked = parts?.first { $0.id == "appleAI" }?.bytes ?? 0
        let detail: String = switch appleAI {
        case true: tr("开着。macOS 不允许其他应用替你关，点右边直接跳到那个开关")
        case false: tr("已经关了。剩下的模型文件在系统保护区（SIP），任何应用都删不了，macOS 需要空间时会自己删")
        case nil: tr("读不到开关状态。模型文件在系统保护区（SIP），任何应用都删不了，macOS 需要空间时会自己删")
        }
        return featureRow(icon: "apple.intelligence", title: tr("Apple 智能、Siri、听写和翻译"), detail: detail,
                          bytes: locked) {
            if appleAI == true {
                Button("打开设置") { NSWorkspace.shared.open(AppleIntelligence.settingsURL) }
            } else {
                // 和下面"系统数据里都有什么"里同一块的标签一样
                Badge(text: appleAI == false ? tr("已关闭") : tr("系统管理"), color: appleAI == false ? .green : .gray)
            }
        }
    }

    private func appleAppRow(_ app: AppleAppData) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                } else {
                    Image(systemName: "app").resizable().foregroundStyle(.secondary)
                }
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.headline)
                Text(app.consequence).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(formatBytes(app.bytes)).monospacedDigit().foregroundStyle(.secondary)
            actionButton(id: app.id, title: tr("删除数据…")) { confirmApple = app }
        }
        .padding(.vertical, 4)
    }

    private func featureRow(icon: String, title: String, detail: String, bytes: Int64,
                            @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon).font(.title2).frame(width: 30).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if bytes > 0 { Text(formatBytes(bytes)).monospacedDigit().foregroundStyle(.secondary) }
            action()
        }
        .padding(.vertical, 4)
    }

    private func actionButton(id: String, title: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            if busy == id { ProgressView().controlSize(.small) } else { Text(title) }
        }
        .buttonStyle(.borderedProminent)
        .disabled(busy != nil)
    }

    // MARK: - 拆分

    private func partRow(_ part: SystemDataPart) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(part.title).font(.headline)
                verdictBadge(part.verdict)
                Spacer()
                Text(part.bytes.map(formatBytes) ?? tr("没权限读")).monospacedDigit().foregroundStyle(.secondary)
            }
            Text(part.explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !part.top.isEmpty {
                Text(part.top.map { "\($0.name) \(formatBytes($0.bytes))" }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func verdictBadge(_ verdict: SystemDataPart.Verdict) -> some View {
        switch verdict {
        case .removable: Badge(text: tr("可以清"), color: .green)
        case .keep: Badge(text: tr("有用的数据"), color: .blue)
        case .locked: Badge(text: tr("系统管理"), color: .gray)
        }
    }

    private func growthBanner(_ change: SystemDataHistory.Change) -> some View {
        let growers = change.growers.prefix(3).map { "\($0.title) +\(formatBytes($0.bytes))" }.joined(separator: tr("，"))
        let when = formatDateTime(change.since)
        let text = change.total > 0
            ? tr("和 \(when) 比多了 \(formatBytes(change.total))") + (growers.isEmpty ? "" : tr("，主要是：\(growers)"))
            : tr("和 \(when) 比少了 \(formatBytes(-change.total))")
        return Label(text, systemImage: change.total > 0 ? "arrow.up.right" : "arrow.down.right")
            .foregroundStyle(change.total > 0 ? .orange : .green)
    }

    // MARK: - 动作

    private func load() async {
        let env = model.env
        let history = SystemDataHistory(fileURL: SystemDataHistory.defaultURL(home: env.home))
        // 先显示上次量的结果，新的量完再换上。
        if parts == nil, let cached = history.latest() {
            parts = cached.keys.sorted().compactMap { SystemDataScanner.part(id: $0, bytes: cached[$0], top: []) }
        }
        measuring = true
        let ai = ChromeOnDeviceAI(home: env.home)
        appleAI = AppleIntelligence.isEnabled(home: env.home)
        let scanner = SystemDataScanner(home: env.home, installedApps: model.installedApps,
                                        tempDirs: env.isFixture ? [] : SystemDataScanner.userTempDirs(),
                                        runner: env.isFixture ? nil : env.commandRunner)
        async let modelBytes = Task.detached { DiskUsage.allocatedSize(of: ai.modelDir).bytes }.value
        async let listed = env.isFixture ? [] : SimulatorRuntimes.list(runner: env.commandRunner)
        async let measured = Task.detached(priority: .userInitiated) { await scanner.measure() }.value
        let scanEnv = env.refreshedScanEnvironment()
        async let caches = Self.find(AppDataCachesProvider(), scanEnv)
        async let orphans = Self.find(UninstalledLeftoversProvider(), scanEnv)
        let home = env.home
        async let apple = Task.detached(priority: .userInitiated) { AppleApps.scan(home: home) }.value
        async let trashed = env.trashManager.deepCleanItemsInTrash()

        chrome = ChromeState(present: ai.isPresent, disabled: ai.isDisabled, modelBytes: await modelBytes)
        let modelPath = ai.modelDir.standardizedFileURL.path
        chromeModelInTrash = ((try? await trashed) ?? []).contains {
            $0.originalPath.map { URL(filePath: $0).standardizedFileURL.path } == modelPath
        }
        runtimes = await listed
        // 每份东西只算一行（已卸载应用的缓存不在"应用内缓存"里再算一遍）
        let (foundCaches, foundOrphans) = (await caches, await orphans)
        let modelDir = ai.modelDir
        let above = await Task.detached(priority: .userInitiated) {
            SystemDataRemovables(appCaches: foundCaches, leftovers: foundOrphans, chromeModel: modelDir)
        }.value
        appCaches = above.appCaches
        leftovers = above.leftovers
        appleApps = await apple.sorted { $0.bytes > $1.bytes }
        // 上面列出来能清的（这一页的、Chrome 端侧 AI 的模型、一键瘦身里建议清的），不能在下面又算成"有用的数据"
        let removable = above.paths(plus: model.items.filter { $0.safety == .safe }.flatMap(\.paths))
        let raw = await measured
        let fresh = await Task.detached(priority: .userInitiated) { scanner.excluding(removable, from: raw) }.value
        parts = fresh
        measuring = false
        let sizes = Dictionary(uniqueKeysWithValues: fresh.compactMap { p in p.bytes.map { (p.id, $0) } })
        let titles = Dictionary(uniqueKeysWithValues: fresh.map { ($0.id, $0.title) })
        change = try? history.record(sizes, titles: titles)
    }

    private func disableChromeAI() async {
        busy = "chrome"
        clearMessage()
        let env = model.env
        model.refreshRunningApps()
        let toggle = ChromeAISwitch(ai: ChromeOnDeviceAI(home: env.home), quitter: env.appQuitter,
                                    cleaner: env.makeCleaner(extraSoftPaths: []),
                                    backupDir: env.supportDirectory.appending(path: "Backups", directoryHint: .isDirectory))
        switch await toggle.disableAndRemove() {
        case .done(let freed):
            message = freed > 0
                ? tr("Chrome 端侧 AI 已关闭，模型（\(formatBytes(freed))）已移到废纸篓。到\"废纸篓\"页清空就能腾出空间")
                : tr("Chrome 端侧 AI 已关闭，以后不会再下载模型")
        case .chromeStillRunning:
            message = nil
            showAlert(tr("Chrome 没有退出"), tr("可能有没保存的网页内容。退出 Chrome 后再点一次，什么都还没改。"))
        case .failed(let why):
            showAlert(tr("没能完成"), why)
        }
        busy = nil
        await model.diskChanged()
        await load()
    }

    private func removeData(of app: AppleAppData) async {
        busy = app.id
        clearMessage()
        let env = model.env
        switch await AppleApps.remove(app, quitter: env.appQuitter, cleaner: env.makeCleaner(extraSoftPaths: [])) {
        case .done(let freed, let failed):
            if freed > 0 {
                message = tr("\(app.name)的数据（\(formatBytes(freed))）已移到废纸篓。到\"废纸篓\"页清空就能腾出空间")
            }
            if !failed.isEmpty {
                let more = failed.count > 5 ? tr("\n……等 \(failed.count) 项") : ""
                showAlert(freed > 0 ? tr("有一部分没能删除") : tr("没能删除"), failed.prefix(5).joined(separator: "\n") + more)
            }
        case .stillRunning:
            showAlert(tr("\(app.name)没有退出"), tr("可能有没保存的内容。先退出\(app.name)再点一次，什么都还没删。"))
        }
        busy = nil
        await model.diskChanged()
        await load()
    }

    private func delete(_ runtime: SimulatorRuntime) async {
        busy = runtime.id
        clearMessage()
        let report = await model.clean([runtime.deleteItem], origin: .manual)
        switch report.outcomes.first?.status {
        case .done: message = tr("已删除 \(runtime.name) 模拟器系统，腾出 \(formatBytes(runtime.bytes))")
        case .partial(_, let failures): showAlert(tr("有一部分没能删除"), failures.map(\.reason).joined(separator: "\n"))
        case .failed(let why): showAlert(tr("没能删除"), why)
        case .skipped, .none: showAlert(tr("没能删除"), tr("模拟器正在使用，先退出 Simulator 和 Xcode 再试"))
        }
        busy = nil
        await load()
    }

    private nonisolated static func find(_ provider: some ItemProvider, _ env: ScanEnvironment) async -> [CleanItem] {
        await Task.detached(priority: .userInitiated) {
            (try? await provider.items(in: env).items) ?? []
        }.value
    }

    private func cleanAppCaches() async {
        busy = "appcache"
        clearMessage()
        let env = model.env
        model.refreshRunningApps()
        let cleanup = AppCacheCleanup(quitter: env.appQuitter, cleaner: env.makeCleaner(extraSoftPaths: []))
        let result = await cleanup.run(appCaches.map(\.item))
        message = result.message
        messageTone = result.tone
        busy = nil
        await model.diskChanged()
        await load()
    }

    private func cleanLeftovers() async {
        busy = "leftovers"
        clearMessage()
        // 和一键瘦身一样按规则清：受保护的（聊天记录之类）即使猜错了也不会被删
        let report = await model.clean(leftovers.map(\.item), origin: .rule)
        message = tr("已卸载应用留下的 \(formatBytes(report.bytes)) 已移到废纸篓。到\"废纸篓\"页清空就能腾出空间")
        busy = nil
        await load()
    }

    private func clearMessage() {
        message = nil
        messageTone = .success
    }

    private func showAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}
