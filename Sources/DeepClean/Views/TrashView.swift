import AppKit
import DeepCleanCore
import SwiftUI

struct TrashView: View {
    @Environment(AppModel.self) private var model
    @State private var deepCleanBytes: Int64 = 0
    /// Deep Clean 放进废纸篓、现在还在的项目名称（去重），清空前列给用户看。
    @State private var deepCleanTitles: [String] = []
    @State private var entireBytes: Int64?
    @State private var busy = false
    @State private var confirmPurge = false
    @State private var confirmEmptyAll = false
    @State private var message: String?
    @State private var snapshotHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    row(tr("Deep Clean 放进去的"), formatBytes(deepCleanBytes))
                    Divider()
                    row(tr("整个废纸篓"), entireBytes.map(formatBytes) ?? tr("需要完全磁盘访问权限才能查看"))
                }
                .padding(8)
            }
            HStack(spacing: 12) {
                Button("清空 Deep Clean 的项目") { confirmPurge = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || deepCleanBytes == 0)
                Button("清空整个废纸篓") { confirmEmptyAll = true }
                    .disabled(busy || (entireBytes ?? 0) == 0)
                if entireBytes == nil {
                    Button("去设置") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettings) }
                }
                if busy { ProgressView().controlSize(.small) }
            }
            Text("清空是永久删除，无法恢复。想找回某次清理的东西，请先去\"清理记录\"里恢复。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let message {
                Text(message).textSelection(.enabled)
            }
            if snapshotHint {
                Label("可用空间可能会延迟更新：系统的本地快照还占着这部分空间（常见于系统更新或 Time Machine 之后），过一段时间会自动释放。",
                      systemImage: "clock")
                    .foregroundStyle(.orange)
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: 720, alignment: .leading)
        .task { await load() }
        .alert("清空 Deep Clean 的项目？", isPresented: $confirmPurge) {
            Button("永久删除", role: .destructive) { Task { await purge(all: false) } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将永久删除 \(formatBytes(deepCleanBytes))，无法恢复：\n\(titleList)")
        }
        .alert("清空整个废纸篓？", isPresented: $confirmEmptyAll) {
            Button("永久删除", role: .destructive) { Task { await purge(all: true) } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将永久删除废纸篓里的全部 \(formatBytes(entireBytes ?? 0))（包括不是 Deep Clean 放进去的文件），无法恢复。")
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private var titleList: String {
        let shown = deepCleanTitles.prefix(8).joined(separator: tr("、"))
        return deepCleanTitles.count > 8 ? tr("\(shown) 等 \(deepCleanTitles.count) 项") : shown
    }

    /// 废纸篓可能有几十 GB，统计放到后台，不卡界面。
    private func load() async {
        let manager = model.env.trashManager
        let (bytes, titles, entire) = await Task.detached {
            let items = (try? await manager.deepCleanItemsInTrash()) ?? []
            var seen = Set<String>()
            let titles = items.map(\.title).filter { seen.insert($0).inserted }
            let bytes = items.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: URL(filePath: $1.trashPath!)).bytes }
            return (bytes, titles, manager.entireTrashSize())
        }.value
        deepCleanBytes = bytes
        deepCleanTitles = titles
        entireBytes = entire
    }

    private func purge(all: Bool) async {
        busy = true
        snapshotHint = false
        let before = (try? VolumeInfo.current())?.available
        let manager = model.env.trashManager
        do {
            let result = all ? try await manager.emptyEntireTrash(sessionID: UUID())
                             : try await manager.purgeDeepCleanItems(sessionID: UUID())
            var text = tr("已永久删除 \(formatBytes(result.bytes))。")
            if !result.failures.isEmpty {
                text += tr("\n有 \(result.failures.count) 项删除失败（通常是缺少完全磁盘访问权限）：\n")
                text += result.failures.prefix(5).joined(separator: "\n")
            }
            message = text
            // 只在释放量足够大时比较，避免小文件时的读数抖动造成误报。
            if let before, let after = (try? VolumeInfo.current())?.available, result.bytes >= 100_000_000 {
                snapshotHint = after - before < result.bytes / 2
            }
        } catch {
            message = tr("清空失败：\(error.localizedDescription)")
        }
        await load()
        await model.refreshOverview()
        busy = false
    }
}
