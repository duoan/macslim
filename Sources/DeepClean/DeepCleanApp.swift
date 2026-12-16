import DeepCleanCore
import SwiftUI

@main
struct DeepCleanApp: App {
    @State private var model = AppModel(env: .make())

    var body: some Scene {
        WindowGroup(model.env.isFixture && !model.env.isDemo ? "Mac瘦身（测试家目录）" : "Mac瘦身") {
            ContentView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
                .task { await model.refreshOverview() }
        }
        Settings {
            SettingsView()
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
