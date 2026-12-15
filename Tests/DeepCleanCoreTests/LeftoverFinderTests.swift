import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct LeftoverFinderTests {
    private let app = InstalledApp(url: URL(filePath: "/Applications/FooApp.app"), bundleID: "com.foo.App", name: "FooApp")

    private func names(_ leftovers: [Leftover]) -> [String] { leftovers.map(\.url.lastPathComponent).sorted() }

    @Test func bundleIDMatchesAcrossLibraryDirs() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/com.foo.App/data", bytes: 100)
        try h.file("Library/Preferences/com.foo.App.plist", bytes: 100)
        try h.file("Library/Saved Application State/com.foo.App.savedState/window", bytes: 100)
        try h.file("Library/Group Containers/TEAM123.com.foo.App/x", bytes: 100)
        try h.file("Library/Containers/com.foo.App/Data/x", bytes: 100)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        #expect(names(found) == ["TEAM123.com.foo.App", "com.foo.App", "com.foo.App", "com.foo.App.plist", "com.foo.App.savedState"])
        #expect(found.allSatisfy { $0.match == .bundleID && $0.isDefaultSelected })
        #expect(found.allSatisfy { $0.bytes > 0 })
    }

    @Test func caseInsensitiveAndHelperPrefixes() throws {
        let h = try TempHome()
        try h.file("Library/Caches/COM.FOO.APP/x", bytes: 100)
        try h.file("Library/HTTPStorages/com.foo.App.helper/x", bytes: 100)
        try h.file("Library/LaunchAgents/com.foo.AppUpdater.plist", bytes: 100)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        #expect(names(found) == ["COM.FOO.APP", "com.foo.App.helper", "com.foo.AppUpdater.plist"])
    }

    @Test func nameMatchNotSelected() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/FooApp/x", bytes: 100)
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h))
        #expect(found.map(\.match) == [.name])
        #expect(found.map(\.isDefaultSelected) == [false])
    }

    @Test func shortNamesNeverMatch() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Qt/x", bytes: 100)
        let short = InstalledApp(url: URL(filePath: "/Applications/Qt.app"), bundleID: "org.qt.Qt", name: "Qt")
        #expect(LeftoverFinder(home: h.root).leftovers(for: short, policy: testPolicy(h)).isEmpty)
    }

    @Test func similarPrefixIgnored() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/com.foo.AppOther/x", bytes: 100)
        try h.file("Library/Preferences/com.foo.AppOther.plist", bytes: 100)
        #expect(LeftoverFinder(home: h.root).leftovers(for: app, policy: testPolicy(h)).isEmpty)
    }

    @Test func softLeftoverNotSelected() throws {
        let h = try TempHome()
        let dir = try h.dir("Library/Application Support/com.foo.App")
        let policy = ProtectionPolicy(home: h.root, applicationsDirs: [h.url("Applications")], extraSoftPaths: [dir])
        let found = LeftoverFinder(home: h.root).leftovers(for: app, policy: policy)
        #expect(found.map(\.protection) == [.soft])
        #expect(found.map(\.isDefaultSelected) == [false])
    }

    @Test func classifiesRootOwnedFailure() {
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        #expect(UninstallFailureHint.classify(error, appURL: URL(filePath: "/bin")) == .ownedByRoot)
    }

    @Test func classifiesUserOwnedPermissionFailure() throws {
        let h = try TempHome()
        let appURL = try h.dir("Applications/Foo.app")
        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        #expect(UninstallFailureHint.classify(error, appURL: appURL) == .needsAppManagement)
    }

    @Test func otherFailureKeepsMessage() {
        let error = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "磁盘坏了"])
        #expect(UninstallFailureHint.classify(error, appURL: URL(filePath: "/bin")) == .other("磁盘坏了"))
    }
}

struct FailingTrasher: Trasher {
    func trash(_ url: URL) throws -> URL { throw CocoaError(.fileWriteNoPermission) }
}

@Suite struct CleanerErrorTests {
    @Test func failedTrashKeepsUnderlyingError() async throws {
        let h = try TempHome()
        let target = try h.file("Applications/Foo.app/Contents/x", bytes: 10).deletingLastPathComponent().deletingLastPathComponent()
        let cleaner = Cleaner(policy: testPolicy(h), trasher: FailingTrasher(), history: HistoryStore(fileURL: h.url("h.jsonl")),
                              runningApps: FakeRunningApps(), commandRunner: FakeCommandRunner())
        let report = await cleaner.clean([item("app", [target])], origin: .uninstall)
        let error = try #require(report.outcomes.first?.error)
        #expect((error as NSError).code == NSFileWriteNoPermissionError)
    }
}
