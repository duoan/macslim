import Foundation
import Testing
@testable import DeepCleanCore

final class FakeQuitter: AppQuitting, @unchecked Sendable {
    var running: Bool
    var quits: Bool
    var relaunched: [String] = []
    init(running: Bool, quits: Bool = true) {
        self.running = running
        self.quits = quits
    }
    func isRunning(_ bundleID: String) -> Bool { running }
    func quit(_ bundleID: String) async -> Bool {
        if quits { running = false }
        return !running
    }
    func relaunch(_ bundleID: String) { relaunched.append(bundleID) }
}

@Suite struct ChromeAISwitchTests {
    let h: TempHome
    let chrome = "Library/Application Support/Google/Chrome"

    init() throws {
        h = try TempHome()
        try h.file("\(chrome)/OptGuideOnDeviceModel/weights.bin", bytes: 50_000)
        try Data(#"{"browser":{"x":1},"optimization_guide":{"on_device_foundational_model_user_settings":true,"keep":2}}"#.utf8)
            .write(to: h.url("\(chrome)/Local State"))
    }

    private func toggle(_ quitter: FakeQuitter) -> ChromeAISwitch {
        let cleaner = Cleaner(policy: testPolicy(h), trasher: DirectoryTrasher(trashDirectory: h.url(".Trash")),
                              history: HistoryStore(fileURL: h.url("h.jsonl")), runningApps: FakeRunningApps(),
                              commandRunner: FakeCommandRunner())
        return ChromeAISwitch(ai: ChromeOnDeviceAI(home: h.root), quitter: quitter, cleaner: cleaner,
                              backupDir: h.url("backups"))
    }

    private func localState() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: h.url("\(chrome)/Local State"))) as! [String: Any]
    }

    @Test func quitsDisablesRemovesAndReopens() async throws {
        let quitter = FakeQuitter(running: true)
        let result = await toggle(quitter).disableAndRemove()
        guard case .done(let freed) = result else { Issue.record("\(result)"); return }
        #expect(freed >= 50_000)
        #expect(ChromeOnDeviceAI(home: h.root).isDisabled)
        let og = try localState()["optimization_guide"] as! [String: Any]
        #expect(og["keep"] as? Int == 2)
        #expect((try localState()["browser"] as! [String: Any])["x"] as? Int == 1)
        #expect(!FileSystem.lexists(h.url("\(chrome)/OptGuideOnDeviceModel")))
        #expect(FileSystem.lexists(h.url(".Trash/OptGuideOnDeviceModel")))
        #expect(try FileManager.default.contentsOfDirectory(atPath: h.url("backups").path).count == 1)
        #expect(quitter.relaunched == ["com.google.Chrome"])
    }

    @Test func doesNotReopenChromeThatWasClosed() async throws {
        let quitter = FakeQuitter(running: false)
        _ = await toggle(quitter).disableAndRemove()
        #expect(quitter.relaunched.isEmpty)
    }

    /// 已经关掉了：只删模型，不退出 Chrome、不改设置。
    @Test func onlyDeletesModelWhenAlreadyOff() async throws {
        try Data(#"{"optimization_guide":{"on_device_foundational_model_user_settings":false}}"#.utf8)
            .write(to: h.url("\(chrome)/Local State"))
        let before = try Data(contentsOf: h.url("\(chrome)/Local State"))
        let quitter = FakeQuitter(running: true)
        let result = await toggle(quitter).disableAndRemove()
        guard case .done = result else { Issue.record("\(result)"); return }
        #expect(quitter.running)
        #expect(quitter.relaunched.isEmpty)
        #expect(try Data(contentsOf: h.url("\(chrome)/Local State")) == before)
        #expect(!FileSystem.lexists(h.url("\(chrome)/OptGuideOnDeviceModel")))
    }

    @Test func changesNothingWhenChromeWontQuit() async throws {
        let quitter = FakeQuitter(running: true, quits: false)
        let result = await toggle(quitter).disableAndRemove()
        guard case .chromeStillRunning = result else { Issue.record("\(result)"); return }
        #expect(!ChromeOnDeviceAI(home: h.root).isDisabled)
        #expect(FileSystem.lexists(h.url("\(chrome)/OptGuideOnDeviceModel/weights.bin")))
    }
}

@Suite struct AppleIntelligenceTests {
    private func status(_ plist: [String: Any]?) throws -> Bool? {
        let h = try TempHome()
        if let plist {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            try h.dir("Library/Preferences")
            try data.write(to: h.url("Library/Preferences/com.apple.CloudSubscriptionFeatures.optIn.plist"))
        }
        return AppleIntelligence.isEnabled(home: h.root)
    }

    @Test func readsOptInFlag() throws {
        #expect(try status(["16513302774": 0, "auto_opt_in": 1]) == false)
        #expect(try status(["16513302774": 1]) == true)
        #expect(try status(nil) == nil)
    }
}

@Suite struct SimulatorRuntimeTests {
    @Test func listsRuntimesAndDeletesWithSimctl() async throws {
        let json = """
        {"783B":{"identifier":"783B","version":"27.0","platformIdentifier":"com.apple.platform.iphonesimulator",
                 "sizeBytes":8067000161,"lastUsedAt":"2026-12-14T05:25:42Z","deletable":true,"state":"Ready"}}
        """
        let runner = FakeCommandRunner()
        runner.responses[["simctl", "runtime", "list", "-j"]] = CommandOutput(status: 0, stdout: Data(json.utf8), stderr: Data())
        let runtimes = await SimulatorRuntimes.list(runner: runner)
        let r = try #require(runtimes.first)
        #expect(r.name == "iOS 27.0")
        #expect(r.bytes == 8_067_000_161)
        #expect(r.lastUsed == ISO8601DateFormatter().date(from: "2026-12-14T05:25:42Z"))
        #expect(r.deleteItem.action == .run(ShellCommand(executable: "/usr/bin/xcrun",
                                                        arguments: ["simctl", "runtime", "delete", "783B"])))
        #expect(!r.deleteItem.isReversible)
    }
}

@Suite struct SystemDataScannerTests {
    @Test func measuresPartsWithFriendlyNames() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Claude/vm_bundles/x", bytes: 300_000)
        try h.file("Library/Application Support/LarkShell/aha/x", bytes: 200_000)
        try h.file("assets/com_apple_MobileAsset_UAF_Siri_Understanding/x", bytes: 100_000)
        try h.file("assets/com_apple_MobileAsset_Font8/x", bytes: 30_000)
        try h.file("assets/com_apple_MobileAsset_MacSoftwareUpdate/x", bytes: 50_000)
        try h.file("assets/com_apple_MobileAsset_iOSSimulatorRuntime/x", bytes: 70_000)
        try h.file("vm/sleepimage", bytes: 40_000)
        let scanner = SystemDataScanner(home: h.root, installedApps: [], assetsDir: h.url("assets"), vmDir: h.url("vm"),
                                        tempDirs: [])
        let parts = Dictionary(uniqueKeysWithValues: await scanner.measure().map { ($0.id, $0) })
        let appData = try #require(parts["appData"])
        #expect((appData.bytes ?? 0) >= 500_000)
        #expect(appData.top.map(\.name) == ["Claude", "飞书"])
        // Apple 智能 / Siri 的模型单独算，字体、词典等其他系统资源另算
        #expect((parts["appleAI"]?.bytes ?? 0) >= 100_000)
        #expect((parts["appleAI"]?.bytes ?? 0) < 130_000)
        #expect(parts["appleAI"]?.verdict == .locked)
        #expect((parts["appleAssets"]?.bytes ?? 0) >= 30_000)
        #expect((parts["appleAssets"]?.bytes ?? 0) < 60_000)
        #expect((parts["macUpdate"]?.bytes ?? 0) >= 50_000)
        #expect((parts["vm"]?.bytes ?? 0) >= 40_000)
    }

    /// 上面（和一键瘦身里）列出来能清的，不能在下面又算成"有用的数据"：已卸载应用的残留整个拿掉，
    /// 应用文件夹里能清的部分（飞书更新包）从它的大小里减掉。
    @Test func removableThingsListedElsewhereAreNotUsefulData() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Claude/x", bytes: 300_000)
        try h.file("Library/Application Support/Arc/x", bytes: 200_000)
        try h.file("Library/Application Support/LarkShell/data/x", bytes: 100_000)
        try h.file("Library/Application Support/LarkShell/update/update.noindex/x", bytes: 150_000)
        try h.file("Library/Containers/com.tencent.xinWeChat/Data/x", bytes: 250_000)
        try h.file("Library/Containers/com.example.Kept/Data/x", bytes: 50_000)
        let scanner = SystemDataScanner(home: h.root, installedApps: [], assetsDir: h.url("none"), vmDir: h.url("none"),
                                        tempDirs: [])
        let measured = await scanner.measure()
        let before = try #require(measured.first { $0.id == "appData" })
        #expect((before.bytes ?? 0) >= 750_000)

        let listed = [h.url("Library/Application Support/Arc"),
                      h.url("Library/Application Support/LarkShell/update/update.noindex"),
                      h.url("Library/Containers/com.tencent.xinWeChat"),
                      // 同一个东西在两处都列了（一键瘦身和这一页），只减一次
                      h.url("Library/Application Support/LarkShell/update/update.noindex/x")]
        let parts = Dictionary(uniqueKeysWithValues: scanner.excluding(listed, from: measured).map { ($0.id, $0) })
        let appData = try #require(parts["appData"])
        #expect(appData.top.map(\.name) == ["Claude", "飞书"])
        let lark = try #require(appData.top.first { $0.name == "飞书" })
        #expect(lark.bytes >= 100_000 && lark.bytes < 150_000)
        #expect((appData.bytes ?? 0) >= 400_000 && (appData.bytes ?? 0) < 500_000)
        let containers = try #require(parts["containers"])
        #expect(containers.top.map(\.name) == ["com.example.Kept"])
        #expect((containers.bytes ?? 0) < 100_000)
    }

    /// GUI QA：Chrome 端侧 AI 开着时，"应用数据 · Chrome 等 Google 应用"把上面单独一行的模型又算了一遍；
    /// Discord 卸载后，discord/Cache 在"应用内缓存"和"已卸载应用留下的数据"两行里都算。每份东西只算在一处；
    /// 清掉以后剩下的 0 KB 的残留不列。
    @Test func everythingListedAboveIsCountedOnce() async throws {
        let h = try TempHome()
        try h.file("Library/Application Support/Google/Chrome/OptGuideOnDeviceModel/weights.bin", bytes: 400_000)
        try h.file("Library/Application Support/Google/Chrome/Default/Preferences", bytes: 30_000)
        try h.file("Library/Application Support/discord/Cache/Cache_Data/x", bytes: 300_000)
        try h.file("Library/Application Support/discord/settings.json", bytes: 10_000)
        try h.file("Library/Application Support/obsidian/Cache/x", bytes: 200_000)
        try h.dir("Library/Containers/com.example.Gone/Data")  // 清过了，只剩空文件夹
        let obsidian = InstalledApp(url: h.url("Applications/Obsidian.app"), bundleID: "md.obsidian", name: "Obsidian")
        let env = testEnvironment(h, apps: [obsidian], fda: true, now: Date().addingTimeInterval(30 * 86_400))
        let caches = try await AppDataCachesProvider(minimumBytes: 0).items(in: env).items
        let orphans = try await UninstalledLeftoversProvider(minimumBytes: 0, isRegistered: { _ in false },
                                                             commandExists: { _, _ in false }).items(in: env).items
        let above = SystemDataRemovables(appCaches: caches, leftovers: orphans, chromeModel: ChromeOnDeviceAI(home: h.root).modelDir)

        let discordCache = h.url("Library/Application Support/discord/Cache")
        #expect(above.leftovers.flatMap(\.item.paths).contains { isInside(discordCache, $0) })
        #expect(!above.appCaches.flatMap(\.item.paths).contains { isInside(discordCache, $0) }, "\(above.appCaches.map(\.item.ruleID))")
        #expect(above.appCaches.map(\.item.ruleID) == ["appcache.obsidian"])
        #expect(above.leftovers.allSatisfy { $0.bytes > 0 }, "\(above.leftovers.map { ($0.item.ruleID, $0.bytes) })")

        let scanner = SystemDataScanner(home: h.root, installedApps: [obsidian], assetsDir: h.url("none"), vmDir: h.url("none"),
                                        tempDirs: [])
        let parts = scanner.excluding(above.paths(plus: []), from: await scanner.measure())
        let appData = try #require(parts.first { $0.id == "appData" })
        let google = try #require(appData.top.first { $0.name == "Chrome 等 Google 应用" })
        #expect(google.bytes < 100_000, "the Chrome model is listed above: \(google.bytes)")
        #expect(!appData.top.contains { $0.name == "Discord" || $0.name == "Obsidian" }, "\(appData.top)")
    }

    @Test func namesIPhoneBackups() {
        let scanner = SystemDataScanner(home: URL(filePath: "/nonexistent"), installedApps: [])
        #expect(scanner.friendly("MobileSync") == "iPhone、iPad 本地备份")
    }

    /// 几 KB 的部分（没装的系统更新留下的空文件夹）不显示；没权限读的照样显示，告诉用户要授权。
    @Test func hidesPartsThatAreEffectivelyEmpty() throws {
        let parts = [("macUpdate", Int64(8_192)), ("vm", 2_000_000), ("temp", 900_000), ("devTools", 5_000_000)]
            .compactMap { SystemDataScanner.part(id: $0.0, bytes: $0.1, top: []) }
            + [try #require(SystemDataScanner.part(id: "containers", bytes: nil, top: []))]
        #expect(SystemDataScanner.shown(parts).map(\.id) == ["devTools", "vm", "containers"])
    }

    @Test func readsPrebootUsageFromDiskutil() async throws {
        let h = try TempHome()
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CapacityInUse": 18_783_850_496], format: .xml, options: 0)
        let runner = FakeCommandRunner()
        runner.responses[["info", "-plist", "/System/Volumes/Preboot"]] = CommandOutput(status: 0, stdout: plist, stderr: Data())
        let scanner = SystemDataScanner(home: h.root, installedApps: [], assetsDir: h.url("none"), vmDir: h.url("none"),
                                        tempDirs: [], runner: runner)
        let part = try #require(await scanner.measure().first { $0.id == "preboot" })
        #expect(part.bytes == 18_783_850_496)
        #expect(part.verdict == .locked)
    }

    /// 打开页面时先显示上次量的结果，不用干等。
    @Test func lastMeasurementCanBeShownRightAway() throws {
        let h = try TempHome()
        let store = SystemDataHistory(fileURL: h.url("history.json"))
        #expect(store.latest() == nil)
        try store.record(["appData": 10, "vm": 5], titles: [:], now: Date(timeIntervalSince1970: 1_000_000))
        #expect(store.latest() == ["appData": 10, "vm": 5])
        let vm = try #require(SystemDataScanner.part(id: "vm", bytes: 5, top: []))
        #expect(vm.verdict == .locked)
        #expect(vm.bytes == 5)
        #expect(SystemDataScanner.part(id: "nope", bytes: 5, top: []) == nil)
    }

    @Test func historyReportsWhatGrew() throws {
        let h = try TempHome()
        let store = SystemDataHistory(fileURL: h.url("history.json"))
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        #expect(try store.record(["appData": 10, "vm": 5], titles: [:], now: t0) == nil)
        let change = try #require(try store.record(["appData": 30, "vm": 4], titles: ["appData": "应用数据", "vm": "虚拟内存"],
                                                  now: t0 + 2 * 86_400))
        #expect(change.since == t0)
        #expect(change.total == 19)
        #expect(change.growers.first?.title == "应用数据")
        #expect(change.growers.first?.bytes == 20)
    }
}

/// 系统数据页上方"应用内缓存""已卸载应用留下的数据"两行，和一键瘦身走同一条 Scanner 流程。
@Suite struct SystemDataRemovablesScanTests {
    /// provider 给出的受保护路径（钥匙串、文稿里的东西）不列；有读不到的子文件夹就只列读得到的部分。
    @Test func protectedPathsFromProvidersAreNotListed() async throws {
        let h = try TempHome()
        try h.file("Library/Keychains/login.keychain-db", bytes: 50_000)
        try h.file("Documents/notes/x", bytes: 50_000)
        try h.file("Library/Application Support/Slack/Cache/ok", bytes: 50_000)
        try h.file("Library/Application Support/Slack/Cache/locked/x", bytes: 100)
        try h.chmod("Library/Application Support/Slack/Cache/locked", 0o000)
        defer { try? h.chmod("Library/Application Support/Slack/Cache/locked", 0o755) }
        let caches = FakeProvider(id: SystemDataRemovables.appCachesProviderID, output: ProviderOutput(items: [
            item("appcache.slack", [h.url("Library/Application Support/Slack/Cache"), h.url("Library/Keychains")]),
        ], softPaths: []))
        let leftovers = FakeProvider(id: SystemDataRemovables.leftoversProviderID, output: ProviderOutput(items: [
            item("leftover.notes", [h.url("Documents/notes")]),
        ], softPaths: []))
        let unrelated = FakeProvider(id: "other", output: ProviderOutput(items: [
            item("other", [h.url("Library/Application Support/Slack")]),
        ], softPaths: []))
        let scanner = Scanner(providers: [unrelated, caches, leftovers])
        let found = await SystemDataRemovables.scan(scanner, env: testEnvironment(h), policy: testPolicy(h),
                                                    chromeModel: h.url("none"))
        #expect(paths(found.appCaches.flatMap(\.item.paths)) == [h.url("Library/Application Support/Slack/Cache/ok").path])
        #expect(found.leftovers.isEmpty)
    }

    /// 测试家目录里用的是它自己的 provider 配置（"装没装"只看这个家目录，不问 LaunchServices）。
    @Test func usesTheScannersOwnProviders() throws {
        let h = try TempHome()
        let ids = Scanner.fixture(home: h.root).only([SystemDataRemovables.appCachesProviderID,
                                                      SystemDataRemovables.leftoversProviderID]).providerIDs
        #expect(ids == ["appDataCaches", "uninstalledLeftovers"])
    }

    /// 同一个文件夹在一个列表里写成 /var/…、在另一个里写成 /private/var/…：只算一次。
    @Test func cacheInsideLeftoverSpelledDifferentlyIsCountedOnce() throws {
        let h = try TempHome()
        try h.file("Library/Application Support/discord/Cache/data", bytes: 50_000)
        try h.file("Library/Application Support/discord/settings.json", bytes: 50_000)
        let root = h.url("Library/Application Support/discord")
        let other = URL(filePath: root.path.hasPrefix("/private/") ? String(root.path.dropFirst(8)) : "/private" + root.path)
        let caches = [item("appcache.discord", [other.appending(path: "Cache")])]
        let leftovers = [item("leftover.discord", [root])]
        let r = SystemDataRemovables(appCaches: caches, leftovers: leftovers, chromeModel: h.url("nope"))
        #expect(r.appCaches.isEmpty)
        #expect(r.leftovers.count == 1)
    }

    /// 测试家目录里系统数据页的残留按测试家目录自己的应用算：装在 <测试家目录>/Applications 里的应用的数据不是残留；
    /// 这台 Mac 上装着、测试家目录里没装的 bundle ID 在那里就是残留。
    @Test func fixtureRemovablesUseTheFixturesOwnApps() async throws {
        let h = try TempHome()
        let old = Date() - 90 * 86_400
        func plist(_ entries: [String: String]) -> Data {
            let body = entries.map { "<key>\($0.key)</key><string>\($0.value)</string>" }.joined()
            return Data(#"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>\#(body)</dict></plist>"#.utf8)
        }
        try h.dir("Library/Safari")   // 测试家目录里的完全磁盘访问探针
        try plist(["CFBundleIdentifier": "com.qakept.app", "CFBundleName": "Kept"])
            .write(to: try h.file("Applications/Kept.app/Contents/Info.plist", bytes: 0))
        try h.file("Library/Containers/com.qakept.app/Data/blob", bytes: 6_000_000, modified: old)
        try h.file("Library/Containers/com.qagone.app/Data/blob", bytes: 6_000_000, modified: old)
        // 这台 Mac 上真装着的第三方应用（只读地看一眼 /Applications）；没在运行、也没有同一家的应用在运行
        // （运行着的应用在哪儿都算装着）
        let running = WorkspaceRunningApps().runningBundleIDs().compactMap { UninstalledLeftoversProvider.components($0.lowercased(), 2) }
        // 只在开发用的 Mac 上看：GitHub 的构建机上装的是一堆浏览器、Xcode，在跑的也不一样，选出来的应用可能本来就不算残留
        // （和测试家目录漏不漏没关系）。测试家目录不看系统的那几处在 Scanner.fixture 里都换成了假的
        let onBuildServer = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil
        let realApp = onBuildServer ? nil : InstalledApps.scan(dirs: [URL(filePath: "/Applications")]).first {
            !$0.isApple && $0.bundleID.split(separator: ".").count >= 3
                && !running.contains(UninstalledLeftoversProvider.components($0.bundleID.lowercased(), 2) ?? "")
        }
        if let realApp { try h.file("Library/Containers/\(realApp.bundleID)/Data/blob", bytes: 6_000_000, modified: old) }
        for p in try FileManager.default.subpathsOfDirectory(atPath: h.url("Library").path) {
            try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: h.url("Library/" + p).path)
        }
        let env = try AppEnvironment.make(processEnvironment: ["DEEPCLEAN_HOME": h.root.path], migrate: { _ in })
        #expect(env.isFixture)
        let scanEnv = env.refreshedScanEnvironment()
        #expect(scanEnv.installedApps.map(\.bundleID) == ["com.qakept.app"])
        let found = await SystemDataRemovables.scan(env.scanner, env: scanEnv, policy: env.policy, chromeModel: h.url("none"))
        let leftoverPaths = found.leftovers.flatMap(\.item.paths).map(\.path)
        #expect(!leftoverPaths.contains { $0.contains("com.qakept.app") }, "\(leftoverPaths)")
        #expect(leftoverPaths.contains { $0.contains("com.qagone.app") }, "\(leftoverPaths)")
        if let realApp {
            #expect(leftoverPaths.contains { $0.contains(realApp.bundleID) }, "real Mac's apps leak into fixture: \(leftoverPaths)")
        }
    }
}
