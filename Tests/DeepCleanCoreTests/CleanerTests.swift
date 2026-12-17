import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct CleanerTests {
    let h: TempHome
    let history: HistoryStore
    let runner = FakeCommandRunner()

    init() throws {
        h = try TempHome()
        history = HistoryStore(fileURL: h.url("history/history.jsonl"))
    }

    private func cleaner(running: Set<String> = []) -> Cleaner {
        Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")), history: history,
                runningApps: FakeRunningApps(ids: running), commandRunner: runner)
    }

    private func exists(_ rel: String) -> Bool { FileSystem.lexists(h.url(rel)) }

    @Test func trashesPathsAndRecordsHistory() async throws {
        let a = try h.file("Library/Caches/a/data", bytes: 10_000)
        let b = try h.file("Library/Caches/b", bytes: 10_000)
        let report = await cleaner().clean([item("c", [a.deletingLastPathComponent(), b])], origin: .rule)

        #expect(!exists("Library/Caches/a") && !exists("Library/Caches/b"))
        #expect(exists(".Trash/a/data") && exists(".Trash/b"))
        guard case .done(let bytes) = report.outcomes.first?.status else { Issue.record("not done"); return }
        #expect(bytes >= 20_000)
        #expect(report.bytes == bytes)

        let records = try await history.all()
        #expect(records.map(\.kind) == [.trashed, .trashed])
        #expect(records.map(\.originalPath) == [h.url("Library/Caches/a").path, b.path])
        #expect(records.map(\.trashPath) == [h.url(".Trash/a").path, h.url(".Trash/b").path])
        #expect(Set(records.map(\.sessionID)) == [report.sessionID])
        #expect(records.allSatisfy { $0.ruleID == "c" && $0.bytes > 0 })
    }

    @Test func skipsItemWhenOwnerStartedAfterScan() async throws {
        let f = try h.file("Library/Application Support/Google/Chrome/Default/Cache/x", bytes: 10_000)
        let i = item("chrome.cache", [f.deletingLastPathComponent()], owners: ["com.google.Chrome"])
        let report = await cleaner(running: ["com.google.chrome"]).clean([i], origin: .rule)
        #expect(report.outcomes.first?.status == .skipped(.appRunning(["com.google.Chrome"])))
        #expect(FileSystem.lexists(f))
        #expect(try await history.all().isEmpty)
    }

    @Test func vanishedPathIsNotAFailure() async throws {
        let a = try h.file("Library/Caches/a", bytes: 10_000)
        let b = try h.file("Library/Caches/b", bytes: 10_000)
        try FileManager.default.removeItem(at: a)
        let report = await cleaner().clean([item("c", [a, b])], origin: .rule)
        guard case .done(let bytes) = report.outcomes.first?.status else { Issue.record("not done"); return }
        #expect(bytes >= 10_000)
        #expect(!FileSystem.lexists(b))
        #expect(try await history.all().map(\.kind) == [.trashed])
    }

    @Test func allPathsVanishedIsDoneWithZero() async throws {
        let report = await cleaner().clean([item("c", [h.url("Library/Caches/gone")])], origin: .rule)
        #expect(report.outcomes.first?.status == .done(bytes: 0))
    }

    @Test func hardProtectedRefusedEvenManual() async throws {
        let k = try h.file("Library/Keychains/login.keychain-db")
        let report = await cleaner().clean([item("manual", [k])], origin: .manual)
        #expect(report.outcomes.first?.status == .skipped(.protected(k)))
        #expect(FileSystem.lexists(k))
    }

    @Test func softRefusedForRuleAllowedForManual() async throws {
        let doc = try h.file("Documents/a.txt")
        let byRule = await cleaner().clean([item("r", [doc])], origin: .rule)
        #expect(byRule.outcomes.first?.status == .skipped(.protected(doc)))
        #expect(FileSystem.lexists(doc))
        let byHand = await cleaner().clean([item("m", [doc])], origin: .manual)
        guard case .done = byHand.outcomes.first?.status else { Issue.record("not done"); return }
        #expect(!FileSystem.lexists(doc))
    }

    @Test func outsideAllowedRootsRefused() async throws {
        let report = await cleaner().clean([item("x", [URL(filePath: "/usr/bin/true")])], origin: .manual)
        #expect(report.outcomes.first?.status == .skipped(.protected(URL(filePath: "/usr/bin/true"))))
    }

    @Test func trashesSymlinkNotTarget() async throws {
        let target = try h.file("Documents/a.txt")
        let link = try h.symlink("Library/Caches/link", to: target)
        let report = await cleaner().clean([item("c", [link])], origin: .rule)
        guard case .done = report.outcomes.first?.status else { Issue.record("not done"); return }
        #expect(!FileSystem.lexists(link))
        #expect(FileSystem.lexists(target))
    }

    /// QA #2：~/Library/Caches/kc 指向 ~/Library/Keychains 时，经过它的路径就是真的钥匙串，不能移走。
    @Test func linkedFolderCannotReachTheKeychain() async throws {
        let keychain = try h.file("Library/Keychains/login.keychain-db", bytes: 10_000)
        try h.symlink("Library/Caches/kc", to: h.url("Library/Keychains"))
        let viaLink = h.url("Library/Caches/kc/login.keychain-db")
        for origin in [DeleteOrigin.rule, .manual] {
            let report = await cleaner().clean([item("caches.other", [viaLink])], origin: origin)
            #expect(report.outcomes.first?.status == .skipped(.protected(viaLink)))
        }
        #expect(FileSystem.lexists(keychain))
    }

    /// QA #2：一条路径移走了、另一条没权限移不走，不能报成全部完成：报部分完成，列出没动的路径和原因。
    @Test func partialFailureIsNotReportedAsDone() async throws {
        try h.file("Library/Caches/ok/x", bytes: 10_000)
        let stuck = try h.file("Library/Caches/locked/y", bytes: 10_000)
        try h.chmod("Library/Caches/locked", 0o555)
        let report = await cleaner().clean([item("caches.other", [h.url("Library/Caches/ok"), stuck])], origin: .rule)
        #expect(FileSystem.lexists(stuck))
        #expect(!exists("Library/Caches/ok"))
        guard case .partial(let bytes, let failures) = report.outcomes.first?.status else {
            Issue.record("not partial: \(String(describing: report.outcomes.first?.status))"); return
        }
        #expect(bytes >= 10_000)
        #expect(report.bytes == bytes)
        #expect(failures.map(\.url) == [stuck])
        #expect(failures.allSatisfy { !$0.reason.isEmpty })
        #expect(report.outcomes.first?.error != nil)
        #expect(try await history.all().map(\.kind) == [.trashed, .failed])
    }

    /// 同一项里有一条路径受保护（规则不能碰），其他的移走了：也是部分完成，原因写"受保护"。
    @Test func protectedPathInsideAnItemIsReported() async throws {
        try h.file("Library/Caches/ok/x", bytes: 10_000)
        let doc = try h.file("Documents/a.txt")
        let report = await cleaner().clean([item("c", [h.url("Library/Caches/ok"), doc])], origin: .rule)
        #expect(FileSystem.lexists(doc))
        guard case .partial(_, let failures) = report.outcomes.first?.status else {
            Issue.record("not partial: \(String(describing: report.outcomes.first?.status))"); return
        }
        #expect(failures == [PathFailure(url: doc, reason: "受保护")])
    }

    @Test func commandItemRunsAndRecords() async throws {
        let cmd = ShellCommand(executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "unavailable"])
        var i = item("simulator.unavailable", [h.url("Library/Developer/CoreSimulator/Devices/X")])
        i.action = .run(cmd)
        i.bytes = 1234
        let report = await cleaner().clean([i], origin: .rule)
        #expect(runner.calls == [cmd])
        #expect(report.outcomes.first?.status == .done(bytes: 1234))
        let records = try await history.all()
        #expect(records.map(\.kind) == [.commandRun])
        #expect(records.first?.trashPath == nil)
    }

    @Test func failedCommandReportsStderr() async throws {
        runner.defaultResponse = CommandOutput(status: 1, stdout: Data(), stderr: Data("Invalid device\n".utf8))
        var i = item("simulator.device.X", [])
        i.action = .run(ShellCommand(executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "X"]))
        let report = await cleaner().clean([i], origin: .rule)
        #expect(report.outcomes.first?.status == .failed("Invalid device"))
        #expect(try await history.all().map(\.kind) == [.failed])
    }

    @Test func trashNameCollisionsGetNumbered() async throws {
        let chrome = "Library/Application Support/Google/Chrome"
        try h.file("\(chrome)/Default/Cache/x", bytes: 100)
        try h.file("\(chrome)/Profile 1/Cache/x", bytes: 100)
        try h.file("Library/Caches/report.log", bytes: 100)
        try h.file("Library/Logs/report.log", bytes: 100)
        let report = await cleaner().clean([
            item("chrome.cache", [h.url("\(chrome)/Default/Cache"), h.url("\(chrome)/Profile 1/Cache")]),
            item("logs", [h.url("Library/Caches/report.log"), h.url("Library/Logs/report.log")]),
        ], origin: .rule)
        #expect(report.outcomes.count == 2)
        #expect(exists(".Trash/Cache") && exists(".Trash/Cache 2"))
        #expect(exists(".Trash/report.log") && exists(".Trash/report 2.log"))
    }

    /// 扫描以后、清理之前一个子文件夹变得读不到：这条路径不动（看不到里面），同一项的另一条照样移走。
    @Test func folderLockedBetweenScanAndCleanIsRefused() async throws {
        try h.file("Library/Caches/com.qa.race/sub/x", bytes: 10_000)
        try h.file("Library/Caches/com.qa.other/y", bytes: 10_000)
        let result = await scanItems(h, [item("c", [h.url("Library/Caches/com.qa.race"), h.url("Library/Caches/com.qa.other")])])
        #expect(result.items.first?.paths.count == 2)
        try h.chmod("Library/Caches/com.qa.race/sub", 0o000)
        defer { try? h.chmod("Library/Caches/com.qa.race/sub", 0o755) }
        let report = await cleaner().clean(result.items, origin: .rule)
        guard case .partial(_, let failures)? = report.outcomes.first?.status else {
            Issue.record("expected partial, got \(String(describing: report.outcomes.first?.status))")
            return
        }
        #expect(failures.map(\.url) == [h.url("Library/Caches/com.qa.race")])
        #expect(exists("Library/Caches/com.qa.race"))
        #expect(!exists("Library/Caches/com.qa.other"))
    }

    /// 拆出来的几块所在的文件夹在扫描以后变得不让进：lexists 查不了（EACCES），不能当成"已经不在了"报完成、0 字节，
    /// 要报"读不到，没有移动"。
    @Test func parentLockedAfterScanIsReportedAsUnreadable() async throws {
        try h.file("Library/Caches/com.qa.parent/a", bytes: 10_000)
        try h.file("Library/Caches/com.qa.parent/b", bytes: 10_000)
        let pieces = [h.url("Library/Caches/com.qa.parent/a"), h.url("Library/Caches/com.qa.parent/b")]
        try h.chmod("Library/Caches/com.qa.parent", 0o000)
        defer { try? h.chmod("Library/Caches/com.qa.parent", 0o755) }
        let report = await cleaner().clean([item("c", pieces)], origin: .rule)
        #expect(report.outcomes.first?.status == .failed(Cleaner.cannotCheckReason))
        try h.chmod("Library/Caches/com.qa.parent", 0o755)
        #expect(exists("Library/Caches/com.qa.parent/a") && exists("Library/Caches/com.qa.parent/b"))
    }

    /// 一个路径不在了（ENOENT），另一个在读不到的文件夹里（EACCES）：不算"已经不在了"，Cleaner 说查不了。
    /// 上一层变成了文件（ENOTDIR）的才算不在了。
    @Test func missingAndUncheckablePathsAreNotGone() async throws {
        let locked = try h.file("Library/Caches/com.qa.p/a", bytes: 10_000)
        let missing = h.url("Library/Caches/com.qa.gone/a")
        try h.chmod("Library/Caches/com.qa.p", 0o000)
        defer { try? h.chmod("Library/Caches/com.qa.p", 0o755) }
        let it = item("c", [missing, locked])
        #expect(!it.isGone)
        let report = await cleaner().clean([it], origin: .rule)
        #expect(report.outcomes.first?.status == .failed(Cleaner.cannotCheckReason))
        try h.file("Library/Caches/com.qa.file", bytes: 10)
        #expect(item("x", [h.url("Library/Caches/com.qa.file/sub")]).isGone)
    }
}

@Suite struct DirectoryTrasherTests {
    @Test func collidingFoldersWithDotsKeepTheirName() throws {
        let h = try TempHome()
        let trasher = DirectoryTrasher(trashDirectory: h.url(".Trash"))
        let a = try h.dir("Library/Caches/JetBrains/PyCharm2026.2")
        let b = try h.dir("Library/Logs/JetBrains/PyCharm2026.2")
        #expect(try trasher.trash(a).lastPathComponent == "PyCharm2026.2")
        #expect(try trasher.trash(b).lastPathComponent == "PyCharm2026.2 2")
    }
}

@Suite struct HistoryStoreTests {
    private func record(_ title: String, original: String? = nil) -> HistoryRecord {
        HistoryRecord(sessionID: UUID(), kind: .trashed, ruleID: "r", title: title,
                      originalPath: original, trashPath: nil, bytes: 1)
    }

    @Test func skipsCorruptLines() async throws {
        let h = try TempHome()
        let url = h.url("Deep Clean/history.jsonl")
        let store = HistoryStore(fileURL: url)
        try await store.append([record("one")])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{not json at all\n".utf8))
        try handle.close()
        try await store.append([record("two")])
        #expect(try await store.all().map(\.title) == ["one", "two"])
    }

    @Test func unicodePathsRoundTrip() async throws {
        let h = try TempHome()
        let store = HistoryStore(fileURL: h.url("history.jsonl"))
        let path = "/Users/x/Library/Application Support/飞书 资料/缓存 1"
        try await store.append([record("飞书更新包", original: path)])
        let back = try await store.all()
        #expect(back.first?.originalPath == path)
        #expect(back.first?.title == "飞书更新包")
    }

    @Test func missingFileIsEmpty() async throws {
        let h = try TempHome()
        #expect(try await HistoryStore(fileURL: h.url("nope.jsonl")).all().isEmpty)
    }

    @Test func defaultLocation() {
        let home = URL(filePath: "/Users/x")
        #expect(HistoryStore.defaultURL(home: home).path == "/Users/x/Library/Application Support/MacSlim/history.jsonl")
    }

    /// 一次写入里同一规则、同一名字的记录是同一项的几个路径；分开写的是不同的项。调用方填了的不改。
    @Test func appendGivesEachItemItsOwnID() async throws {
        let h = try TempHome()
        let store = HistoryStore(fileURL: h.url("h.jsonl"))
        let session = UUID()
        func record(_ title: String, _ path: String, itemID: UUID? = nil) -> HistoryRecord {
            HistoryRecord(sessionID: session, kind: .trashed, ruleID: "r", title: title, originalPath: path,
                          trashPath: nil, bytes: 1, itemID: itemID)
        }
        let given = UUID()
        try await store.append([record("x", "/1"), record("x", "/2"), record("y", "/3"), record("y", "/4", itemID: given)])
        try await store.append([record("x", "/5")])
        let ids = try await store.all().map(\.itemID)
        #expect(ids.allSatisfy { $0 != nil })
        #expect(ids[0] == ids[1])
        #expect(ids[2] != ids[0])
        #expect(ids[3] == given)
        #expect(ids[4] != ids[0])
        #expect(HistoryRecord.itemCount(try await store.all()) == 4)
    }

    /// 上次写到一半就断了（崩溃、磁盘满），文件最后是没有换行的半行：下一条记录不能接在它后面一起丢掉。
    @Test func recordAfterTruncatedLineIsNotLost() async throws {
        let h = try TempHome()
        let url = h.url("history.jsonl")
        let store = HistoryStore(fileURL: url)
        let session = UUID()
        try await store.append([HistoryRecord(sessionID: session, kind: .trashed, ruleID: "a", title: "A",
                                              originalPath: "/a", trashPath: "/t/a", bytes: 1)])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"bytes":5,"date":"2026-12-1"#.utf8))
        try handle.close()
        try await store.append([HistoryRecord(sessionID: session, kind: .trashed, ruleID: "b", title: "B",
                                              originalPath: "/b", trashPath: "/t/b", bytes: 2)])
        let titles = try await store.all().map(\.title)
        #expect(titles == ["A", "B"], "\(titles)")
    }

    /// 乱码、不是记录的 JSON 都跳过，好的照样读出来。
    @Test func garbageLinesAreSkipped() async throws {
        let h = try TempHome()
        let url = h.url("history.jsonl")
        try Data("not json\n\u{0}\u{1}\n{}\n[1,2]\n".utf8).write(to: url)
        let store = HistoryStore(fileURL: url)
        try await store.append([record("A")])
        #expect(try await store.all().map(\.title) == ["A"])
    }

    /// 文件已经以换行结尾时不多加空行；半截的一行后面接着追加两次，两条都读得出来。
    @Test func appendHandlesFinalNewlineAndTornLine() async throws {
        let h = try TempHome()
        let url = h.url("history.jsonl")
        let store = HistoryStore(fileURL: url)
        try await store.append([record("A")])
        try await store.append([record("B")])
        let raw = try String(contentsOf: url, encoding: .utf8)
        #expect(!raw.contains("\n\n"))
        #expect(raw.hasSuffix("\n"))
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"title":"tor"#.utf8))
        try handle.close()
        try await store.append([record("C")])
        try await store.append([record("D")])
        #expect(try await store.all().map(\.title) == ["A", "B", "C", "D"])
    }
}

@Suite struct HistoryFateTests {
    private func rec(_ kind: HistoryRecord.Kind, _ session: UUID, trash: String = "/T/PyCharm2026.2") -> HistoryRecord {
        HistoryRecord(sessionID: session, kind: kind, ruleID: "r", title: "t",
                      originalPath: "/home/x", trashPath: trash, bytes: 1)
    }

    @Test func restoredThenRetrashedAndPurgedKeepsFirstOutcome() {
        let s1 = UUID(), s2 = UUID()
        let first = rec(.trashed, s1)
        let second = rec(.trashed, s2)
        let records = [first, rec(.restored, UUID()), second, rec(.purged, UUID())]
        #expect(HistoryRecord.fate(of: first, in: records) == .restored)
        #expect(HistoryRecord.fate(of: second, in: records) == .purged)
    }

    @Test func pathReusedWithoutRecordedOutcomeIsUnknown() {
        let first = rec(.trashed, UUID())
        let records = [first, rec(.trashed, UUID()), rec(.purged, UUID())]
        #expect(HistoryRecord.fate(of: first, in: records) == nil)
    }

    @Test func stillInTrashHasNoFate() {
        let first = rec(.trashed, UUID())
        let records = [first, rec(.purged, UUID(), trash: "/T/other")]
        #expect(HistoryRecord.fate(of: first, in: records) == nil)
    }
}

/// 审查 C1：应用本身没删掉，就不能动它的残留文件。
@Suite struct UninstallOrderTests {
    /// 只让 .app 移动失败，其他路径正常移进假废纸篓。
    struct AppFailingTrasher: Trasher {
        let inner: DirectoryTrasher
        func trash(_ url: URL) throws -> URL {
            if url.pathExtension == "app" { throw CocoaError(.fileWriteNoPermission) }
            return try inner.trash(url)
        }
    }

    let h: TempHome
    let app: URL
    let container: URL

    init() throws {
        h = try TempHome()
        app = try h.file("Applications/Foo.app/Contents/x", bytes: 10).deletingLastPathComponent().deletingLastPathComponent()
        container = try h.file("Library/Containers/com.foo.Foo/data", bytes: 10).deletingLastPathComponent()
    }

    private func cleaner(_ trasher: any Trasher, running: Set<String> = []) -> Cleaner {
        Cleaner(policy: testPolicy(h), trasher: trasher, history: HistoryStore(fileURL: h.url("h.jsonl")),
                runningApps: FakeRunningApps(ids: running), commandRunner: FakeCommandRunner())
    }

    @Test func failedAppLeavesLeftoversInPlace() async throws {
        let trasher = AppFailingTrasher(inner: DirectoryTrasher(trashDirectory: h.url(".Trash")))
        let report = await cleaner(trasher).uninstall(app: item("uninstall.app", [app]),
                                                      leftovers: [item("uninstall.leftover", [container])])
        #expect(FileSystem.lexists(app))
        #expect(FileSystem.lexists(container))
        guard case .failed = report.outcomes.first?.status else { Issue.record("app should fail"); return }
        #expect(report.outcomes.last?.status == .skipped(.appNotRemoved))
    }

    @Test func runningAppLeavesLeftoversInPlace() async throws {
        let report = await cleaner(DirectoryTrasher(trashDirectory: h.url(".Trash")), running: ["com.foo.Foo"])
            .uninstall(app: item("uninstall.app", [app], owners: ["com.foo.Foo"]),
                       leftovers: [item("uninstall.leftover", [container])])
        #expect(FileSystem.lexists(container))
        #expect(report.outcomes.last?.status == .skipped(.appNotRemoved))
    }

    /// 查不了应用还在不在（上一层读不到）：不当成已经删掉，残留一个都不动。
    @Test func appThatCannotBeCheckedLeavesLeftoversInPlace() async throws {
        try h.chmod("Applications", 0o000)
        defer { try? h.chmod("Applications", 0o755) }
        let report = await cleaner(DirectoryTrasher(trashDirectory: h.url(".Trash")))
            .uninstall(app: item("uninstall.app", [app]), leftovers: [item("uninstall.leftover", [container])])
        #expect(FileSystem.lexists(container))
        #expect(report.outcomes.last?.status == .skipped(.appNotRemoved))
    }

    @Test func removedAppThenTrashesLeftovers() async throws {
        let report = await cleaner(DirectoryTrasher(trashDirectory: h.url(".Trash")))
            .uninstall(app: item("uninstall.app", [app]), leftovers: [item("uninstall.leftover", [container])])
        #expect(!FileSystem.lexists(app) && !FileSystem.lexists(container))
        #expect(report.outcomes.count == 2)
        #expect(report.bytes > 0)
    }
}

/// 照片图库放在哪儿都删不掉：清理时量大小顺便找，装着图库的路径一律不动。
@Suite struct PhotosLibraryCleaningTests {
    let h: TempHome

    init() throws {
        h = try TempHome()
    }

    private func cleaner() -> Cleaner {
        Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                history: HistoryStore(fileURL: h.url("h.jsonl")), runningApps: FakeRunningApps(), commandRunner: FakeCommandRunner())
    }

    /// 名字大小写不同的图库、放在缓存和依赖里的图库（导入工具的临时文件、测试用的样例）：一样不动。
    @Test func caseVariantsAndOddPlacesAreRefused() async throws {
        try h.file("Library/Caches/com.example.importer/tmp/Old.PHOTOSLIBRARY/database/Photos.sqlite", bytes: 1_000)
        try h.file("Projects/app/node_modules/fixtures/Sample.PhotosLibrary/originals/a.jpg", bytes: 1_000)
        let items = [item("a", [h.url("Library/Caches/com.example.importer")]), item("b", [h.url("Projects/app/node_modules")])]
        let report = await cleaner().clean(items, origin: .rule)
        #expect(FileSystem.lexists(h.url("Library/Caches/com.example.importer/tmp/Old.PHOTOSLIBRARY/database/Photos.sqlite")))
        #expect(FileSystem.lexists(h.url("Projects/app/node_modules/fixtures/Sample.PhotosLibrary/originals/a.jpg")))
        #expect(report.bytes == 0)
    }

    /// 图库藏在一个读不到的文件夹（chmod 000）后面：看不到里面，就证明不了没有图库。保护策略当它受保护，
    /// 清理时整条路径不动，说清楚为什么（以前会连同图库一起移到废纸篓）。
    @Test func libraryBehindUnreadableFolderIsNotTrashed() async throws {
        try h.file("Library/Caches/com.example.sync/staging/My.photoslibrary/database/Photos.sqlite", bytes: 1_000)
        try h.file("Library/Caches/com.example.sync/blob", bytes: 10_000)
        try h.chmod("Library/Caches/com.example.sync/staging", 0o000)
        defer { try? h.chmod("Library/Caches/com.example.sync/staging", 0o755) }
        #expect(testPolicy(h).protection(within: h.url("Library/Caches/com.example.sync")) == .hard)
        let report = await cleaner().clean([item("a", [h.url("Library/Caches/com.example.sync")])], origin: .rule)
        #expect(FileSystem.lexists(h.url("Library/Caches/com.example.sync/blob")), "parent holding the library went to the Trash")
        #expect(report.outcomes.first?.status == .failed("有读不到的文件夹，为安全起见没有移动"))
        #expect(report.bytes == 0)
    }

    /// 替身：指向图库（或装着图库的文件夹）的替身只是个链接，移走它没关系；经过替身走进图库的路径受保护。
    @Test func symlinkTricks() async throws {
        try h.file("Pictures/Photos Library.photoslibrary/database/Photos.sqlite", bytes: 1_000)
        try h.symlink("Library/Caches/com.example.link/lib", to: h.url("Pictures/Photos Library.photoslibrary"))
        try h.symlink("Library/Caches/com.example.via", to: h.url("Pictures"))
        let policy = testPolicy(h)
        #expect(policy.protection(within: h.url("Library/Caches/com.example.via/Photos Library.photoslibrary/database")) == .hard)
        _ = await cleaner().clean([item("a", [h.url("Library/Caches/com.example.link")])], origin: .rule)
        #expect(FileSystem.lexists(h.url("Pictures/Photos Library.photoslibrary/database/Photos.sqlite")))
    }
}
