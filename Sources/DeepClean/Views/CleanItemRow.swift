import AppKit
import DeepCleanCore
import SwiftUI

struct CleanItemRow: View {
    let item: CleanItem
    @Environment(AppModel.self) private var model
    @State private var expanded = false

    private var running: [String] { item.runningOwners(in: model.runningBundleIDs) }

    private var isSelected: Binding<Bool> {
        Binding(get: { model.selection.contains(item.id) },
                set: { on in
                    if on { model.selection.insert(item.id) } else { model.selection.remove(item.id) }
                })
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(item.paths, id: \.self) { url in
                    HStack {
                        Text(model.env.displayPath(url))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
            }
            .padding(.leading, 28)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Toggle("", isOn: isSelected)
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .disabled(!running.isEmpty)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.title).fontWeight(.medium)
                        SafetyBadge(safety: item.safety)
                        if !item.isReversible { Badge(text: tr("无法恢复"), color: .red) }
                    }
                    Text(item.consequence).font(.caption).foregroundStyle(.secondary)
                    if !running.isEmpty {
                        HStack(spacing: 6) {
                            Text("需退出 \(running.map(model.appName(for:)).joined(separator: tr("、")))")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Button("退出") { model.quitApps(running) }
                                .controlSize(.small)
                        }
                    }
                }
                Spacer()
                Text(formatBytes(item.bytes))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 3)
        }
    }
}

struct SafetyBadge: View {
    let safety: Safety

    var body: some View {
        Badge(text: safety.displayName, color: safety == .safe ? .green : .gray)
    }
}

struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }
}
