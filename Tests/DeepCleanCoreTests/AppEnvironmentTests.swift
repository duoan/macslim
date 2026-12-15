import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct AppEnvironmentTests {
    @Test func fixtureHomeUsesDirectoryTrasherAndNoCommands() async throws {
        let h = try TempHome()
        let env = AppEnvironment.make(processEnvironment: ["DEEPCLEAN_HOME": h.root.path])
        #expect(env.isFixture)
        #expect(env.home.path == h.root.path)
        #expect(env.trashDirectory.path == h.url(".Trash").path)
        #expect(env.trasher is DirectoryTrasher)
        #expect(await env.history.fileURL.path.hasPrefix(h.root.path))
        #expect(paths(env.scanEnvironment.applicationsDirs) == [h.url("Applications").path])
        #expect(!env.scanner.providerIDs.contains("simulators"))
        #expect(env.policy.permits(h.url("Applications/Foo.app"), origin: .uninstall))
        #expect(!env.policy.permits(URL(filePath: "/Applications/Safari.app"), origin: .uninstall))
        #expect(env.largeFileCriteria.minBytes == 1_000_000)
        #expect(env.largeFileCriteria.staleMinBytes == 500_000)
    }

    @Test func liveUsesRealHomeAndSystemTrash() async {
        let env = AppEnvironment.make(processEnvironment: [:])
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(!env.isFixture)
        #expect(env.home.path == home.path)
        #expect(env.trashDirectory.path == home.appending(path: ".Trash").path)
        #expect(env.trasher is SystemTrasher)
        #expect(env.scanner.providerIDs.contains("simulators"))
        #expect(await env.history.fileURL.path == HistoryStore.defaultURL(home: home).path)
        #expect(env.largeFileCriteria.minBytes == 500_000_000)
    }
}
