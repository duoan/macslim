import AppKit
import DeepCleanCore
import SwiftUI

/// 一键瘦身（categories 为 nil）、开发者垃圾、应用缓存三页共用。
/// 后两页的"扫描"跑的也是完整一键瘦身，只是只显示对应类别。
struct ScanResultsView: View {
    let categories: Set<CleanCategory>?
    @Environment(AppModel.self) private var model
    @State private var confirmIrreversible = false
    @State private var cleaning = false
    @State private var report: ReportBox?
    @State private var showNotRecommended = false

    private var visibleItems: [CleanItem] {
        model.items.filter { categories?.contains($0.category) ?? true }
    }

    private var selectedItems: [CleanItem] {
        visibleItems.filter { model.selection.contains($0.id) }
    }

    private var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.lastResult == nil {
                ContentUnavailableView {
                    Label(model.isScanning ? "正在扫描…" : "还没有扫描", systemImage: "sparkles")
                } description: {
                    Text("扫描不会改动任何文件。")
                } actions: {
                    if !model.isScanning { Button("开始扫描") { model.startScan() }.buttonStyle(.borderedProminent) }
                }
                .frame(maxHeight: .infinity)
            } else if visibleItems.isEmpty {
                ContentUnavailableView("这里没有需要清理的东西", systemImage: "checkmark.circle",
                                       description: Text("都很干净。过一阵子可以再扫描一次。"))
                    .frame(maxHeight: .infinity)
            } else {
                resultsList
            }
            Divider()
            footer
        }
        .confirmationDialog("以下项目会被直接删除，无法恢复：", isPresented: $confirmIrreversible, titleVisibility: .visible) {
            Button("继续清理", role: .destructive) { clean() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(selectedItems.filter { !$0.isReversible }.map(\.title).joined(separator: "\n"))
        }
        // 清理完不用在这里重新扫描：model.clean 已经在后台重新扫了
        .sheet(item: $report) { box in
            CleanReportSheet(report: box.report)
        }
    }

    private var header: some View {
        HStack {
            if case .scanning(let p) = model.scanState {
                ProgressView(value: Double(p.finished), total: Double(max(p.total, 1)))
                    .frame(maxWidth: 260)
                Text("正在扫描…").foregroundStyle(.secondary)
                Spacer()
                Button("取消") { model.cancelScan() }
            } else if let result = model.lastResult {
                let recommended = visibleItems.filter { $0.safety == .safe }
                Text("建议清理 \(recommended.count) 项，共 \(formatBytes(recommended.reduce(Int64(0)) { $0 + $1.bytes }))")
                Text(result.duration < .seconds(1) ? tr("扫描耗时不到 1 秒")
                     : tr("扫描耗时 \(result.duration.formatted(.units(allowed: [.seconds], width: .abbreviated)))"))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("重新扫描") { model.startScan() }
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var resultsList: some View {
        List {
            let recommended = visibleItems.filter { $0.safety == .safe }
            let notRecommended = visibleItems.filter { $0.safety == .review }
            ForEach(CleanCategory.allCases.filter { c in recommended.contains { $0.category == c } }, id: \.self) { category in
                let items = recommended.filter { $0.category == category }
                Section {
                    ForEach(items) { CleanItemRow(item: $0) }
                } header: {
                    HStack {
                        Text(category.displayName)
                        Spacer()
                        Text(formatBytes(items.reduce(0) { $0 + $1.bytes })).monospacedDigit()
                    }
                }
            }
            if !notRecommended.isEmpty {
                // 应用判断现在不该清的（最近还在用、清了会自己下载回来……），理由写在每一行；想清也可以勾上。
                Section {
                    DisclosureGroup(isExpanded: $showNotRecommended) {
                        ForEach(notRecommended) { CleanItemRow(item: $0) }
                    } label: {
                        HStack {
                            Text("不建议清理（\(notRecommended.count) 项）")
                            Spacer()
                            Text(formatBytes(notRecommended.reduce(0) { $0 + $1.bytes })).monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            // 只列这一页的类别里跳过的；为什么跳过（无权限、拆不开、扫描失败）每一行自己说
            if let skipped = model.lastResult?.skipped(in: categories), !skipped.isEmpty {
                Section {
                    DisclosureGroup("\(skipped.count) 个位置已跳过") {
                        ForEach(skipped, id: \.self) { s in
                            Text(verbatim: "\(model.env.displayPath(s.url))  —  \(s.reason)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("ⓘ 移到废纸篓后，要清空废纸篓才会真正释放空间")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("已选 \(formatBytes(selectedBytes))").monospacedDigit()
            Button {
                if selectedItems.contains(where: { !$0.isReversible }) {
                    confirmIrreversible = true
                } else {
                    clean()
                }
            } label: {
                if cleaning { ProgressView().controlSize(.small) } else { Text("移到废纸篓") }
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedItems.isEmpty || cleaning || model.isScanning)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func clean() {
        let items = selectedItems
        cleaning = true
        Task {
            let r = await model.clean(items, origin: .rule)
            model.selection.subtract(items.map(\.id))
            cleaning = false
            // 选中的全都已经在别处清掉了：没什么可报告的，列表会随重新扫描更新
            if !r.outcomes.isEmpty { report = ReportBox(report: r) }
        }
    }
}

struct ReportBox: Identifiable {
    let id = UUID()
    let report: CleanReport
}

struct CleanReportSheet: View {
    let report: CleanReport
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("清理完成：处理了 \(formatBytes(report.bytes))").font(.title2.bold())
            List {
                section(tr("已完成"), report.outcomes.filter { if case .done = $0.status { true } else { false } })
                section(tr("部分完成"), report.outcomes.filter { if case .partial = $0.status { true } else { false } })
                section(tr("已跳过"), report.outcomes.filter { if case .skipped = $0.status { true } else { false } })
                section(tr("失败"), report.outcomes.filter { if case .failed = $0.status { true } else { false } })
            }
            .frame(minHeight: 220)
            Text("ⓘ 移到废纸篓后，要清空废纸篓才会真正释放空间")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("去废纸篓") {
                    model.section = .trash
                    dismiss()
                }
                Button("好") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 440)
    }

    @ViewBuilder
    private func section(_ title: String, _ outcomes: [CleanOutcome]) -> some View {
        if !outcomes.isEmpty {
            Section(title) {
                ForEach(outcomes, id: \.item.id) { o in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(o.item.title)
                            Spacer()
                            Text(detail(o.status)).foregroundStyle(.secondary)
                        }
                        // 部分完成：没动的路径逐条列出来，不然看起来像全清了
                        ForEach(notMoved(o.status), id: \.self) { f in
                            Text(verbatim: "\(model.env.displayPath(f.url))：\(f.reason)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
        }
    }

    private func detail(_ status: CleanStatus) -> String {
        switch status {
        case .done(let bytes): formatBytes(bytes)
        case .partial(let bytes, let failures): tr("\(formatBytes(bytes))，\(failures.count) 项没删")
        case .skipped(.appRunning(let ids)): tr("需先退出 \(ids.map(model.appName(for:)).joined(separator: tr("、")))")
        case .skipped(.protected): tr("受保护")
        case .skipped(.appNotRemoved): tr("应用本身没删掉，残留文件没动")
        case .failed(let message): message
        }
    }

    private func notMoved(_ status: CleanStatus) -> [PathFailure] {
        if case .partial(_, let failures) = status { return failures }
        return []
    }
}
