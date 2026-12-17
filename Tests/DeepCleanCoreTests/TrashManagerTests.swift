import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct TrashManagerTests {
    let h: TempHome
    let history: HistoryStore
    let manager: TrashManager

    init() throws {
        h = try TempHome()
        history = HistoryStore(fileURL: h.url("history.jsonl"))
        manager = TrashManager(history: history, trashDirectory: h.url(".Trash"))
    }

    /// 用真正的 Cleaner + DirectoryTrasher 把 Library/Caches/<name> 移进假废纸篓。
    @discardableResult
    private func cleanCache(_ name: String, bytes: Int = 10_000) async throws -> CleanReport {
        let f = try h.file("Library/Caches/\(name)/data", bytes: bytes)
        let cleaner = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: history, runningApps: FakeRunningApps(), commandRunner: FakeCommandRunner())
        return await cleaner.clean([item("c", [f.deletingLastPathComponent()])], origin: .rule)
    }

    private func exists(_ rel: String) -> Bool { FileSystem.lexists(h.url(rel)) }

    @Test func restorePutsItemBack() async throws {
        try await cleanCache("a")
        let inTrash = try await manager.deepCleanItemsInTrash()
        #expect(inTrash.count == 1)
        let outcomes = await manager.restore(inTrash, sessionID: UUID())
        #expect(outcomes == [.restored(inTrash[0])])
        #expect(exists("Library/Caches/a/data"))
        #expect(!exists(".Trash/a"))
        #expect(try await manager.deepCleanItemsInTrash().isEmpty)
        #expect(try await history.all().last?.kind == .restored)
    }

    @Test func restoreRecreatesMissingParentFolders() async throws {
        let f = try h.file("Library/Caches/deep/nested/thing", bytes: 1_000)
        let cleaner = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: history, runningApps: FakeRunningApps(), commandRunner: FakeCommandRunner())
        _ = await cleaner.clean([item("c", [f])], origin: .rule)
        try FileManager.default.removeItem(at: h.url("Library/Caches/deep"))
        let outcomes = await manager.restore(try await manager.deepCleanItemsInTrash(), sessionID: UUID())
        guard case .restored = outcomes.first else { Issue.record("not restored"); return }
        #expect(exists("Library/Caches/deep/nested/thing"))
    }

    @Test func restoreRefusesWhenOriginalRecreated() async throws {
        try await cleanCache("Cache")
        let fresh = try h.file("Library/Caches/Cache/new-data", bytes: 100)
        let inTrash = try await manager.deepCleanItemsInTrash()
        let outcomes = await manager.restore(inTrash, sessionID: UUID())
        #expect(outcomes == [.conflict(inTrash[0])])
        #expect(exists(".Trash/Cache/data"))
        #expect(FileSystem.lexists(fresh))
        #expect(!exists("Library/Caches/Cache/data"))
    }

    @Test func restoreReportsMissingWhenGone() async throws {
        try await cleanCache("a")
        let inTrash = try await manager.deepCleanItemsInTrash()
        try FileManager.default.removeItem(at: h.url(".Trash/a"))
        #expect(await manager.restore(inTrash, sessionID: UUID()) == [.missing(inTrash[0])])
        #expect(!exists("Library/Caches/a"))
    }

    @Test func purgeOnlyRemovesDeepCleanItems() async throws {
        try await cleanCache("a")
        try h.file(".Trash/mine.txt", bytes: 5_000)
        #expect(try await manager.deepCleanTrashSize() >= 10_000)
        let result = try await manager.purgeDeepCleanItems(sessionID: UUID())
        #expect(result.bytes >= 10_000)
        #expect(result.failures.isEmpty)
        #expect(!exists(".Trash/a"))
        #expect(exists(".Trash/mine.txt"))
        #expect(try await history.all().last?.kind == .purged)
    }

    @Test func restoredOrPurgedNotListed() async throws {
        try await cleanCache("a")
        try await cleanCache("b")
        let first = try await manager.deepCleanItemsInTrash()
        #expect(first.count == 2)
        _ = await manager.restore(first.filter { $0.trashPath!.hasSuffix("/a") }, sessionID: UUID())
        #expect(try await manager.deepCleanItemsInTrash().map(\.trashPath) == [h.url(".Trash/b").path])
        _ = try await manager.purgeDeepCleanItems(sessionID: UUID())
        #expect(try await manager.deepCleanItemsInTrash().isEmpty)
        #expect(try await manager.deepCleanTrashSize() == 0)
    }

    @Test func entireTrashSizeNilWhenUnreadable() async throws {
        try h.file(".Trash/mine.txt", bytes: 5_000)
        #expect((manager.entireTrashSize() ?? 0) >= 5_000)
        try h.chmod(".Trash", 0o000)
        #expect(manager.entireTrashSize() == nil)
    }

    @Test func emptyEntireTrashRemovesEverything() async throws {
        try await cleanCache("a")
        try h.file(".Trash/mine.txt", bytes: 5_000)
        let result = try await manager.emptyEntireTrash(sessionID: UUID())
        #expect(result.bytes >= 15_000)
        #expect(try FileManager.default.contentsOfDirectory(atPath: h.url(".Trash").path).isEmpty)
        #expect(try await manager.deepCleanItemsInTrash().isEmpty)
        #expect(try await history.all().last?.kind == .purged)
    }
    // MARK: 审查 C2 / I1：只认 Deep Clean 自己放进去的那一个文件

    /// Deep Clean 移走 Installer.dmg 之后，用户在 Finder 里清空了废纸篓，又自己扔进一个同名文件。
    private func reusedTrashPath() async throws -> URL {
        try await cleanCache("Installer.dmg")
        try FileManager.default.removeItem(at: h.url(".Trash/Installer.dmg"))
        return try h.file(".Trash/Installer.dmg/mine", bytes: 5_000)
    }

    @Test func purgeSkipsUsersOwnItemAtReusedTrashPath() async throws {
        let mine = try await reusedTrashPath()
        #expect(try await manager.deepCleanItemsInTrash().isEmpty)
        _ = try await manager.purgeDeepCleanItems(sessionID: UUID())
        #expect(FileSystem.lexists(mine))
    }

    @Test func restoreSkipsUsersOwnItemAtReusedTrashPath() async throws {
        let mine = try await reusedTrashPath()
        let records = try await history.all()
        let record = try #require(records.first { $0.kind == .trashed })
        #expect(await manager.restore([record], sessionID: UUID()) == [.missing(record)])
        #expect(FileSystem.lexists(mine))
        #expect(!exists("Library/Caches/Installer.dmg"))
    }

    @Test func purgeAndRestoreIgnoreRecordsPointingOutsideTrash() async throws {
        let live = try h.file("Library/Caches/live/data", bytes: 1_000).deletingLastPathComponent()
        let record = HistoryRecord(sessionID: UUID(), kind: .trashed, ruleID: "c", title: "live",
                                   originalPath: h.url("Library/Caches/other").path, trashPath: live.path, bytes: 1_000,
                                   fileID: FileSystem.identity(live))
        try await history.append([record])
        #expect(try await manager.deepCleanItemsInTrash().isEmpty)
        _ = try await manager.purgeDeepCleanItems(sessionID: UUID())
        #expect(await manager.restore([record], sessionID: UUID()) == [.missing(record)])
        #expect(FileSystem.lexists(live))
        #expect(!exists("Library/Caches/other"))
    }

    @Test func recordsWithoutIdentityAreNotPurged() async throws {
        let f = try h.file(".Trash/old", bytes: 1_000)
        try await history.append([HistoryRecord(sessionID: UUID(), kind: .trashed, ruleID: "c", title: "old",
                                                originalPath: h.url("Library/Caches/old").path, trashPath: f.path,
                                                bytes: 1_000)])
        #expect(try await manager.deepCleanItemsInTrash().isEmpty)
        _ = try await manager.purgeDeepCleanItems(sessionID: UUID())
        #expect(FileSystem.lexists(f))
    }

    /// 清理记录按项目算（"等 N 项"），恢复结果也按项目算；一项有好几个路径时把文件数另外写出来。
    @Test func restoreCountsItemsLikeTheHistoryRecord() async throws {
        let parts = try (1...3).map { try h.file("Library/Caches/multi/part\($0)", bytes: 1_000) }
        let single = try h.file("Library/Caches/single/data", bytes: 1_000)
        let cleaner = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: history, runningApps: FakeRunningApps(), commandRunner: FakeCommandRunner())
        _ = await cleaner.clean([item("multi", parts), item("single", [single])], origin: .rule)
        let inTrash = try await manager.deepCleanItemsInTrash()
        #expect(inTrash.count == 4)
        #expect(HistoryRecord.itemCount(inTrash) == 2)
        let outcomes = await manager.restore(inTrash, sessionID: UUID())
        #expect(RestoreOutcome.summary(outcomes) == "已恢复 2 项（共 4 个文件和文件夹）。")
        let one = await manager.restore([], sessionID: UUID())
        #expect(RestoreOutcome.summary(one) == "已恢复 0 项。")
    }

    @Test func restoringOnePathOfAnItemCountsOneItem() async throws {
        try await cleanCache("a")
        let outcomes = await manager.restore(try await manager.deepCleanItemsInTrash(), sessionID: UUID())
        #expect(RestoreOutcome.summary(outcomes) == "已恢复 1 项。")
    }

    // MARK: 按项目算，不按名字算（QA 第二轮）

    private func cleaner() -> Cleaner {
        Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                history: history, runningApps: FakeRunningApps(), commandRunner: FakeCommandRunner())
    }

    /// 两次清理清的东西名字一样（都叫 c），一起恢复是两项，不是一项。
    @Test func twoSessionsWithTheSameTitleAreTwoItems() async throws {
        try await cleanCache("a")
        try await cleanCache("b")
        let inTrash = try await manager.deepCleanItemsInTrash()
        #expect(Set(inTrash.map(\.sessionID)).count == 2)
        #expect(HistoryRecord.itemCount(inTrash) == 2)
        #expect(HistoryRecord.itemSummary(inTrash) == "c 等 2 项")
        let outcomes = await manager.restore(inTrash, sessionID: UUID())
        #expect(RestoreOutcome.summary(outcomes) == "已恢复 2 项。")
    }

    /// 卸载 VLC：应用和三项残留，其中两项名字一样（不同位置下都叫 org.videolan.vlc）。
    /// 清理记录的"等 N 项"和恢复结果都是 4 项。
    @Test func sameTitledItemsOfOneUninstallAreCountedApart() async throws {
        let app = try h.file("Applications/VLC.app/Contents/x", bytes: 1_000).deletingLastPathComponent().deletingLastPathComponent()
        let support = try h.file("Library/Application Support/org.videolan.vlc/data", bytes: 1_000).deletingLastPathComponent()
        let caches = try h.file("Library/Caches/org.videolan.vlc/data", bytes: 1_000).deletingLastPathComponent()
        let state = try h.file("Library/Saved Application State/org.videolan.vlc.savedState/data", bytes: 1_000)
            .deletingLastPathComponent()
        func leftover(_ title: String, _ url: URL) -> CleanItem {
            CleanItem(ruleID: "uninstall.leftover", title: title, category: .apps, safety: .review, action: .trash,
                      paths: [url], consequence: "")
        }
        let report = await cleaner().uninstall(
            app: CleanItem(ruleID: "uninstall.app", title: "VLC", category: .apps, safety: .review, action: .trash,
                           paths: [app], consequence: ""),
            leftovers: [leftover("VLC · org.videolan.vlc", support), leftover("VLC · org.videolan.vlc", caches),
                        leftover("VLC · org.videolan.vlc.savedState", state)])
        #expect(report.outcomes.count == 4)
        let records = try await history.all().filter { $0.sessionID == report.sessionID }
        #expect(records.count == 4)
        #expect(HistoryRecord.itemCount(records) == 4)
        #expect(HistoryRecord.itemSummary(records) == "VLC、VLC · org.videolan.vlc、VLC · org.videolan.vlc.savedState 等 4 项")
        let outcomes = await manager.restore(try await manager.deepCleanItemsInTrash(), sessionID: UUID())
        #expect(RestoreOutcome.summary(outcomes) == "已恢复 4 项。")
    }

    /// 一项有两个路径：记录里是一个名字、一项，恢复也说一项（另外写出是两个文件）。
    @Test func oneItemWithTwoPathsIsOneItem() async throws {
        let a = try h.file("Library/Caches/two/a", bytes: 1_000)
        let b = try h.file("Library/Caches/two/b", bytes: 1_000)
        _ = await cleaner().clean([item("two", [a, b])], origin: .rule)
        let records = try await history.all()
        #expect(records.count == 2)
        #expect(Set(records.map(\.itemID)).count == 1)
        #expect(HistoryRecord.itemCount(records) == 1)
        #expect(HistoryRecord.itemSummary(records) == "two")
        let outcomes = await manager.restore(try await manager.deepCleanItemsInTrash(), sessionID: UUID())
        #expect(RestoreOutcome.summary(outcomes) == "已恢复 1 项（共 2 个文件和文件夹）。")
    }

    /// 以前写的记录没有 itemID：至少按清理会话分开，两次清理里同名的东西不算成一项。
    @Test func oldRecordsWithoutItemIDAreCountedPerSession() throws {
        func old(_ session: UUID, _ title: String, _ path: String) -> HistoryRecord {
            HistoryRecord(sessionID: session, kind: .trashed, ruleID: "c", title: title, originalPath: path,
                          trashPath: nil, bytes: 1)
        }
        let first = UUID(), second = UUID()
        let records = [old(first, "c", "/a/1"), old(first, "c", "/a/2"), old(second, "c", "/b")]
        #expect(records.allSatisfy { $0.itemID == nil })
        #expect(HistoryRecord.itemCount(records) == 2)
        #expect(HistoryRecord.itemCount(Array(records.prefix(2))) == 1)
    }

    /// 前三个名字，多的写"等 N 项"；名字一样的只写一次，但项数照算。
    @Test func itemSummaryNamesTheFirstFewItems() {
        let session = UUID()
        let records = ["a", "b", "c", "d"].map {
            HistoryRecord(sessionID: session, kind: .trashed, ruleID: $0, title: $0, originalPath: nil, trashPath: nil, bytes: 1)
        }
        #expect(HistoryRecord.itemSummary(records) == "a、b、c 等 4 项")
        #expect(HistoryRecord.itemSummary(Array(records.prefix(3))) == "a、b、c")
        #expect(HistoryRecord.itemSummary(records, showing: 8) == "a、b、c、d")
        #expect(HistoryRecord.itemSummary([]) == "")
    }
}
