import AppKit
import DeepCleanCore
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var records: [HistoryRecord] = []
    @State private var inTrash: [HistoryRecord] = []
    @State private var restoreSummary: String?
    /// 展开了的清理会话。
    @State private var expanded: Set<UUID> = []

    private struct CleanSession: Identifiable {
        let id: UUID
        let date: Date
        let records: [HistoryRecord]
        /// 失败的不算。
        var done: [HistoryRecord] { records.filter { $0.kind != .failed } }
        var bytes: Int64 { done.reduce(0) { $0 + $1.bytes } }
        /// 全是移到废纸篓的（没有直接删除、移除下载的）：空间要等清空废纸篓才腾出来，不能说"回收"。
        var trashedOnly: Bool { done.allSatisfy { $0.kind == .trashed } }
        /// 清了哪些东西：一项有好几个路径时只算一次（恢复结果也这样算）。
        var titles: [String] { HistoryRecord.itemTitles(done.isEmpty ? records : done) }
    }

    /// 清理会话：有移到废纸篓、执行命令、移除下载或失败记录的会话（恢复和清空本身不算会话）。
    private var sessions: [CleanSession] {
        let cleaning = records.filter { [.trashed, .commandRun, .evicted, .failed].contains($0.kind) }
        return Dictionary(grouping: cleaning, by: \.sessionID)
            .map { CleanSession(id: $0.key, date: $0.value.map(\.date).min() ?? .distantPast, records: $0.value) }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        Group {
            if sessions.isEmpty {
                ContentUnavailableView("还没有清理记录", systemImage: "clock.arrow.circlepath")
            } else {
                // 自己做展开，不用 DisclosureGroup：它展开长的记录时会自动滚动，第一行被挡在记录标题下面。
                // 这里展开只是在下面插入几行，列表不动。
                List {
                    ForEach(sessions) { session in
                        sessionLabel(session)
                        if expanded.contains(session.id) {
                            ForEach(session.records) { r in recordRow(r).padding(.leading, 22) }
                        }
                    }
                }
            }
        }
        .task { await load() }
        .alert("恢复结果", isPresented: Binding(get: { restoreSummary != nil }, set: { if !$0 { restoreSummary = nil } })) {
            Button("好") { restoreSummary = nil }
        } message: {
            Text(restoreSummary ?? "")
        }
    }

    private func sessionLabel(_ session: CleanSession) -> some View {
        let restorable = inTrash.filter { $0.sessionID == session.id }
        let isExpanded = expanded.contains(session.id)
        let toggle = {
            if isExpanded { expanded.remove(session.id) } else { expanded.insert(session.id) }
        }
        return HStack {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 14)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.date.formatted(date: .abbreviated, time: .shortened)).fontWeight(.medium)
                Text(session.trashedOnly ? tr("移到废纸篓 \(formatBytes(session.bytes))") : tr("处理了 \(formatBytes(session.bytes))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(summary(session.titles))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button("恢复") { Task { await restore(restorable) } }
                .disabled(restorable.isEmpty)
                // 和"等 N 项"、恢复结果一样按项目算，不按路径
                .help(restorable.isEmpty ? "这次清理的项目已经不在废纸篓里了"
                      : "把还在废纸篓里的 \(HistoryRecord.itemCount(restorable)) 项放回原处")
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }

    /// 前三项的名字，多的写"等 N 项"。
    private func summary(_ titles: [String]) -> String {
        let shown = titles.prefix(3).joined(separator: tr("、"))
        return titles.count > 3 ? tr("\(shown) 等 \(titles.count) 项") : shown
    }

    private func recordRow(_ r: HistoryRecord) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title)
                if let path = r.originalPath {
                    Text(model.env.displayPath(URL(filePath: path))).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            Text(status(of: r)).font(.caption).foregroundStyle(.secondary)
            Text(formatBytes(r.bytes)).monospacedDigit().foregroundStyle(.secondary)
            // 一条记录就是一个路径，单独放回去和整次恢复走的是同一条路
            if inTrash.contains(where: { $0.id == r.id }) {
                Button("放回原处") { Task { await restore([r]) } }
                    .controlSize(.small)
            }
        }
    }

    private func status(of r: HistoryRecord) -> String {
        switch r.kind {
        case .commandRun: return tr("已删除（无法恢复）")
        case .evicted: return tr("已移除下载")
        case .failed: return tr("失败：\(r.message ?? "")")
        case .restored, .purged: return ""
        case .trashed:
            if inTrash.contains(where: { $0.id == r.id }) { return tr("在废纸篓中") }
            switch HistoryRecord.fate(of: r, in: records) {
            case .restored: return tr("已恢复")
            case .purged: return tr("已永久删除")
            default: return tr("已不在废纸篓")
            }
        }
    }

    private func load() async {
        records = (try? await model.env.history.all()) ?? []
        inTrash = (try? await model.env.trashManager.deepCleanItemsInTrash()) ?? []
    }

    private func restore(_ items: [HistoryRecord]) async {
        let outcomes = await model.env.trashManager.restore(items, sessionID: UUID())
        var conflicts: [String] = []
        var missing: [String] = []
        var failed: [String] = []
        for o in outcomes {
            switch o {
            case .restored: break
            case .conflict(let r): conflicts.append(r.originalPath ?? r.title)
            case .missing(let r): missing.append(r.originalPath ?? r.title)
            case .failed(let r, let msg): failed.append("\(r.originalPath ?? r.title)：\(msg)")
            }
        }
        var lines = [RestoreOutcome.summary(outcomes)]
        if !conflicts.isEmpty { lines.append(tr("原位置已有同名项目，未覆盖：\n") + conflicts.joined(separator: "\n")) }
        if !missing.isEmpty { lines.append(tr("已不在废纸篓：\n") + missing.joined(separator: "\n")) }
        if !failed.isEmpty { lines.append(tr("恢复失败：\n") + failed.joined(separator: "\n")) }
        restoreSummary = lines.joined(separator: "\n\n")
        await load()
        await model.diskChanged()
    }
}
