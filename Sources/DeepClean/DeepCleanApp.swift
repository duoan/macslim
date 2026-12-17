import DeepCleanCore
import SwiftUI

@main
struct DeepCleanApp: App {
    @State private var model = AppModel(env: Self.environment())

    /// DEEPCLEAN_HOME 设置了却不对（空的、文件夹不存在）：报错退出，绝不改用真实的家目录和废纸篓。
    private static func environment() -> AppEnvironment {
        do {
            return try AppEnvironment.make()
        } catch {
            FileHandle.standardError.write(Data((CommandLineTool.message(for: error) + "\n").utf8))
            exit(1)
        }
    }

    var body: some Scene {
        // 只要一个窗口（没有"新建窗口"）：所有窗口共用一个 AppModel，开两个的话在一个里换页，另一个也跟着换。
        Window(model.env.isFixture && !model.env.isDemo ? "Mac瘦身（测试家目录）" : "Mac瘦身", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
                .task { await model.refreshOverview() }
        }
        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<SidebarSection?>(get: { model.section }, set: { if let s = $0 { model.section = s } })) {
                Section {
                    row(.overview)
                    row(.smartScan)
                    row(.systemData)
                }
                Section {
                    row(.developer)
                    row(.appCaches)
                    row(.largeFiles)
                    row(.uninstall)
                    row(.spaceLens)
                }
                Section {
                    row(.trash, badge: model.deepCleanTrashBytes > 0 ? formatBytes(model.deepCleanTrashBytes) : nil)
                    row(.history)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            detail(for: model.section)
                .navigationTitle(model.section.title)
                .navigationSubtitle(model.env.isFixture && !model.env.isDemo ? "（测试家目录）\(model.env.home.path)" : "")
        }
    }

    private func row(_ s: SidebarSection, badge: String? = nil) -> some View {
        Label {
            HStack {
                Text(s.title)
                Spacer()
                if let badge { Text(badge).font(.caption).foregroundStyle(.secondary) }
            }
        } icon: {
            Image(systemName: s.symbol)
        }
        .tag(s)
    }

    @ViewBuilder
    private func detail(for section: SidebarSection) -> some View {
        switch section {
        case .overview: OverviewView()
        case .smartScan: ScanResultsView(categories: nil)
        case .systemData: SystemDataView()
        case .developer: ScanResultsView(categories: [.developer])
        case .appCaches: ScanResultsView(categories: [.browser, .apps, .systemCache])
        case .largeFiles: LargeFilesView()
        case .spaceLens: SpaceLensView()
        case .uninstall: UninstallView()
        case .trash: TrashView()
        case .history: HistoryView()
        }
    }
}
