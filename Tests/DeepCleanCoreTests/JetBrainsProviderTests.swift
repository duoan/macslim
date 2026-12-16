import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct JetBrainsProviderTests {
    let caches = "Library/Caches/JetBrains"
    let logs = "Library/Logs/JetBrains"
    let support = "Library/Application Support/JetBrains"

    /// CLion 已经卸载（系统也不知道它）：它的所有版本都是残留，设置也不再保护。
    @Test func uninstalledProductIsAllLeftovers() async throws {
        let h = try TempHome()
        try h.file("\(support)/CLion2026.3/options/x")
        try h.file("\(caches)/CLion2026.3/caches/x")
        let out = try await JetBrainsProvider(isRegistered: { _ in false }).items(in: testEnvironment(h))
        #expect(out.items.map(\.ruleID) == ["jetbrains.old.CLion2026.3"])
        #expect(out.items.first?.consequence.contains("卸载") == true)
        #expect(out.items.first?.paths.count == 2)
        #expect(out.softPaths.isEmpty)
    }

    @Test func oldVersionsSafeAcrossAllRoots() async throws {
        let h = try TempHome()
        try h.dir("\(support)/PyCharm2025.2")
        for root in [caches, logs, support] { try h.dir("\(root)/PyCharm2026.2") }
        try h.file("\(caches)/PyCharm2026.3/caches/x")
        try h.dir("\(support)/PyCharm2026.3")
        try h.dir("\(support)/Daemon")
        try h.file("\(caches)/JetBrainsClient263.7307.206/caches/x")

        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h))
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
        #expect(paths(current.paths) == [h.url("\(caches)/PyCharm2026.3/caches").path])
        #expect(current.ownerBundleIDs == ["com.jetbrains.pycharm"])
        #expect(current.title == "PyCharm 2026.3 当前缓存")
        #expect(paths(out.softPaths) == [h.url("\(support)/PyCharm2026.3").path])
    }

    @Test func versionOrderingIsNumeric() async throws {
        let h = try TempHome()
        try h.file("\(caches)/CLion2026.9/caches/x")
        try h.file("\(caches)/CLion2026.10/caches/x")
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h))
        #expect(Set(out.items.map(\.ruleID)) == ["jetbrains.old.CLion2026.9", "jetbrains.current.CLion2026.10"])
    }

    @Test func missingRootsYieldNothing() async throws {
        let h = try TempHome()
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h))
        #expect(out.items.isEmpty)
        #expect(out.softPaths.isEmpty)
    }
}

/// 审查 I5：当前版本看装着的 IDE，不看文件夹名字。
@Suite struct JetBrainsInstalledVersionTests {
    let caches = "Library/Caches/JetBrains"
    let logs = "Library/Logs/JetBrains"
    let support = "Library/Application Support/JetBrains"

    private func ide(_ h: TempHome, _ name: String, bundleID: String, dataDir: String) throws -> InstalledApp {
        let info = try h.dir("Applications/\(name).app/Contents/Resources").appending(path: "product-info.json")
        try Data(#"{"dataDirectoryName":"\#(dataDir)"}"#.utf8).write(to: info)
        return InstalledApp(url: h.url("Applications/\(name).app"), bundleID: bundleID, name: name)
    }

    @Test func installedIDEDecidesCurrentVersion() async throws {
        let h = try TempHome()
        let pycharm = try ide(h, "PyCharm", bundleID: "com.jetbrains.pycharm", dataDir: "PyCharm2026.3")
        try h.file("\(caches)/PyCharm2026.3/caches/x")
        try h.dir("\(support)/PyCharm2026.3")
        try h.file("\(caches)/PyCharm2026.4/caches/x")
        try h.dir("\(support)/PyCharm2026.4")
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h, apps: [pycharm]))
        #expect(Set(out.items.map(\.ruleID)) == ["jetbrains.old.PyCharm2026.4", "jetbrains.current.PyCharm2026.3"])
        #expect(paths(out.softPaths) == [h.url("\(support)/PyCharm2026.3").path])
    }

    @Test func logsOnlyVersionIsNeverCurrent() async throws {
        let h = try TempHome()
        try h.file("\(caches)/PyCharm2026.3/caches/x")
        try h.dir("\(support)/PyCharm2026.3")
        try h.dir("\(logs)/PyCharm2026.4")
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h))
        #expect(Set(out.items.map(\.ruleID)) == ["jetbrains.old.PyCharm2026.4", "jetbrains.current.PyCharm2026.3"])
    }

    @Test func ownerComesFromInstalledApp() async throws {
        let h = try TempHome()
        let idea = try ide(h, "IntelliJ IDEA", bundleID: "com.jetbrains.intellij", dataDir: "IntelliJIdea2026.3")
        try h.file("\(caches)/IntelliJIdea2026.3/caches/x")
        let out = try await JetBrainsProvider(isRegistered: { _ in true }).items(in: testEnvironment(h, apps: [idea]))
        #expect(out.items.first { $0.ruleID == "jetbrains.current.IntelliJIdea2026.3" }?.ownerBundleIDs == ["com.jetbrains.intellij"])
    }
}
