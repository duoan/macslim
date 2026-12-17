import AppKit
import Charts
import DeepCleanCore
import SwiftUI

struct SpaceLensView: View {
    @Environment(AppModel.self) private var model
    /// 从磁盘根（测试家目录时是家目录）往下点进去的路径；空表示根本身。
    @State private var stack: [URL] = []
    /// 鼠标停在哪一块上（只用来在中间显示它的名字，不会点进去）。
    @State private var hovered: String?
    @State private var deleteRequest: [ManualDeleteTarget]?
    @State private var report: ReportBox?
    @State private var busy = false

    private static let palette: [Color] = [.blue, .purple, .pink, .orange, .yellow, .green, .teal, .cyan, .indigo, .mint, .red, .brown]

    private var root: URL { model.env.diskMapRoot }
    private var current: URL { stack.last ?? root }
    private var level: SpaceLevel? { model.spaceCache[current] }

    /// 根那一层的名字：磁盘名（Macintosh HD），测试家目录时叫"家目录"。
    private var rootName: String {
        if root == model.env.home { return tr("家目录") }
        return (try? root.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? "Macintosh HD"
    }
    private var currentName: String { stack.isEmpty ? rootName : current.lastPathComponent }

    var body: some View {
        VStack(spacing: 0) {
            breadcrumb
            Divider()
            if let level, level.pending.isEmpty,
               let state = SpaceLens.emptyState(nodes: level.nodes, unreadable: level.unreadable, gone: level.gone,
                                                hidden: level.hidden) {
                // 空的环什么也说明不了
                emptyView(state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let level {
                content(level)
            } else {
                VStack(spacing: 6) {
                    ProgressView("正在计算 \(currentName) 里每一项的大小…")
                    if stack.isEmpty, root != model.env.home {
                        Text("整个磁盘要量一会儿，量完会记住").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .task(id: current) { await model.loadSpace(current) }
        .manualDeleteConfirm($deleteRequest) { targets in
            run { await model.clean(targets.map { $0.cleanItem(ruleID: "manual.spaceLens") }, origin: .manual) }
        }
        .sheet(item: $report) { box in CleanReportSheet(report: box.report) }
    }

    @ViewBuilder
    private func emptyView(_ state: SpaceEmptyState) -> some View {
        switch state {
        case .gone:
            // 在别处删掉了：不是权限问题。回到还在的最近一层（那一层会重新量）
            let back = SpaceLens.existing(Array(stack.dropLast()))
            ContentUnavailableView {
                Label("这个文件夹已经不在了", systemImage: "questionmark.folder")
            } description: {
                Text("可能在别的地方被删掉或移走了。")
            } actions: {
                if !stack.isEmpty {
                    Button(tr("回到 \(back.last?.lastPathComponent ?? rootName)")) { stack = back }
                }
            }
        case .unreadable:
            ContentUnavailableView(tr("没有权限读这个文件夹"), systemImage: "lock")
        case .empty:
            ContentUnavailableView(tr("这个文件夹是空的"), systemImage: "folder")
        case .nothingTakesSpace:
            // 0 字节的不列（见 SpaceLens.listed），但它们在，不能说"是空的"
            ContentUnavailableView(tr("这里的东西都不占空间"), systemImage: "folder",
                                   description: Text("里面只有空文件、空文件夹或替身"))
        }
    }

    // MARK: - 面包屑

    /// 面包屑里的一格：某一层，或者收起来的中间几层（"…"菜单）。
    private enum CrumbItem { case level(Int), more([Int]) }

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            if !stack.isEmpty {
                Button { _ = stack.popLast() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
            }
            // 一行放得下就每层都显示；放不下就只留根、上一层和当前这一层，中间几层收进"…"菜单。
            // 以前全都挤在一行里：当前这一层名字很长时，上面几层被挤成几个点宽，再深一层就整个不见了。
            ViewThatFits(in: .horizontal) {
                trail(SpaceLens.breadcrumb(depth: stack.count, collapsed: false))
                trail(SpaceLens.breadcrumb(depth: stack.count, collapsed: true))
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            // 右边的按钮和数字不缩，窗口窄时让面包屑缩（见 crumb）
            HStack(spacing: 4) {
                if root != model.env.home {
                    Button { stack = SpaceLens.steps(from: root, to: model.env.home) } label: {
                        Label("家目录", systemImage: "house")
                    }
                    .disabled(stack.last == model.env.home)
                }
                if let level {
                    if !level.pending.isEmpty {
                        ProgressView().controlSize(.small)
                        Text("还在量 \(level.pending.count) 项").foregroundStyle(.secondary)
                            .help(level.pending.prefix(20).joined(separator: "\n"))
                    }
                    Text(formatBytes(level.nodes.reduce(0) { $0 + $1.bytes } + level.hidden))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Button("重新计算") { Task { await model.loadSpace(current, force: true) } }
                    .disabled(level == nil || level?.pending.isEmpty == false)
            }
            .fixedSize()
            .layoutPriority(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func trail(_ crumbs: SpaceBreadcrumb) -> some View {
        let items = crumbs.leading.map(CrumbItem.level) + (crumbs.hidden.isEmpty ? [] : [.more(crumbs.hidden)])
            + crumbs.trailing.map(CrumbItem.level)
        return HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                if i > 0 {
                    // 只是分隔符；不藏起来的话旁白会把它念成"前进"
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                switch item {
                case .level(let depth): crumb(depth)
                case .more(let depths): moreMenu(depths)
                }
            }
        }
    }

    /// 第 depth 层的名字（0 是根）。
    private func levelName(_ depth: Int) -> String {
        depth == 0 ? rootName : stack[depth - 1].lastPathComponent
    }

    /// 名字很长、窗口又窄时只占一行，从中间截断；前面几层先缩，当前这一层最后缩，
    /// 但都不窄于 CrumbWidth 的下限，不会被挤成一条缝。停在上面看全名。
    private func crumb(_ depth: Int) -> some View {
        let title = levelName(depth)
        let isCurrent = depth == stack.count
        return CrumbWidth(floor: 60) {
            Button { stack = Array(stack.prefix(depth)) } label: {
                Text(verbatim: title).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.borderless)
            .fontWeight(isCurrent ? .semibold : .regular)
            .foregroundStyle(isCurrent ? .primary : .secondary)
            .help(title)
        }
        .layoutPriority(isCurrent ? 1 : 0)
    }

    /// 收起来的中间几层，从上到下列出来，选哪层就回到哪层。
    private func moreMenu(_ depths: [Int]) -> some View {
        Menu {
            ForEach(depths, id: \.self) { depth in
                Button(levelName(depth)) { stack = Array(stack.prefix(depth)) }
            }
        } label: {
            Label("上层文件夹", systemImage: "ellipsis").labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("上层文件夹")
    }

    // MARK: - 图和列表

    private func content(_ level: SpaceLevel) -> some View {
        let slices = SpaceLens.slices(level.nodes, hidden: level.hidden)
        let colors = Dictionary(uniqueKeysWithValues: slices.enumerated().map { i, s in
            (s.id, s.node == nil ? Color.gray : Self.palette[i % Self.palette.count])
        })
        let biggest = max(level.nodes.first?.bytes ?? 1, level.hidden, 1)
        // 环形图占三成左右，剩下的都给列表：窄窗口里名字不用被截成"Applicati…Support"
        return GeometryReader { geo in
            HStack(spacing: 0) {
                donut(slices, colors: colors)
                    .frame(width: min(300, max(170, geo.size.width * 0.3)))
                    .padding(16)
                Divider()
                List {
                    ForEach(SpaceLens.listed(level.nodes)) { node in
                        row(node, color: colors[node.url.path], total: biggest)
                    }
                    if level.hidden > 0 { hiddenRow(level.hidden, total: biggest) }
                }
                .layoutPriority(1)
            }
        }
    }

    private func donut(_ slices: [SpaceSlice], colors: [String: Color]) -> some View {
        let focus = slices.first { $0.id == hovered }
        return Chart(slices) { s in
            SectorMark(angle: .value("大小", Double(s.bytes)), innerRadius: .ratio(0.5), angularInset: 1)
                .foregroundStyle(colors[s.id] ?? .gray)
                .opacity(hovered == nil || hovered == s.id ? 1 : 0.45)
        }
        .chartLegend(.hidden)
        .chartBackground { proxy in
            GeometryReader { geo in
                if let frame = proxy.plotFrame {
                    let rect = geo[frame]
                    VStack(spacing: 2) {
                        // 名字一般没有空格（AndroidStudio2025.1），折行会断在字中间：一行放不下先缩小，再从中间省略
                        Text(focus?.name ?? currentName).font(.headline)
                            .lineLimit(1).minimumScaleFactor(0.7).truncationMode(.middle)
                        Text(formatBytes(focus?.bytes ?? slices.reduce(0) { $0 + $1.bytes }))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(maxWidth: rect.width * 0.45)
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        // 只有真的点下去才进入文件夹。以前用 chartAngleSelection，它在 Mac 上跟着鼠标走：
        // 图一出来正好在鼠标下面，就会自己一层层钻进去。
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point): hovered = slice(at: point, proxy: proxy, geo: geo, slices: slices)?.id
                        case .ended: hovered = nil
                        }
                    }
                    .onTapGesture { point in
                        if let node = slice(at: point, proxy: proxy, geo: geo, slices: slices)?.node, node.canDrillIn {
                            hovered = nil
                            stack.append(node.url)
                        }
                    }
            }
        }
    }

    /// 环上这个点是哪一块（点在中间的洞里或环外面就是 nil）。Swift Charts 的饼图从 12 点钟方向顺时针画。
    private func slice(at point: CGPoint, proxy: ChartProxy, geo: GeometryProxy, slices: [SpaceSlice]) -> SpaceSlice? {
        guard let frame = proxy.plotFrame else { return nil }
        let rect = geo[frame]
        let dx = point.x - rect.midX, dy = point.y - rect.midY
        let radius = min(rect.width, rect.height) / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance <= radius, distance >= radius * 0.5 else { return nil }
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        return SpaceLens.slice(atFraction: angle / (2 * .pi), in: slices)
    }

    private func hiddenRow(_ bytes: Int64, total: Int64) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Color.gray).frame(width: 8, height: 8)
            Image(systemName: "lock").frame(width: 16, height: 16).foregroundStyle(.secondary)
            Text("系统保留、快照和读不到的").lineLimit(1).foregroundStyle(.secondary).layoutPriority(1)
            Spacer()
            GeometryReader { geo in
                Capsule().fill(Color.gray.opacity(0.5))
                    .frame(width: geo.size.width * CGFloat(Double(bytes) / Double(total)), height: 6)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(width: 50)
            Text(formatBytes(bytes)).monospacedDigit().foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
        }
        .help(tr("磁盘已经用掉、但哪个文件夹都没算进去的部分：本地快照、虚拟内存、系统更新、恢复系统，以及没有权限读的文件夹"))
    }

    private func row(_ node: SpaceNode, color: Color?, total: Int64) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color ?? .gray.opacity(0.4)).frame(width: 8, height: 8)
            Image(nsImage: NSWorkspace.shared.icon(forFile: node.url.path))
                .resizable()
                .frame(width: 16, height: 16)
            Text(node.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if node.canDrillIn {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            Spacer()
            GeometryReader { geo in
                Capsule().fill((color ?? .gray).opacity(0.5))
                    .frame(width: geo.size.width * CGFloat(Double(node.bytes) / Double(total)), height: 6)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(width: 50)
            Text(formatBytes(node.bytes)).monospacedDigit().foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
        }
        .contentShape(Rectangle())
        .onTapGesture { if node.canDrillIn { stack.append(node.url) } }
        .contextMenu { menu(for: node) }
    }

    @ViewBuilder
    private func menu(for node: SpaceNode) -> some View {
        Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
        // 家目录和应用程序文件夹以外的（系统文件）只能看，不能删
        if model.env.policy.isWithinAllowedRoots(node.url) {
            Divider()
            Button("移到废纸篓…") { Task { deleteRequest = [await target(node)] } }
        }
        if SystemUbiquity().isUbiquitous(node.url) {
            Button("移除下载") {
                let file = LargeFile(url: node.url, bytes: node.bytes, lastUsed: Date(), isPackage: node.isPackage,
                                     isUbiquitous: true, protection: model.env.policy.protection(within: node.url))
                run { await model.evict([file]) }
            }
        }
    }

    private var footer: some View {
        HStack {
            if let level, !level.unreadable.isEmpty {
                Label("\(level.unreadable.count) 个位置无权限，已跳过", systemImage: "lock")
                    .foregroundStyle(.secondary)
                    .help(level.unreadable.prefix(20).map(\.path).joined(separator: "\n"))
                if !model.hasFullDiskAccess {
                    Button("去设置") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettings) }
                }
            }
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            Text("点文件夹进入下一层；右键可以在 Finder 中显示或删除").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - 动作

    /// 判断保护级别要在文件夹里找照片图库，大文件夹要走一会儿：放到主线程外面，界面不卡。
    private func target(_ node: SpaceNode) async -> ManualDeleteTarget {
        let policy = model.env.policy
        return await Task.detached(priority: .userInitiated) {
            ManualDeleteTarget(url: node.url, bytes: node.bytes, protection: policy.protection(within: node.url),
                               isUbiquitous: SystemUbiquity().isUbiquitous(node.url),
                               protectedInside: policy.protectedChildren(within: node.url))
        }.value
    }

    private func run(_ action: @escaping @MainActor () async -> CleanReport) {
        busy = true
        Task {
            // model.clean / evict 里已经调了 diskChanged：整张地图作废、概览刷新
            let r = await action()
            busy = false
            report = ReportBox(report: r)
            await model.loadSpace(current)
        }
    }
}

/// 面包屑的一格：地方够就是名字本身那么宽；挤的时候跟着缩（名字从中间截断），但不窄于 floor。
/// 名字本来就比 floor 短的照原样，不会在后面多出空白。frame(minWidth:) 做不到后面这一点。
private struct CrumbWidth: Layout {
    var floor: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let natural = child.sizeThatFits(.unspecified)
        let width = min(max(proposal.width ?? natural.width, min(natural.width, floor)), natural.width)
        return CGSize(width: width, height: natural.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
                              proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
