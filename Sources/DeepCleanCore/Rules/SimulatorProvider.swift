import Foundation

/// 读 `xcrun simctl list devices --json`：已失效的设备合成一项，每台关机的可用设备各一项（按最近有没有启动过给建议）。
/// 删除走 simctl 命令，无法进废纸篓。
public struct SimulatorProvider: ItemProvider {
    public let id = "simulators"

    public init() {}

    static let xcrun = "/usr/bin/xcrun"

    private struct Listing: Decodable {
        let devices: [String: [Device]]
    }

    private struct Device: Decodable {
        let udid: String
        let name: String
        let state: String
        let isAvailable: Bool?
        let lastBootedAt: String?
    }

    public func items(in env: ScanEnvironment) async throws -> ProviderOutput {
        let list = ShellCommand(executable: Self.xcrun, arguments: ["simctl", "list", "devices", "--json"])
        guard let output = try? await env.commandRunner.run(list), output.status == 0,
              let listing = try? JSONDecoder().decode(Listing.self, from: output.stdout) else {
            return ProviderOutput(items: [], softPaths: [])
        }

        let devicesDir = env.home.appending(path: "Library/Developer/CoreSimulator/Devices", directoryHint: .isDirectory)
        func dir(_ udid: String) -> URL { devicesDir.appending(path: udid, directoryHint: .isDirectory) }

        var unavailable: [URL] = []
        var items: [CleanItem] = []
        for runtime in listing.devices.keys.sorted() {
            let runtimeName = Self.runtimeDisplayName(runtime)
            for device in listing.devices[runtime]!.sorted(by: { $0.name < $1.name }) {
                if device.isAvailable == false {
                    unavailable.append(dir(device.udid))
                } else if device.state == "Shutdown" {
                    let booted = device.lastBootedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
                    var (safety, why) = Verdict.byRecentUse(
                        booted, now: env.now, withinDays: 30,
                        inUse: { tr("\(Verdict.ago($0))还启动过；删了这台模拟器上装的应用和数据就没了") },
                        idle: { $0.map { tr("已经 \($0) 天没启动了，需要时在 Xcode 里再建一台") } ?? tr("从来没启动过，需要时在 Xcode 里再建一台") })
                    // 不知道启动过没有（新装的 Xcode 自带的设备）：删了也省不了多少，而且 simctl delete 无法恢复
                    if booted == nil { safety = .review }
                    items.append(CleanItem(
                        ruleID: "simulator.device.\(device.udid)", title: tr("模拟器 \(device.name)（\(runtimeName)）"),
                        category: .developer, safety: safety,
                        action: .run(ShellCommand(executable: Self.xcrun, arguments: ["simctl", "delete", device.udid])),
                        paths: [dir(device.udid)], ownerBundleIDs: ["com.apple.iphonesimulator"],
                        consequence: why))
                }
            }
        }
        if !unavailable.isEmpty {
            items.insert(CleanItem(
                ruleID: "simulator.unavailable", title: tr("已失效的模拟器"), category: .developer, safety: .review,
                action: .run(ShellCommand(executable: Self.xcrun, arguments: ["simctl", "delete", "unavailable"])),
                paths: unavailable,
                consequence: tr("它们的模拟器系统已经删掉了，重新下载那个系统就又能用。删了就连同里面的应用和数据一起没了，无法恢复")), at: 0)
        }
        return ProviderOutput(items: items, softPaths: [])
    }

    /// `com.apple.CoreSimulator.SimRuntime.iOS-27-0` → `iOS 27.0`
    static func runtimeDisplayName(_ id: String) -> String {
        let last = id.split(separator: ".").last.map(String.init) ?? id
        let parts = last.split(separator: "-").map(String.init)
        guard parts.count >= 2 else { return last }
        return "\(parts[0]) \(parts.dropFirst().joined(separator: "."))"
    }
}
