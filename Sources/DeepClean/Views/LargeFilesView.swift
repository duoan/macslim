import AppKit
import DeepCleanCore
import SwiftUI

struct LargeFilesView: View {
    @Environment(AppModel.self) private var model
    /// 永远不自动勾选。
    @State private var selection: Set<URL> = []
    @State private var deleteRequest: [ManualDeleteTarget]?
    @State private var busy = false
    @State private var report: ReportBox?

    private var files: [LargeFile] { model.largeFiles ?? [] }
    private var selected: [LargeFile] { files.filter { selection.contains($0.url) } }
    private var selectedCloud: [LargeFile] { selected.filter(\.isUbiquitous) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.largeFiles == nil {
                ContentUnavailableView {
                    Label(model.isScanningLargeFiles ? "正在扫描…" : "大文件与旧文件", systemImage: "doc.badge.ellipsis")
                } description: {
                    Text("找出 500 MB 以上的文件，以及 100 MB 以上、半年没用过的文件。扫描不会改动任何文件。")
                } actions: {
                    if !model.isScanningLargeFiles {
                        Button("开始扫描") { model.scanLargeFiles() }.buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxHeight: .infinity)
            } else if files.isEmpty {
                ContentUnavailableView("没有找到大文件", systemImage: "checkmark.circle")
                    .frame(maxHeight: .infinity)
            } else {
                table
            }
            Divider()
            footer
        }
        .manualDeleteConfirm($deleteRequest) { targets in trash(targets) }
        .sheet(item: $report) { box in CleanReportSheet(report: box.report) }
    }

    private var header: some View {
        HStack {
            if model.isScanningLargeFiles {
                ProgressView().controlSize(.small)
                Text("已检查 \(model.largeFilesChecked) 个文件").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("取消") { model.cancelLargeFileScan() }
            } else if model.largeFiles != nil {
                Text("找到 \(files.count) 个，共 \(formatBytes(files.reduce(0) { $0 + $1.bytes }))")
                Spacer()
                Button("重新扫描") {
                    selection = []
                    model.scanLargeFiles()
                }
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var table: some View {
        Table(files, selection: $selection) {
            TableColumn("名称") { f in
                HStack(spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: f.url.path))
                        .resizable()
                        .frame(width: 16, height: 16)
                    Text(f.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    if f.isUbiquitous {
                        Image(systemName: "icloud").foregroundStyle(.secondary).help("iCloud 文件")
                    }
                    if f.protection == .hard {
                        Image(systemName: "lock.fill").foregroundStyle(.secondary).help("受保护，不能删除")
                    }
                }
            }
            TableColumn("大小") { f in Text(formatBytes(f.bytes)).monospacedDigit() }
                .width(min: 70, ideal: 80, max: 100)
            TableColumn("最后使用") { f in
                Text(f.lastUsed == .distantPast ? tr("未知") : f.lastUsed.formatted(date: .abbreviated, time: .omitted))
            }
            .width(min: 90, ideal: 110, max: 130)
            TableColumn("位置") { f in
                Text(displayPath(f.url.deletingLastPathComponent()))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .contextMenu(forSelectionType: URL.self) { urls in
            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
        }
    }

    private var footer: some View {
        HStack {
            Text("ⓘ 移到废纸篓后，要清空废纸篓才会真正释放空间")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("已选 \(formatBytes(selected.reduce(0) { $0 + $1.bytes }))").monospacedDigit()
            if busy { ProgressView().controlSize(.small) }
            if selectedCloud.isEmpty {
                Button("移到废纸篓") { requestTrash() }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty || busy)
            } else {
                Button("移到废纸篓") { requestTrash() }
                    .disabled(busy)
                Button("移除下载") { evict(selectedCloud) }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                    .help("只删掉这台 Mac 上的副本，文件留在 iCloud 里，需要时会重新下载")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func displayPath(_ url: URL) -> String {
        // 两边都解析符号链接：/private/tmp 和 /tmp 是同一个地方。
        let home = model.env.home.resolvingSymlinksInPath().path
        let path = url.resolvingSymlinksInPath().path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    private func requestTrash() {
        deleteRequest = selected.map {
            ManualDeleteTarget(url: $0.url, bytes: $0.bytes, protection: $0.protection, isUbiquitous: $0.isUbiquitous)
        }
    }

    private func trash(_ targets: [ManualDeleteTarget]) {
        busy = true
        Task {
            let r = await model.clean(targets.map { $0.cleanItem(ruleID: "manual.largeFile") }, origin: .manual)
            finish(r)
        }
    }

    private func evict(_ files: [LargeFile]) {
        busy = true
        Task {
            let r = await Evictor(ubiquity: SystemUbiquity(), history: model.env.history).evict(files)
            await model.refreshOverview()
            finish(r)
        }
    }

    private func finish(_ r: CleanReport) {
        let done = Set(r.outcomes.compactMap { o -> URL? in
            if case .done = o.status { return o.item.paths.first }
            return nil
        })
        model.largeFiles?.removeAll { done.contains($0.url) }
        selection.subtract(done)
        busy = false
        report = ReportBox(report: r)
    }
}
