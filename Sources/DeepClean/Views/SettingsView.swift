import AppKit
import DeepCleanCore
import SwiftUI

/// 设置（MacSlim › 设置…，⌘,）：界面语言、完全磁盘访问权限。
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var language = AppLanguage.current()
    @State private var changed = false

    var body: some View {
        Form {
            Section {
                languagePicker
            }
            Section {
                fullDiskAccessRow
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
        .onAppear { refreshAccess() }
        // 从系统设置回来时再看一次
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAccess()
        }
    }

    @ViewBuilder
    private var fullDiskAccessRow: some View {
        let granted = model.hasFullDiskAccess
        LabeledContent("完全磁盘访问权限") {
            HStack(spacing: 8) {
                Label(granted ? tr("已授权") : tr("未授权"),
                      systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(granted ? .green : .orange)
                Button("打开设置") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettings) }
            }
        }
        if !granted {
            HStack(alignment: .top) {
                Text("没有这个权限，邮件、信息、Safari 和各应用容器里的东西扫不到。在系统设置里打开 Mac瘦身 的开关后，要重新打开 Mac瘦身 才生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("现在重新打开") { Self.relaunch() }
            }
        }
    }

    private func refreshAccess() {
        model.hasFullDiskAccess = Permissions.hasFullDiskAccess(probes: Permissions.liveProbes(home: model.env.home))
    }

    @ViewBuilder
    private var languagePicker: some View {
        Picker("界面语言", selection: $language) {
            Text("跟随系统").tag(AppLanguage.system)
            Text(verbatim: "简体中文").tag(AppLanguage.chinese)
            Text(verbatim: "English").tag(AppLanguage.english)
        }
        .onChange(of: language) { _, new in
            new.apply()
            changed = true
        }
        if changed {
            HStack {
                Text("重新打开 Mac瘦身后生效").foregroundStyle(.secondary)
                Spacer()
                Button("现在重新打开") { Self.relaunch() }
            }
        }
    }

    /// 开一个新的自己再退出。测试家目录（DEEPCLEAN_HOME）要带过去，免得新开的指向真实数据。
    static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        if let fixture = ProcessInfo.processInfo.environment["DEEPCLEAN_HOME"] {
            config.environment = ["DEEPCLEAN_HOME": fixture]
        }
        // 新的没打开就不退出（比如不是从 .app 启动的）
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { app, error in
            guard app != nil, error == nil else { return }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
