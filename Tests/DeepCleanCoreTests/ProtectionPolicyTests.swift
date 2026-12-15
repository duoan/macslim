import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct ProtectionPolicyTests {
    let h: TempHome
    let policy: ProtectionPolicy
    let chrome = "Library/Application Support/Google/Chrome"

    init() throws {
        h = try TempHome()
        policy = ProtectionPolicy(home: h.root, applicationsDirs: [h.url("Applications"), h.url("SysApps")])
    }

    @Test func hardSubtreesRefuseEvenManual() {
        let keychain = h.url("Library/Keychains/login.keychain-db")
        #expect(policy.protection(of: keychain) == .hard)
        #expect(!policy.permits(keychain, origin: .manual))
        #expect(!policy.permits(keychain, origin: .uninstall))
        #expect(policy.protection(of: h.url("Library/Mail/V10/x")) == .hard)
        #expect(policy.protection(of: h.url("Library/Messages/chat.db")) == .hard)
        #expect(policy.protection(of: h.url("Library/Mobile Documents/com~apple~CloudDocs/a.txt")) == .hard)
    }

    @Test func topLevelFolderItselfHardContentsNot() {
        #expect(policy.protection(of: h.root) == .hard)
        #expect(policy.protection(of: h.url("Documents")) == .hard)
        #expect(policy.protection(of: h.url("Documents/a.txt")) == .soft)
        #expect(policy.protection(of: h.url("Library")) == .hard)
        #expect(policy.protection(of: h.url("Library/Caches")) == .hard)
        #expect(policy.protection(of: h.url("Library/Caches/com.x")) == .none)
        #expect(policy.protection(of: h.url("Downloads")) == .hard)
        #expect(policy.protection(of: h.url("Downloads/old.dmg")) == .none)
        #expect(policy.protection(of: h.url(".Trash")) == .hard)
    }

    @Test func photosLibraryIsHard() {
        #expect(policy.protection(of: h.url("Pictures/Photos Library.photoslibrary/database/x")) == .hard)
        #expect(policy.protection(of: h.url("Pictures/Photos Library.photoslibrary")) == .hard)
        #expect(policy.protection(of: h.url("Pictures/holiday.jpg")) == .soft)
    }

    @Test func chromeUserDataSoftCacheNot() {
        #expect(policy.protection(of: h.url("\(chrome)/Profile 1/Cookies")) == .soft)
        #expect(policy.protection(of: h.url("\(chrome)/Default/History-journal")) == .soft)
        #expect(policy.protection(of: h.url("\(chrome)/Default/Local Storage/leveldb/1.log")) == .soft)
        #expect(policy.protection(of: h.url("\(chrome)/Default/Cache")) == .none)
        #expect(policy.protection(of: h.url("\(chrome)/OptGuideOnDeviceModel")) == .none)
        #expect(policy.protection(of: h.url("Library/Application Support/LarkShell/sdk_storage/db")) == .soft)
        #expect(policy.protection(of: h.url("Library/Application Support/LarkShell/aha")) == .soft)
        #expect(policy.protection(of: h.url("Library/Application Support/LarkShell/update/update.noindex")) == .none)
        #expect(policy.protection(of: h.url("Projects/app/main.swift")) == .soft)
    }

    @Test func softBlocksRuleAllowsManualUninstall() {
        let cookies = h.url("\(chrome)/Default/Cookies")
        #expect(!policy.permits(cookies, origin: .rule))
        #expect(policy.permits(cookies, origin: .manual))
        #expect(policy.permits(cookies, origin: .uninstall))
        let cache = h.url("\(chrome)/Default/Cache")
        #expect(policy.permits(cache, origin: .rule))
    }

    @Test func outsideAllowedRootsRefused() {
        let system = URL(filePath: "/System/Library/x")
        for origin in [DeleteOrigin.rule, .manual, .uninstall] {
            #expect(!policy.permits(system, origin: origin))
        }
        #expect(policy.permits(h.url("Applications/Foo.app"), origin: .uninstall))
        #expect(policy.permits(h.url("SysApps/Foo.app"), origin: .uninstall))
        #expect(!policy.permits(h.url("Applications"), origin: .uninstall))
        #expect(!policy.permits(h.url("SysApps"), origin: .uninstall))
        #expect(!policy.isWithinAllowedRoots(h.root))
        #expect(policy.isWithinAllowedRoots(h.url("Library/Caches/x")))
    }

    @Test func extraSoftPathsApply() {
        let current = h.url("Library/Application Support/JetBrains/PyCharm2026.3")
        #expect(policy.protection(of: current.appending(path: "options")) == .none)
        let p = policy.adding(softPaths: [current])
        #expect(p.protection(of: current) == .soft)
        #expect(p.protection(of: current.appending(path: "options/ide.xml")) == .soft)
        #expect(!p.permits(current, origin: .rule))
    }

    @Test func dotDotIsNormalized() {
        #expect(policy.protection(of: h.url("Library/Caches/../Keychains/x")) == .hard)
        #expect(!policy.permits(h.url("Library/Caches/../../Library"), origin: .manual))
    }
}
