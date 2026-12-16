import AppKit
import DeepCleanCore
import SwiftUI

/// 用户手动挑出来要删的东西（大文件页、空间地图页共用）。
struct ManualDeleteTarget: Hashable, Sendable {
    var url: URL
    var bytes: Int64
    var protection: Protection
    var isUbiquitous: Bool
    /// 这个文件夹里装着的受保护内容（下一级名字），比如 ["Chrome"]。
    var protectedInside: [String] = []
}

/// 确认框的种类，按优先级：受保护 > iCloud > 个人文件 > 其他。
enum ManualDeleteKind: Equatable {
    case forbidden([URL])
    case iCloud
    case personal
    case plain

    init(_ targets: [ManualDeleteTarget]) {
        let hard = targets.filter { $0.protection == .hard }.map(\.url)
        if !hard.isEmpty {
            self = .forbidden(hard)
        } else if targets.contains(where: \.isUbiquitous) {
            self = .iCloud
        } else if targets.contains(where: { $0.protection == .soft }) {
            self = .personal
        } else {
            self = .plain
        }
    }
}

struct ManualDeleteConfirm: ViewModifier {
    @Binding var request: [ManualDeleteTarget]?
    let onConfirm: ([ManualDeleteTarget]) -> Void

    private var isPresented: Binding<Bool> {
        Binding(get: { request != nil }, set: { if !$0 { request = nil } })
    }

    func body(content: Content) -> some View {
        content.alert(title, isPresented: isPresented, presenting: request) { targets in
            if case .forbidden(let urls) = ManualDeleteKind(targets) {
                Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                Button("取消", role: .cancel) {}
            } else {
                Button("移到废纸篓", role: .destructive) { onConfirm(targets) }
                Button("取消", role: .cancel) {}
            }
        } message: { targets in
            Text(message(for: targets))
        }
    }

    private var title: String {
        switch request.map(ManualDeleteKind.init) {
        case .forbidden: tr("受保护的位置，不能删除")
        case .personal: tr("这是你的个人文件，确定要移到废纸篓吗？")
        default: tr("移到废纸篓？")
        }
    }

    private func message(for targets: [ManualDeleteTarget]) -> String {
        let total = formatBytes(targets.reduce(0) { $0 + $1.bytes })
        let names = targets.prefix(8).map(\.url.lastPathComponent).joined(separator: "\n")
            + (targets.count > 8 ? tr("\n……等 \(targets.count) 项") : "")
        switch ManualDeleteKind(targets) {
        case .forbidden(let urls):
            return tr("照片图库、钥匙串、邮件这类资料库和系统文件夹，Mac瘦身不会删除：\n")
                + urls.prefix(8).map(\.lastPathComponent).joined(separator: "\n")
        case .iCloud:
            return tr("其中有 iCloud 文件，移到废纸篓会从你所有设备的 iCloud 中删除。只想腾出这台 Mac 的空间，请用\"移除下载\"。\n\n\(names)\n\n共 \(total)")
        case .personal:
            let inside = Array(Set(targets.flatMap(\.protectedInside))).sorted()
            let note = inside.isEmpty ? "" : tr("里面有个人数据或应用数据（\(inside.prefix(5).joined(separator: tr("、")))），对应的应用最好先退出。\n\n")
            return tr("\(note)\(names)\n\n共 \(total)，之后可以在\"清理记录\"里恢复。")
        case .plain:
            return tr("\(names)\n\n共 \(total)，之后可以在\"清理记录\"里恢复。")
        }
    }
}

extension View {
    func manualDeleteConfirm(_ request: Binding<[ManualDeleteTarget]?>,
                             onConfirm: @escaping ([ManualDeleteTarget]) -> Void) -> some View {
        modifier(ManualDeleteConfirm(request: request, onConfirm: onConfirm))
    }
}

extension ManualDeleteTarget {
    /// 交给 Cleaner 的条目（以 .manual 的身份清理）。
    func cleanItem(ruleID: String) -> CleanItem {
        CleanItem(ruleID: ruleID, title: url.lastPathComponent, category: .apps, safety: .review, action: .trash,
                  paths: [url], bytes: bytes, consequence: tr("手动选择的文件"))
    }
}
