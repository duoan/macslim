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
}
