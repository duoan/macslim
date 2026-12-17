import Foundation
import Testing
@testable import DeepCleanCore

/// 在别的页面清理、卸载、恢复之后，一键瘦身的结果要跟着变。
@Suite struct ScanRefreshTests {
    private func result(_ items: [CleanItem]) -> ScanResult {
        ScanResult(items: items, skipped: [], softPaths: [], duration: .seconds(3))
    }

    @Test func itemIsGoneOnlyWhenNoPathIsLeft() throws {
        let h = try TempHome()
        let a = try h.file("Library/Caches/a/x")
        let b = h.url("Library/Caches/b")
        #expect(!item("both", [a.deletingLastPathComponent(), b]).isGone)
        #expect(item("missing", [b]).isGone)
        #expect(item("empty", []).isGone)
        // 命令类的（brew cleanup 之类）看不出来，一律当作还在
        let command = CleanItem(ruleID: "cmd", title: "cmd", category: .developer, safety: .safe,
                                action: .run(ShellCommand(executable: "/usr/bin/true", arguments: [])),
                                paths: [b], consequence: "")
        #expect(!command.isGone)
    }

    /// 上一层改成读不到了（查不了还在不在）：不算已经不在，留给清理时报"读不到"。
    @Test func itemBehindAnUnreadableFolderIsNotGone() throws {
        let h = try TempHome()
        let a = try h.file("Library/Caches/p/a")
        try h.chmod("Library/Caches/p", 0o000)
        defer { try? h.chmod("Library/Caches/p", 0o755) }
        #expect(!item("locked", [a]).isGone)
    }

    @Test func droppingGoneItemsKeepsTheRest() throws {
        let h = try TempHome()
        let kept = try h.file("Library/Caches/kept/x").deletingLastPathComponent()
        var stillThere = item("kept", [kept])
        stillThere.bytes = 10
        var gone = item("gone", [h.url("Library/Caches/gone")])
        gone.bytes = 20
        let pruned = result([stillThere, gone]).droppingGoneItems()
        #expect(pruned.items.map(\.ruleID) == ["kept"])
        #expect(pruned.items.first?.bytes == 10)
        #expect(pruned.duration == .seconds(3))
    }

    /// 重新扫描后：用户自己勾掉的还是不勾，勾上的还勾着；新冒出来的按默认建议勾。
    @Test func rescanKeepsTheUsersSelection() {
        let picked = item("picked", [URL(filePath: "/x/picked")])
        let unpicked = item("unpicked", [URL(filePath: "/x/unpicked")])
        let fresh = item("fresh", [URL(filePath: "/x/fresh")])
        let freshReview = item("freshReview", [URL(filePath: "/x/review")], safety: .review)
        let busy = item("busy", [URL(filePath: "/x/busy")], owners: ["com.example.busy"])
        let new = result([picked, unpicked, fresh, freshReview, busy])
        let selection = new.selection(keeping: [picked.id, busy.id], known: [picked.id, unpicked.id, busy.id],
                                      running: ["com.example.busy"])
        #expect(selection == [picked.id, fresh.id])
    }
}
