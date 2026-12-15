import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct CleanItemTests {
    private func item(_ safety: Safety, owners: [String] = ["com.google.Chrome"]) -> CleanItem {
        CleanItem(ruleID: "chrome.cache", title: "Chrome · 网页缓存", category: .browser, safety: safety,
                  action: .trash, paths: [URL(filePath: "/tmp/x")], ownerBundleIDs: owners, consequence: "")
    }

    @Test func defaultSelectionRule() {
        #expect(item(.safe).isDefaultSelected(running: []))
        #expect(item(.safe).isDefaultSelected(running: ["com.other.App"]))
        #expect(!item(.safe).isDefaultSelected(running: ["COM.GOOGLE.CHROME"]))
        #expect(!item(.review).isDefaultSelected(running: []))
    }

    @Test func commandItemsAreIrreversible() {
        var i = item(.safe)
        #expect(i.isReversible)
        i.action = .run(ShellCommand(executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "unavailable"]))
        #expect(!i.isReversible)
    }
}
