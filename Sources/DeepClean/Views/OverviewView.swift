import AppKit
import DeepCleanCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var showSizeHelp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !model.hasFullDiskAccess { fullDiskAccessBanner }
                diskSummary
                if let volume = model.volume { UsageBar(volume: volume, cleanable: model.cleanableByCategory) }
                HStack {
                    Spacer()
                    Button {
                        model.section = .smartScan
                        model.startScan()
                    } label: {
                        Label(model.isScanning ? "正在扫描…" : "扫描我的 Mac", systemImage: "sparkles")
                            .font(.title3)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.isScanning)
                    Spacer()
                }
                if let last = model.lastClean {
                    // 移到废纸篓的要清空废纸篓才腾出空间，不说"回收"
                    let when = last.date.formatted(.dateTime.month().day().hour().minute())
                    Text(last.trashedOnly ? tr("上次清理：\(when)，\(formatBytes(last.bytes)) 移到了废纸篓")
                                          : tr("上次清理：\(when)，处理了 \(formatBytes(last.bytes))"))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(28)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .task { await model.refreshOverview() }
    }

    private var diskSummary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text("Macintosh HD").font(.title2.bold())
            if let v = model.volume {
                Text("总量 \(formatBytes(v.total))")
                Text("已用 \(formatBytes(v.used))")
                Text("可用 \(formatBytes(v.available))").foregroundStyle(.green)
            }
            Button {
                showSizeHelp.toggle()
            } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .popover(isPresented: $showSizeHelp) {
                Text("显示的是文件实际占用的空间。APFS 上复制出来的文件可能共享同一份数据，所以清理后实际释放的空间可能比显示的略少。")
                    .frame(width: 300)
                    .padding()
            }
        }
        .font(.title3)
    }

    private var fullDiskAccessBanner: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text("未获得\"完全磁盘访问权限\"，部分位置无法扫描")
            Spacer()
            Button("去设置") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettings) }
        }
        .padding(12)
        .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// 已用 | 可用 两段；已用里按类别标出可清理部分。
struct UsageBar: View {
    let volume: VolumeInfo
    let cleanable: [(CleanCategory, Int64)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let total = max(Double(volume.total), 1)
                let cleanableTotal = min(cleanable.reduce(Int64(0)) { $0 + $1.1 }, volume.used)
                let otherUsed = volume.used - cleanableTotal
                HStack(spacing: 1) {
                    ForEach(cleanable, id: \.0) { category, bytes in
                        Rectangle().fill(category.color)
                            .frame(width: geo.size.width * Double(min(bytes, volume.used)) / total)
                    }
                    Rectangle().fill(Color.gray.opacity(0.55))
                        .frame(width: geo.size.width * Double(otherUsed) / total)
                    Rectangle().fill(Color.gray.opacity(0.15))
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .frame(height: 26)
            HStack(spacing: 14) {
                ForEach(cleanable, id: \.0) { category, bytes in
                    legend(category.color, "\(category.displayName) \(formatBytes(bytes))")
                }
                legend(.gray.opacity(0.55), tr("其他已用"))
                legend(.gray.opacity(0.15), tr("可用"))
            }
            .font(.caption)
            if cleanable.isEmpty {
                Text("扫描后会在这里标出可以清理的部分").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(text)
        }
    }
}
