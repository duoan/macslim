import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct InstalledAppsTests {
    private func makeApp(_ h: TempHome, _ rel: String, id: String, name: String) throws {
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try h.dir("\(rel)/Contents/MacOS")
        try data.write(to: h.url("\(rel)/Contents/Info.plist"))
    }

    @Test func readsBundleIDAndName() throws {
        let h = try TempHome()
        try makeApp(h, "Applications/Foo.app", id: "com.foo.Foo", name: "Foo")
        try makeApp(h, "Applications/Utilities/Bar.app", id: "com.bar.Bar", name: "Bar")
        try makeApp(h, "Applications/Deep/Nested/Too.app", id: "com.too.Deep", name: "TooDeep")
        try h.dir("Applications/Broken.app/Contents")
        let apps = InstalledApps.scan(dirs: [h.url("Applications")]).sorted { $0.name < $1.name }
        #expect(apps.map(\.name) == ["Bar", "Foo"])
        #expect(apps.map(\.bundleID) == ["com.bar.Bar", "com.foo.Foo"])
        #expect(paths(apps.map(\.url)) == [h.url("Applications/Utilities/Bar.app").path, h.url("Applications/Foo.app").path])
    }

    @Test func nameFallsBackToFileName() throws {
        let h = try TempHome()
        let plist: [String: Any] = ["CFBundleIdentifier": "com.x.Y"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try h.dir("Applications/Yay.app/Contents")
        try data.write(to: h.url("Applications/Yay.app/Contents/Info.plist"))
        #expect(InstalledApps.scan(dirs: [h.url("Applications")]).map(\.name) == ["Yay"])
    }

    /// 界面上用 Finder 里看到的名字：VS Code 的 CFBundleName 是 "Code"，文件名才是 "Visual Studio Code"。
    /// name 不变，规则还拿它去对文件夹名（~/Library/Application Support/Code）。
    @Test func displayNameIsWhatFinderShows() throws {
        let h = try TempHome()
        try makeApp(h, "Applications/Visual Studio Code.app", id: "com.microsoft.VSCode", name: "Code")
        let app = try #require(InstalledApps.scan(dirs: [h.url("Applications")]).first)
        #expect(app.name == "Code")
        #expect(app.displayName == "Visual Studio Code")
        #expect(InstalledApp(url: app.url, bundleID: app.bundleID, name: "Code").displayName == "Code")
    }
}

@Suite struct PermissionsTests {
    @Test func fdaProbeDeniedWhenUnreadable() throws {
        let h = try TempHome()
        try h.file("Library/Safari/History.db")
        try h.chmod("Library/Safari", 0o000)
        #expect(!Permissions.hasFullDiskAccess(probes: [h.url("Library/Safari"), h.url("Library/Mail")]))
    }

    @Test func fdaProbeGrantedWhenReadable() throws {
        let h = try TempHome()
        try h.file("Library/Mail/x")
        #expect(Permissions.hasFullDiskAccess(probes: [h.url("Library/Safari"), h.url("Library/Mail")]))
    }

    @Test func fdaProbeFalseWhenNothingExists() throws {
        let h = try TempHome()
        #expect(!Permissions.hasFullDiskAccess(probes: [h.url("Library/Safari")]))
    }

    @Test func settingsLinksAreExact() {
        #expect(Permissions.fullDiskAccessSettings.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        #expect(Permissions.appManagementSettings.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")
    }
}
