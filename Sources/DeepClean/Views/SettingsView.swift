import AppKit
import DeepCleanCore
import SwiftUI

/// 设置（Deep Clean › 设置…，⌘,）。现在只有界面语言。
struct SettingsView: View {
    @State private var language = AppLanguage.current()
    @State private var changed = false

    var body: some View {
        Form {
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
                    Text("重新打开 Deep Clean 后生效").foregroundStyle(.secondary)
                    Spacer()
                    Button("现在重新打开") { Self.relaunch() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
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
