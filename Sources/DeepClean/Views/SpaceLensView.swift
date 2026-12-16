import AppKit
import Charts
import DeepCleanCore
import SwiftUI

struct SpaceLensView: View {
    @Environment(AppModel.self) private var model
    /// 从家目录往下点进去的路径；空表示家目录本身。
    @State private var stack: [URL] = []
    @State private var selectedAngle: Double?
    @State private var deleteRequest: [ManualDeleteTarget]?
    @State private var report: ReportBox?
    @State private var busy = false

    private static let palette: [Color] = [.blue, .purple, .pink, .orange, .yellow, .green, .teal, .cyan, .indigo, .mint, .red, .brown]

    private var current: URL { stack.last ?? model.env.home }
    private var level: SpaceLevel? { model.spaceCache[current] }

    var body: some View {
        VStack(spacing: 0) {
            breadcrumb
            Divider()
            if let level {
                content(level)
            } else {
                ProgressView("正在计算 \(current.lastPathComponent) 里每一项的大小…")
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

    // MARK: - 面包屑

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            Button { _ = stack.popLast() } label: { Image(systemName: "chevron.left") }
                .disabled(stack.isEmpty)
                .buttonStyle(.borderless)
            crumb("~", depth: 0)
            ForEach(Array(stack.enumerated()), id: \.offset) { i, url in
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                crumb(url.lastPathComponent, depth: i + 1)
            }
            Spacer()
            if let level {
                Text(formatBytes(level.nodes.reduce(0) { $0 + $1.bytes })).monospacedDigit().foregroundStyle(.secondary)
            }
            Button("重新计算") { Task { await model.loadSpace(current, force: true) } }
                .disabled(level == nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func crumb(_ title: String, depth: Int) -> some View {
        Button(title) { stack = Array(stack.prefix(depth)) }
            .buttonStyle(.borderless)
            .fontWeight(depth == stack.count ? .semibold : .regular)
            .foregroundStyle(depth == stack.count ? .primary : .secondary)
    }

    // MARK: - 图和列表

    private func content(_ level: SpaceLevel) -> some View {
        let slices = SpaceLens.slices(level.nodes)
        let colors = Dictionary(uniqueKeysWithValues: slices.enumerated().map { i, s in
            (s.id, s.node == nil ? Color.gray : Self.palette[i % Self.palette.count])
        })
        return HStack(spacing: 0) {
            donut(slices, colors: colors)
                .frame(minWidth: 200, idealWidth: 260, maxWidth: 300)
                .padding(16)
            Divider()
            List(level.nodes) { node in
                row(node, color: colors[node.url.path], total: max(level.nodes.first?.bytes ?? 1, 1))
            }
        }
    }

    private func donut(_ slices: [SpaceSlice], colors: [String: Color]) -> some View {
        Chart(slices) { s in
            SectorMark(angle: .value("大小", Double(s.bytes)), innerRadius: .ratio(0.5), angularInset: 1)
                .foregroundStyle(colors[s.id] ?? .gray)
        }
        .chartLegend(.hidden)
        .chartAngleSelection(value: $selectedAngle)
        .chartBackground { proxy in
            GeometryReader { geo in
                if let frame = proxy.plotFrame {
                    let rect = geo[frame]
                    VStack(spacing: 2) {
                        Text(stack.isEmpty ? tr("家目录") : current.lastPathComponent).font(.headline).lineLimit(1)
                        Text(formatBytes(slices.reduce(0) { $0 + $1.bytes })).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(maxWidth: rect.width * 0.45)
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .onChange(of: selectedAngle) { _, angle in
            guard let angle else { return }
            selectedAngle = nil
            var running = 0.0
            for s in slices {
                running += Double(s.bytes)
                if angle <= running {
                    if let node = s.node, node.canDrillIn { stack.append(node.url) }
                    return
                }
            }
        }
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
        Divider()
        Button("移到废纸篓…") { deleteRequest = [target(node)] }
        if SystemUbiquity().isUbiquitous(node.url) {
            Button("移除下载") {
                let file = LargeFile(url: node.url, bytes: node.bytes, lastUsed: Date(), isPackage: node.isPackage,
                                     isUbiquitous: true, protection: model.env.policy.protection(within: node.url))
                run { await Evictor(ubiquity: SystemUbiquity(), history: model.env.history).evict([file]) }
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

    private func target(_ node: SpaceNode) -> ManualDeleteTarget {
        ManualDeleteTarget(url: node.url, bytes: node.bytes, protection: model.env.policy.protection(within: node.url),
                           isUbiquitous: SystemUbiquity().isUbiquitous(node.url),
                           protectedInside: model.env.policy.protectedChildren(within: node.url))
    }

    private func run(_ action: @escaping @MainActor () async -> CleanReport) {
        busy = true
        Task {
            let r = await action()
            model.invalidateSpace(along: [model.env.home] + stack)
            await model.refreshOverview()
            busy = false
            report = ReportBox(report: r)
            await model.loadSpace(current)
        }
    }
}
