import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct SimulatorProviderTests {
    static let json = """
    {
      "devices" : {
        "com.apple.CoreSimulator.SimRuntime.iOS-27-0" : [
          { "udid" : "AAAA", "name" : "iPhone 18 Pro", "state" : "Shutdown", "isAvailable" : true },
          { "udid" : "BBBB", "name" : "iPhone 18", "state" : "Booted", "isAvailable" : true }
        ],
        "com.apple.CoreSimulator.SimRuntime.iOS-17-5" : [
          { "udid" : "CCCC", "name" : "iPhone 15", "state" : "Shutdown", "isAvailable" : false,
            "availabilityError" : "runtime profile not found" }
        ]
      }
    }
    """

    let listArgs = ["simctl", "list", "devices", "--json"]

    @Test func parsesSimctlJSON() async throws {
        let h = try TempHome()
        let runner = FakeCommandRunner()
        runner.responses[listArgs] = CommandOutput(status: 0, stdout: Data(Self.json.utf8), stderr: Data())
        let out = try await SimulatorProvider().items(in: testEnvironment(h, runner: runner))

        let unavailable = try #require(out.items.first { $0.ruleID == "simulator.unavailable" })
        #expect(unavailable.action == .run(ShellCommand(executable: "/usr/bin/xcrun",
                                                        arguments: ["simctl", "delete", "unavailable"])))
        #expect(unavailable.safety == .review)  // 删了运行时它们才失效，重新下载又能用；而且 simctl delete 无法恢复
        #expect(paths(unavailable.paths) == [h.url("Library/Developer/CoreSimulator/Devices/CCCC").path])

        let devices = out.items.filter { $0.ruleID.hasPrefix("simulator.device.") }
        #expect(devices.map(\.ruleID) == ["simulator.device.AAAA"])
        let d = try #require(devices.first)
        #expect(d.title == "模拟器 iPhone 18 Pro（iOS 27.0）")
        #expect(d.safety == .review)  // 没有 lastBootedAt：不知道用没用过，不替用户删（simctl delete 无法恢复）
        #expect(d.action == .run(ShellCommand(executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "AAAA"])))
        #expect(d.ownerBundleIDs == ["com.apple.iphonesimulator"])
        #expect(!d.isReversible)
    }

    @Test func simctlFailureYieldsNothing() async throws {
        let h = try TempHome()
        let failing = FakeCommandRunner()
        failing.defaultResponse = CommandOutput(status: 72, stdout: Data(), stderr: Data("no xcrun".utf8))
        #expect(try await SimulatorProvider().items(in: testEnvironment(h, runner: failing)).items.isEmpty)
        let throwing = FakeCommandRunner()
        throwing.throwsError = true
        #expect(try await SimulatorProvider().items(in: testEnvironment(h, runner: throwing)).items.isEmpty)
    }
}

@Suite struct DeviceSupportProviderTests {
    @Test func keepsNewestDeviceSupportPerPlatform() async throws {
        let h = try TempHome()
        try h.dir("Library/Developer/Xcode/iOS DeviceSupport/17.5 (21F79)")
        try h.dir("Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 18.2 (22C152)")
        try h.dir("Library/Developer/Xcode/watchOS DeviceSupport/Watch7,1 11.2 (22S99)")
        let out = try await DeviceSupportProvider().items(in: testEnvironment(h))
        let i = try #require(out.items.first)
        #expect(out.items.count == 1)
        #expect(i.ruleID == "xcode.deviceSupport")
        #expect(i.safety == .safe)
        #expect(paths(i.paths) == [h.url("Library/Developer/Xcode/iOS DeviceSupport/17.5 (21F79)").path])
    }
}

@Suite struct DownloadsInstallersProviderTests {
    @Test func oldInstallersOnly() async throws {
        let h = try TempHome()
        let now = Date()
        let day: TimeInterval = 86_400
        try h.file("Downloads/a.dmg", modified: now - 8 * day)
        try h.file("Downloads/b.PKG", modified: now - 30 * day)
        try h.file("Downloads/c.dmg", modified: now - 1 * day)
        try h.file("Downloads/d.txt", modified: now - 30 * day)
        try h.file("Downloads/sub/e.zip", modified: now - 30 * day)
        for name in ["a.dmg", "b.PKG", "c.dmg"] { try markDownloaded(h.url("Downloads/\(name)")) }
        let out = try await DownloadsInstallersProvider().items(in: testEnvironment(h, now: now))
        let i = try #require(out.items.first)
        #expect(i.ruleID == "downloads.installers")
        #expect(i.safety == .safe)
        #expect(i.category == .apps)
        #expect(paths(i.paths) == [h.url("Downloads/a.dmg").path, h.url("Downloads/b.PKG").path])
    }
}
