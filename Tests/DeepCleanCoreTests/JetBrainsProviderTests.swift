import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct JetBrainsProviderTests {
    let caches = "Library/Caches/JetBrains"
    let logs = "Library/Logs/JetBrains"
    let support = "Library/Application Support/JetBrains"

    @Test func oldVersionsSafeAcrossAllRoots() async throws {
        let h = try TempHome()
        try h.dir("\(support)/PyCharm2025.2")
        for root in [caches, logs, support] { try h.dir("\(root)/PyCharm2026.2") }
        try h.dir("\(caches)/PyCharm2026.3")
        try h.dir("\(support)/PyCharm2026.3")
        try h.dir("\(support)/Daemon")
        try h.dir("\(caches)/JetBrainsClient263.7307.206")

        let out = try await JetBrainsProvider().items(in: testEnvironment(h))
        let byID = Dictionary(uniqueKeysWithValues: out.items.map { ($0.ruleID, $0) })
        #expect(Set(byID.keys) == ["jetbrains.old.PyCharm2025.2", "jetbrains.old.PyCharm2026.2",
                                   "jetbrains.current.PyCharm2026.3"])

        let older = try #require(byID["jetbrains.old.PyCharm2025.2"])
        #expect(older.paths.count == 1)
        let old = try #require(byID["jetbrains.old.PyCharm2026.2"])
        #expect(old.paths.count == 3)
        #expect(old.safety == .safe)
        #expect(old.category == .developer)
        #expect(old.ownerBundleIDs.isEmpty)
        #expect(old.title == "PyCharm 2026.2 旧版本数据")

        let current = try #require(byID["jetbrains.current.PyCharm2026.3"])
        #expect(current.safety == .review)
        #expect(paths(current.paths) == [h.url("\(caches)/PyCharm2026.3").path])
        #expect(current.ownerBundleIDs == ["com.jetbrains.pycharm"])
        #expect(current.title == "PyCharm 2026.3 当前缓存")
        #expect(paths(out.softPaths) == [h.url("\(support)/PyCharm2026.3").path])
    }

    @Test func versionOrderingIsNumeric() async throws {
        let h = try TempHome()
        try h.dir("\(caches)/CLion2026.9")
        try h.dir("\(caches)/CLion2026.10")
        let out = try await JetBrainsProvider().items(in: testEnvironment(h))
        #expect(Set(out.items.map(\.ruleID)) == ["jetbrains.old.CLion2026.9", "jetbrains.current.CLion2026.10"])
    }

    @Test func missingRootsYieldNothing() async throws {
        let h = try TempHome()
        let out = try await JetBrainsProvider().items(in: testEnvironment(h))
        #expect(out.items.isEmpty)
        #expect(out.softPaths.isEmpty)
    }
}
