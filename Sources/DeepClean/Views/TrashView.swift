import AppKit
import DeepCleanCore
import SwiftUI

struct TrashView: View {
    @Environment(AppModel.self) private var model
    @State private var deepCleanBytes: Int64 = 0
    /// MacSlim 放进废纸篓、现在还在的项目名称（去重），清空前列给用户看。
    @State private var deepCleanTitles: [String] = []
    @State private var entireBytes: Int64?
    /// 第一次统计完之前不显示数字和"需要权限"：那时 entireBytes 还是 nil，不代表读不了。
    @State private var loaded = false
    @State private var busy = false
    @State private var confirmPurge = false
    @State private var confirmEmptyAll = false
    @State private var message: String?
    /// 永久删除了不少，可用空间却没跟着涨。
    @State private var spaceLagHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    row(tr("Mac瘦身放进去的"), loaded ? formatBytes(deepCleanBytes) : nil)
                    Divider()
                    row(tr("整个废纸篓"), loaded ? entireBytes.map(formatBytes) ?? tr("需要完全磁盘访问权限才能查看") : nil)
                }
                .padding(8)
            }
            HStack(spacing: 12) {
                Button("清空 Mac瘦身的项目") { confirmPurge = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || deepCleanBytes == 0)
                Button("清空整个废纸篓") { confirmEmptyAll = true }
                    .disabled(busy || (entireBytes ?? 0) == 0)
                if loaded && entireBytes == nil {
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
            if spaceLagHint {
                // 原因有好几种，看不出是哪一种，不替系统下结论
                Label("可用空间不一定马上变多：本地快照可能还占着这些文件，APFS 克隆的文件和别的文件共用数据，系统也可能先把这部分空间算作\"可清除\"。过一会儿再看看。",
                      systemImage: "clock")
                    .foregroundStyle(.orange)
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: 720, alignment: .leading)
        .task { await load() }
        .alert("清空 Mac瘦身的项目？", isPresented: $confirmPurge) {
            Button("永久删除", role: .destructive) { Task { await purge(all: false) } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将永久删除 \(formatBytes(deepCleanBytes))，无法恢复：\n\(titleList)")
        }
        .alert("清空整个废纸篓？", isPresented: $confirmEmptyAll) {
            Button("永久删除", role: .destructive) { Task { await purge(all: true) } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将永久删除废纸篓里的全部 \(formatBytes(entireBytes ?? 0))（包括不是 Mac瘦身放进去的文件），无法恢复。")
        }
    }

    /// value 为 nil：还在统计。
    private func row(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let value {
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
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
        loaded = true
    }

    private func purge(all: Bool) async {
        busy = true
        spaceLagHint = false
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
                spaceLagHint = after - before < result.bytes / 2
            }
        } catch {
            message = tr("清空失败：\(error.localizedDescription)")
        }
        await load()
        await model.diskChanged()
        busy = false
    }
}
