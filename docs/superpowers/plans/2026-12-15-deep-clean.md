# Deep Clean 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal：** 做一个个人用的原生 macOS 磁盘清理应用 Deep Clean。它按规则扫描能清理的项目，默认移到废纸篓并能在应用里恢复，另外有大文件、空间透视、应用卸载这几个模块。

**Architecture：** 一个 SwiftPM 包，分三个 target：
- `DeepCleanCore`：库，放所有规则、扫描、保护、清理、废纸篓、日志的逻辑，不依赖 SwiftUI，全部有单元测试
- `DeepClean`：SwiftUI 应用，只负责界面和调用 Core
- `dcscan`：命令行工具，在真机上做只读扫描验收

所有删除都必须经过 `Cleaner` 或 `TrashManager`，而且每一次都要先过 `ProtectionPolicy` 检查。

**Tech Stack：** Swift 6.4（language mode 6）、SwiftUI、Swift Charts、Swift Testing、SwiftPM，不用第三方依赖。

**Spec：** `docs/superpowers/specs/2026-12-15-macos-deep-clean-design.md`（下文简称"设计"，§ 后面是节号）

## Global Constraints

- 平台：`platforms: [.macOS(.v26)]`，`// swift-tools-version: 6.2`，只支持 arm64。2026-12-15 已在这台机器上验证过这套配置能编译、能跑测试。
- 应用名 `Deep Clean`，可执行文件 `DeepClean`，bundle ID `local.deepclean.app`，安装位置 `/Applications/Deep Clean.app`。
- 界面只用中文。设计里写明的文案按原文照抄（比如"安全""需判断""无法恢复""ⓘ 移到废纸篓后，要清空废纸篓才会真正释放空间"）。
- 大小一律用实际分配的大小（`.totalFileAllocatedSizeKey`），不跟随符号链接，显示时用 `ByteCountFormatter`（`.file` 风格，十进制）。
- 只有 `Cleaner`、`Evictor`、`TrashManager` 这三个类型可以调用 `trashItem`、`removeItem`、`moveItem`、`evictUbiquitousItem`，或者执行删除命令。
- 判断应用是否在运行时，bundle ID 比较**不区分大小写**。
- 默认勾选的条件：`safety == .safe`，并且没有任何关联应用在运行。
- 日志文件：`~/Library/Application Support/Deep Clean/history.jsonl`。
- 系统设置链接：FDA 用 `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`；App 管理用 `x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles`。
- **测试绝不碰真实的家目录、真实的废纸篓和真实的应用**：一律用 `TempHome`、`DirectoryTrasher` 和各种 fake，测试里禁止用 `SystemTrasher`。
- **真机上只做只读扫描**（这是用户 2026-12-15 定的规矩）：可以跑 `dcscan`，可以打开应用点"开始智能扫描"。不准在真实数据上点"移到废纸篓"、"清空"或"恢复"，不准退出用户正在用的应用，不准改动真实的废纸篓。界面上的清理流程一律在 `DEEPCLEAN_HOME` 指向的假家目录里测（见 Task 9）。
- 计划里写"截图确认"的地方，用 computer-use 工具截图；没有这个工具时，就请用户看一眼并描述看到了什么。
- Claude 桌面应用（`com.anthropic.claudefordesktop`）在开发期间一直开着，所以"Claude 虚拟机镜像"这一项会一直显示"需退出"。这是正常的。

## Review Focus

1. **扫描之后、清理之前，用户又打开了关联应用**（比如重新打开了 Chrome）：清理时要重新检查，跳过这一项，原因是"需先退出 Chrome"，一个文件都不能动。测试见 Task 7 的 `skipsItemWhenOwnerStartedAfterScan`。
2. **扫描之后、清理之前，路径没了或者变了**（缓存被应用自己删掉或重建了）：不算失败，其他路径照常清，回收大小按清理那一刻重新测量。测试见 Task 7 的 `vanishedPathIsNotAFailure`。
3. **恢复时原位置已经有同名文件夹**（Chrome 又生成了一个新的 `Cache`）：拒绝覆盖，报告冲突，废纸篓里的那份原样保留。测试见 Task 8 的 `restoreRefusesWhenOriginalRecreated`。
4. **测量大小时遇到读不了的子文件夹**（没有 FDA 时读 Containers）：能读的部分照样算，读不了的记为"无权限，已跳过"，扫描不中断。测试见 Task 1 的 `reportsUnreadableSubfolder` 和 Task 3 的 `unreadablePathIsReportedSkipped`。
5. **符号链接指向保护区域或很大的目录**：测量时不跟随，清理时只把链接本身移到废纸篓，目标文件不动。测试见 Task 1 的 `doesNotFollowSymlinks` 和 Task 7 的 `trashesSymlinkNotTarget`。

---

## 文件结构

```
Package.swift
.gitignore                                  .build/  build/
Sources/DeepCleanCore/
  Model/CleanItem.swift                     CleanCategory, Safety, ShellCommand, ItemAction, CleanItem
  FileSystem/PathPattern.swift              ~ 和 * 的路径展开
  FileSystem/DiskUsage.swift                分配大小、读不了的路径
  Safety/ProtectionPolicy.swift             两级保护、允许的根目录、DeleteOrigin
  Environment/ScanEnvironment.swift         ScanEnvironment, InstalledApp, RunningAppsProviding
  Environment/InstalledApps.swift           扫描 .app、Spotlight 最后使用时间
  Environment/Permissions.swift             FDA 探测、系统设置链接
  Environment/VolumeInfo.swift              磁盘容量
  Environment/AppEnvironment.swift          live / DEEPCLEAN_HOME 两种装配
  Rules/StaticRules.swift                   StaticRule, StaticRuleProvider, BuiltInRules
  Rules/JetBrainsProvider.swift
  Rules/LibraryCachesProvider.swift         ~/Library/Caches、Containers 缓存、~/.cache
  Rules/SimulatorProvider.swift
  Rules/DeviceSupportProvider.swift
  Rules/DownloadsInstallersProvider.swift
  Scan/Scanner.swift                        ItemProvider, Scanner, ScanResult
  Clean/CommandRunner.swift                 CommandRunning, ProcessCommandRunner
  Clean/Trasher.swift                       Trasher, SystemTrasher, DirectoryTrasher
  Clean/HistoryStore.swift                  HistoryRecord, HistoryStore
  Clean/Cleaner.swift                       Cleaner, CleanReport
  Clean/TrashManager.swift
  Files/LargeFileScanner.swift              LargeFile, LargeFileCriteria, UbiquityInspecting, Evictor
  Files/SpaceLens.swift
  Uninstall/LeftoverFinder.swift
Sources/DeepClean/                          SwiftUI 应用
  DeepCleanApp.swift  AppModel.swift
  Views/OverviewView.swift  ScanResultsView.swift  CleanItemRow.swift
  Views/TrashView.swift  HistoryView.swift  LargeFilesView.swift
  Views/SpaceLensView.swift  UninstallView.swift  ManualDeleteConfirm.swift
Sources/dcscan/main.swift
Tests/DeepCleanCoreTests/
  Support/TempHome.swift  Support/Fakes.swift
  <每个 Core 单元一个 *Tests.swift>
scripts/build-app.sh  scripts/Info.plist  scripts/make-fixture-home.sh  scripts/create-signing-cert.sh
```

---

### Task 1：项目骨架、数据模型、路径展开和大小计算

**Files：**
- Create: `Package.swift`、`.gitignore`、`Sources/DeepCleanCore/Model/CleanItem.swift`、`Sources/DeepCleanCore/FileSystem/PathPattern.swift`、`Sources/DeepCleanCore/FileSystem/DiskUsage.swift`
- Create: `Sources/DeepClean/DeepCleanApp.swift`（先只放一个空窗口，让 target 能编译）、`Sources/dcscan/main.swift`（先只打印 `TODO`）
- Test: `Tests/DeepCleanCoreTests/Support/TempHome.swift`、`PathPatternTests.swift`、`DiskUsageTests.swift`

**Interfaces：**
- Produces：
```swift
public enum CleanCategory: String, Codable, CaseIterable, Sendable { case browser, developer, apps, systemCache, logs
  public var displayName: String }            // 浏览器 / 开发者 / 应用 / 系统缓存 / 日志
public enum Safety: String, Codable, Sendable { case safe, review
  public var displayName: String }            // 安全 / 需判断
public struct ShellCommand: Codable, Hashable, Sendable { public var executable: String; public var arguments: [String] }
public enum ItemAction: Hashable, Sendable { case trash; case run(ShellCommand) }
public struct CleanItem: Identifiable, Hashable, Sendable {
  public var id: String                       // "\(ruleID)|\(paths.first?.path ?? "")"
  public var ruleID: String; public var title: String
  public var category: CleanCategory; public var safety: Safety
  public var action: ItemAction
  public var paths: [URL]                     // .trash：要移到废纸篓的路径；.run：只用来测量大小
  public var bytes: Int64                     // 由 Scanner 填写
  public var ownerBundleIDs: [String]
  public var consequence: String              // "删了之后会怎样"
  public var isReversible: Bool               // action == .trash
  public func isDefaultSelected(running: Set<String>) -> Bool
}
public enum PathPattern { public static func expand(_ pattern: String, home: URL) -> [URL] }
public struct SizeResult: Equatable, Sendable { public var bytes: Int64; public var unreadable: [URL] }
public enum DiskUsage { public static func allocatedSize(of url: URL) -> SizeResult }
// Tests/Support
final class TempHome { let root: URL   // 已 resolvingSymlinksInPath，避免 /var 和 /private/var 不一致
  init() throws; deinit                   // deinit 时先恢复权限再删除 root
  @discardableResult func file(_ rel: String, bytes: Int = 4096, modified: Date? = nil) throws -> URL   // 写随机字节，自动建上级目录
  @discardableResult func dir(_ rel: String) throws -> URL
  @discardableResult func symlink(_ rel: String, to target: URL) throws -> URL
  func url(_ rel: String) -> URL }
```

- [ ] **Step 1：`git init`，写 `.gitignore`，写三个 target 和一个 testTarget 的 `Package.swift`**（`DeepClean` 是 executableTarget，依赖 Core；`dcscan` 同样；testTarget `DeepCleanCoreTests` 依赖 Core），再把设计文档和本计划提交为第一个 commit。
- [ ] **Step 2：写失败的测试**
```swift
// PathPatternTests
@Test func expandsTildeAndLiteral()       // "~/Library/Logs" → [home/Library/Logs]；路径不存在时返回 []
@Test func starMatchesEachChildSorted()   // Chrome/Default/Cache、Chrome/Profile 1/Cache → "~/…/Chrome/*/Cache" 按路径排序返回 2 个
@Test func starSkipsHiddenNames()         // "~/.cache/*" 不会匹配 "~/.cache/.DS_Store"（用 fnmatch + FNM_PERIOD）
@Test func starDoesNotDescendIntoSymlinkedDirs()   // Chrome/Link -> 外部目录，"Chrome/*/Cache" 不返回 Link/Cache
// DiskUsageTests
@Test func allocatedSizeCountsBlocksNotLength()    // 在 100_000_000 偏移处写 1 字节的稀疏文件 → bytes < 1_000_000
@Test func sumsNestedFiles()                       // 3 个 10_000 字节的文件 → 30_000 ≤ bytes < 60_000
@Test func doesNotFollowSymlinks()                 // 目录里有一个指向 2MB 文件的链接 → bytes < 65_536
@Test func reportsUnreadableSubfolder()            // chmod 000 的子目录 → unreadable == [它]，旁边可读的文件照样算进去
@Test func missingPathIsZero()                     // bytes == 0，unreadable 为空
@Test func defaultSelectionRule()                  // safe 且没有关联应用在运行 → true；"COM.GOOGLE.CHROME" 在运行 → false；review → false
```
- [ ] **Step 2b：运行** `swift test`，Expected：编译失败（类型还不存在）
- [ ] **Step 3：实现。** `PathPattern` 按路径分段逐级展开：不含 `*` 的段用 `lstat` 检查是否存在；含 `*` 的段列出目录、用 `fnmatch(FNM_PERIOD)` 过滤、跳过符号链接。`DiskUsage` 用 `FileManager.enumerator(at:includingPropertiesForKeys:[.totalFileAllocatedSizeKey,.isSymbolicLinkKey], options: [], errorHandler:)`，errorHandler 把出错的 URL 记进 unreadable 并返回 `true`；如果是单个文件，直接取它自己的分配大小。
- [ ] **Step 4：运行** `swift test`，Expected：全部 PASS；`swift build` 能编出三个 target。
- [ ] **Step 5：Commit** `git add -A && git commit -m "skeleton, model, path patterns, disk usage"`

---

### Task 2：保护策略（两级）

**Files：** Create `Sources/DeepCleanCore/Safety/ProtectionPolicy.swift`；Test `ProtectionPolicyTests.swift`

**Interfaces：**
- Produces：
```swift
public enum Protection: Int, Comparable, Sendable { case none, soft, hard }
public enum DeleteOrigin: Sendable { case rule, manual, uninstall }
public struct ProtectionPolicy: Sendable {
  public init(home: URL, applicationsDirs: [URL], extraSoftPaths: [URL] = [])
  public func protection(of url: URL) -> Protection        // 先 standardizedFileURL，不解析符号链接
  public func isWithinAllowedRoots(_ url: URL) -> Bool      // 在家目录或某个 applicationsDir 下面（不能是根目录本身）
  public func permits(_ url: URL, origin: DeleteOrigin) -> Bool   // 在允许的根目录下 && 不是 hard && (不是 soft || origin != .rule)
  public func adding(softPaths: [URL]) -> ProtectionPolicy
}
```
固定名单（来自设计 §9，第二条的扩展是本计划加的）：
- **hard，整棵子树**：`~/Library/Keychains`、`~/Library/Mail`、`~/Library/Messages`、`~/Library/Mobile Documents`、`~/Pictures/*.photoslibrary`
- **hard，只保护文件夹本身**：家目录；`~/Library` 和它的**每一个直接子文件夹**（比如 `~/Library/Caches` 本身，这一条是计划补充的，防止整个系统文件夹被删）；`~/Documents`、`~/Desktop`、`~/Downloads`、`~/Pictures`、`~/Movies`、`~/Music`、`~/Public`、`~/Applications`、`~/.Trash`；以及每一个 applicationsDir 本身
- **soft，整棵子树**：`~/Library/Application Support/Google/Chrome/*/` 下面名字是 `History`、`Cookies`、`Login Data`、`Local Storage`、`IndexedDB`、`Extensions`、`Bookmarks`、`Preferences` 的项（以及它们的 `-journal` 文件）；`~/Library/Application Support/LarkShell/sdk_storage`、`~/Library/Application Support/LarkShell/aha`；`~/Documents`、`~/Desktop`、`~/Pictures`、`~/Projects` 里的内容；`extraSoftPaths`

- [ ] **Step 1：写失败的测试**
```swift
@Test func hardSubtreesRefuseEvenManual()   // Keychains/login.keychain-db → .hard；permits(.manual) == false，permits(.uninstall) == false
@Test func topLevelFolderItselfHardContentsNot()  // ~/Documents → .hard，~/Documents/a.txt → .soft；~/Library/Caches → .hard，~/Library/Caches/com.x → .none
@Test func photosLibraryIsHard()            // ~/Pictures/Photos Library.photoslibrary/database/x → .hard
@Test func chromeUserDataSoftCacheNot()     // …/Chrome/Profile 1/Cookies → .soft；…/Chrome/Default/History-journal → .soft；…/Chrome/Default/Cache → .none
@Test func softBlocksRuleAllowsManualUninstall()
@Test func outsideAllowedRootsRefused()     // /System/Library/x 在任何 origin 下都 false；<tmp>/Applications/Foo.app 在 .uninstall 下 true；<tmp>/Applications 本身 false
@Test func extraSoftPathsApply()
@Test func dotDotIsNormalized()             // home/Library/Caches/../Keychains/x → .hard
```
- [ ] **Step 2：运行** `swift test --filter ProtectionPolicyTests`，Expected：FAIL
- [ ] **Step 3：实现。** 比较路径时按 `pathComponents` 逐段比，名单里的 `*` 同样用 fnmatch 匹配单个段。
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：Commit** `"two-tier protection policy"`

---

### Task 3：扫描器和静态规则

**Files：** Create `Environment/ScanEnvironment.swift`、`Clean/CommandRunner.swift`、`Rules/StaticRules.swift`、`Scan/Scanner.swift`；Test `Support/Fakes.swift`、`StaticRulesTests.swift`、`ScannerTests.swift`

**Interfaces：**
- Consumes：Task 1、2 的全部类型
- Produces：
```swift
public struct InstalledApp: Hashable, Sendable { public var url: URL; public var bundleID: String; public var name: String
  public var isApple: Bool }                                   // bundleID 以 "com.apple." 开头
public protocol RunningAppsProviding: Sendable { func runningBundleIDs() -> Set<String> }
public struct CommandOutput: Sendable { public var status: Int32; public var stdout: Data; public var stderr: Data }
public protocol CommandRunning: Sendable { func run(_ c: ShellCommand) async throws -> CommandOutput }
public struct ProcessCommandRunner: CommandRunning { public init() }
public struct ScanEnvironment: Sendable {
  public var home: URL; public var applicationsDirs: [URL]; public var installedApps: [InstalledApp]
  public var hasFullDiskAccess: Bool; public var commandRunner: any CommandRunning; public var now: Date
}
public struct ProviderOutput: Sendable { public var items: [CleanItem]; public var softPaths: [URL] }
public protocol ItemProvider: Sendable { var id: String { get }; func items(in env: ScanEnvironment) async throws -> ProviderOutput }
public struct StaticRule: Sendable { public enum Target: Sendable { case matched, contents }
  public var id: String; public var title: String; public var category: CleanCategory; public var safety: Safety
  public var patterns: [String]; public var target: Target; public var ownerBundleIDs: [String]; public var consequence: String }
public struct StaticRuleProvider: ItemProvider { public init(rules: [StaticRule]) }  // 每条规则最多产出一个 CleanItem，paths = 所有匹配到的路径
public enum BuiltInRules { public static let all: [StaticRule] }
public struct SkippedPath: Hashable, Sendable { public var url: URL; public var reason: String }   // "无权限，已跳过" 或 "扫描失败：…"
public struct ScanProgress: Sendable { public var finished: Int; public var total: Int }
public struct ScanResult: Sendable { public var items: [CleanItem]; public var skipped: [SkippedPath]; public var softPaths: [URL]; public var duration: Duration }
public struct Scanner: Sendable {
  public init(providers: [any ItemProvider])                   // 数组顺序就是优先级
  public func scan(env: ScanEnvironment, basePolicy: ProtectionPolicy,
                   progress: @Sendable (ScanProgress) -> Void = { _ in }) async -> ScanResult
}
// Tests/Support/Fakes.swift：FakeProvider, FakeRunningApps(Set<String>), FakeCommandRunner（按 arguments 返回预设输出，并记录所有调用）
```

`BuiltInRules.all`，值照抄设计 §9：

| id | title | 类别 | 安全等级 | patterns | target | 关联应用 | consequence |
|---|---|---|---|---|---|---|---|
| chrome.serviceWorker | Chrome · Service Worker 缓存 | browser | safe | `~/Library/Application Support/Google/Chrome/*/Service Worker/CacheStorage`、`…/*/Service Worker/ScriptCache` | matched | com.google.Chrome | 网站会重新下载离线数据 |
| chrome.cache | Chrome · 网页缓存 | browser | safe | `…/Chrome/*/Cache`、`…/Chrome/*/Code Cache`、`…/Chrome/*/GPUCache`、`~/Library/Caches/Google/Chrome/*/Cache`、`~/Library/Caches/Google/Chrome/*/Code Cache` | matched | com.google.Chrome | 网页会重新缓存，首次打开稍慢 |
| chrome.onDeviceModel | Chrome · 端侧 AI 模型 | browser | review | `…/Google/Chrome/OptGuideOnDeviceModel` | matched | com.google.Chrome | Chrome 会自动重新下载 |
| claude.vmBundles | Claude 虚拟机镜像 | apps | review | `~/Library/Application Support/Claude/vm_bundles` | matched | com.anthropic.claudefordesktop | 用到本地 agent 时会重新下载 |
| vscode.shipIt | VSCode 更新缓存 | apps | safe | `~/Library/Caches/com.microsoft.VSCode.ShipIt` | matched | com.microsoft.VSCode | 下次更新时会重新下载 |
| lark.updates | 飞书更新包 | apps | safe | `~/Library/Application Support/LarkShell/update/update.noindex`、`…/update/update_downloading` | matched | com.electron.lark | 飞书会在需要时重新下载更新 |
| xcode.derivedData | Xcode 编译缓存 | developer | safe | `~/Library/Developer/Xcode/DerivedData` | contents | com.apple.dt.Xcode | 下次编译会慢一些 |
| xcode.archives | Xcode 归档 | developer | review | `~/Library/Developer/Xcode/Archives` | contents | com.apple.dt.Xcode | 删除后无法再从这些归档导出或上传 |
| simulator.caches | 模拟器缓存 | developer | safe | `~/Library/Developer/CoreSimulator/Caches` | contents | com.apple.iphonesimulator | 会自动重建 |
| npm.cache | npm 缓存 | developer | safe | `~/.npm/_cacache` | matched | — | 按需重新下载 |
| pip.cache | pip 缓存 | developer | safe | `~/Library/Caches/pip` | matched | — | 按需重新下载 |
| uv.cache | uv 缓存 | developer | safe | `~/.cache/uv` | matched | — | 按需重新下载 |
| homebrew.cache | Homebrew 下载缓存 | developer | safe | `~/Library/Caches/Homebrew` | contents | — | 按需重新下载 |
| user.logs | 用户日志 | logs | safe | `~/Library/Logs/*` | matched | — | 只删日志，不影响应用 |

**`Scanner.scan` 的算法**（签名决定不了，这里写明）：
1. 用 TaskGroup 并发跑所有 provider，结果按 provider 在数组里的下标归位。某个 provider 抛错时，记一条 `SkippedPath(url: home, reason: "扫描失败：\(provider.id)")`，其他 provider 继续。
2. `policy = basePolicy.adding(softPaths: 所有输出的 softPaths)`。
3. 按 provider 的优先级、再按 item 的顺序处理每一项：
   - 丢掉 `policy.protection(of:) != .none` 的路径
   - 丢掉和已经被认领的路径**相同、在它里面、或包含它**的路径
   - 剩下的路径记为已认领
   - 路径全被丢掉的 item 整个丢掉
4. 用 TaskGroup 并发测量每个 item 的所有路径：`bytes` 取总和，`unreadable` 里的路径记为 `"无权限，已跳过"`。`bytes == 0` 的 item 丢掉。
5. 排序：先按 `CleanCategory.allCases` 的顺序，同一类里按 bytes 从大到小。

- [ ] **Step 1：写失败的测试**
```swift
@Test func chromeRuleCoversAllProfiles()         // Default/Cache、Profile 1/Cache 各 10_000 字节 → chrome.cache 的 paths.count == 2，bytes ≥ 20_000
@Test func contentsTargetListsChildren()         // DerivedData/A、DerivedData/B → paths == [A, B]
@Test func earlierProviderClaimsPath()           // FakeProvider 认领 Logs/JetBrains/PyCharm2026.2；user.logs 里不含 Logs/JetBrains，但含 Logs/Other
@Test func protectedPathsDropped()               // 一条指向 Chrome/Default/Cookies 的规则 → 不产出 item
@Test func providerSoftPathsRespected()          // A 给出 softPaths [X]；B 的 item 只有路径 X → 被丢掉
@Test func zeroByteItemsDropped()                // 匹配到空目录 → 不产出 item
@Test func unreadablePathIsReportedSkipped()     // 匹配路径里有一个 chmod 000 的子目录 → skipped 里有它，reason == "无权限，已跳过"，可读的部分仍然计数
@Test func failingProviderDoesNotAbortScan()
@Test func resultsSortedByCategoryThenSize()
```
- [ ] **Step 2：运行** `swift test --filter "StaticRulesTests|ScannerTests"`，Expected：FAIL
- [ ] **Step 3：实现上面 Interfaces 里的类型和 `BuiltInRules.all`**
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：Commit** `"scanner and built-in static rules"`

---

### Task 4：JetBrains 和缓存文件夹两个 provider

**Files：** Create `Rules/JetBrainsProvider.swift`、`Rules/LibraryCachesProvider.swift`；Test `JetBrainsProviderTests.swift`、`LibraryCachesProviderTests.swift`

**Interfaces：**
- Consumes：`ItemProvider`、`ProviderOutput`、`ScanEnvironment`、`CleanItem`
- Produces：`public struct JetBrainsProvider: ItemProvider { public init() }`、`public struct LibraryCachesProvider: ItemProvider { public init() }`

**JetBrains 规则**（设计 §9）：
- 扫三个根目录：`~/Library/Caches/JetBrains`、`~/Library/Logs/JetBrains`、`~/Library/Application Support/JetBrains`
- 子文件夹名要匹配 `^([A-Za-z]+)(\d{4})\.(\d+)$`，得到产品名和版本。版本按 (年, 小版本) 数值比较，取三个根目录合起来的最新版本
- **旧版本**：每个"产品+版本"一个 item
  - id `jetbrains.old.<产品><版本>`，title `"\(产品) \(版本) 旧版本数据"`
  - developer，safe，paths = 该版本在三个根目录下存在的文件夹，不设关联应用
  - consequence `旧版本 IDE 的缓存、日志和设置，新版本不再使用`
- **最新版本**：只做缓存这一个 item
  - id `jetbrains.current.<产品><版本>`，title `"\(产品) \(版本) 当前缓存"`
  - review，paths = [Caches 下的那个文件夹]
  - 关联应用 `["com.jetbrains.\(产品.lowercased())"]`（运行检查不区分大小写，所以 `com.jetbrains.CLion` 也能对上）
  - consequence `下次打开 IDE 会重建索引`
- 最新版本在 Application Support 下的文件夹 → 放进 `softPaths`

**缓存文件夹规则**：
- `~/Library/Caches` 的每个子文件夹一个 item，id `caches.<名字>`，类别 systemCache，关联应用 `[名字]`
  - 名字（不区分大小写）等于某个已安装、非 Apple 应用的 bundleID → safe，title 用应用名，consequence `应用会按需重建缓存`
  - 其他情况 → review，title 用文件夹名，consequence `无法确定属于哪个应用，请自行判断`
- 只有在 `env.hasFullDiskAccess` 时，才扫 `~/Library/Containers/*/Data/Library/Caches`：每个容器一个 item，id `containerCaches.<容器名>`，paths 是它的子项，判断规则同上。没有 FDA 时一个都不碰，避免弹出"访问其他 App 的数据"的系统提示。
- `~/.cache/*` 每个子文件夹一个 item：id `dotcache.<名字>`，developer，review，title `~/.cache/<名字>`，consequence `通常是工具的下载缓存或模型，删除后会重新下载`
- 和静态规则、JetBrains 重叠的部分（比如 `Caches/JetBrains`、`Caches/Homebrew`、`.cache/uv`）**不用**在这里排除，Scanner 的认领机制会处理。

- [ ] **Step 1：写失败的测试**
```swift
@Test func oldVersionsSafeAcrossAllRoots()
// 准备：PyCharm2025.2（只有 AppSupport）；PyCharm2026.2（Caches、Logs、AppSupport）；PyCharm2026.3（Caches、AppSupport）；Daemon；JetBrainsClient263.7307.206
// 断言：old.PyCharm2025.2 的 paths.count == 1；old.PyCharm2026.2 的 paths.count == 3 且是 .safe；
//       current.PyCharm2026.3 是 .review，paths == [Caches/JetBrains/PyCharm2026.3]；softPaths == [AppSupport/JetBrains/PyCharm2026.3]；
//       不会为 Daemon 或 JetBrainsClient 产出 item
@Test func versionOrderingIsNumeric()           // 2026.10 比 2026.9 新
@Test func mappedCacheIsSafe()                  // installedApps 里有 com.foo.Bar；Caches/com.foo.bar → .safe，title == 应用名
@Test func appleAndUnknownCachesAreReview()     // Caches/com.apple.helpd、Caches/randomthing → .review
@Test func containerCachesOnlyWithFDA()         // hasFullDiskAccess == false → 不产出 containerCaches.*；为 true 时产出
@Test func dotCacheFoldersAreReview()
```
- [ ] **Step 2：运行** `swift test --filter "JetBrainsProviderTests|LibraryCachesProviderTests"`，Expected：FAIL
- [ ] **Step 3：实现两个 provider**
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：Commit** `"jetbrains and library caches providers"`

---

### Task 5：模拟器、设备调试符号、下载文件夹安装包三个 provider

**Files：** Create `Rules/SimulatorProvider.swift`、`Rules/DeviceSupportProvider.swift`、`Rules/DownloadsInstallersProvider.swift`；Test 三个对应的 `*Tests.swift`

**Interfaces：**
- Consumes：`CommandRunning`、`ShellCommand`、`ItemProvider`
- Produces：`SimulatorProvider()`、`DeviceSupportProvider()`、`DownloadsInstallersProvider()`，都遵循 `ItemProvider`

**模拟器**：
- 执行 `ShellCommand(executable: "/usr/bin/xcrun", arguments: ["simctl","list","devices","--json"])`，解析 `devices: [运行时ID: [{udid,name,state,isAvailable}]]`
- 运行时 ID 转成显示名：`com.apple.CoreSimulator.SimRuntime.iOS-27-0` → `iOS 27.0`
- 设备目录是 `~/Library/Developer/CoreSimulator/Devices/<udid>`
- 只要有 `isAvailable == false` 的设备 → 一个 item
  - id `simulator.unavailable`，title `已失效的模拟器`，developer，safe
  - action `.run(xcrun simctl delete unavailable)`，paths = 这些设备的目录
  - consequence `这些模拟器对应的系统版本已不存在，无法再使用`
- 每台可用、`state == "Shutdown"` 的设备 → 一个 item
  - id `simulator.device.<udid>`，title `"模拟器 \(name)（\(运行时)）"`，review
  - action `.run(xcrun simctl delete <udid>)`，paths = [设备目录]，关联应用 `com.apple.iphonesimulator`
  - consequence `删除这台模拟器上装的应用和数据`
- `Booted` 状态的设备不产出 item
- xcrun 执行失败或返回非 0 → 返回空结果，不抛错

**DeviceSupport**：
- 扫 `~/Library/Developer/Xcode/*DeviceSupport/*`，按平台文件夹分组
- 子文件夹名里第一个匹配 `\d+(\.\d+)+` 的部分当作版本，每个平台只保留最高版本
- 其余版本合成一个 item：id `xcode.deviceSupport`，title `旧的设备调试符号`，developer，safe，consequence `连接对应设备时会重新生成`

**下载文件夹安装包**：
- 只看 `~/Downloads` 的直接子项，扩展名是 `dmg`、`pkg`、`zip`（不区分大小写），并且修改时间早于 `env.now - 7 天`
- 合成一个 item：id `downloads.installers`，title `下载文件夹里的旧安装包`，apps，review，consequence `安装包，装完后通常就不需要了`

- [ ] **Step 1：写失败的测试**
```swift
@Test func parsesSimctlJSON()   // 预设 JSON：1 台不可用、1 台 Shutdown、1 台 Booted（在测试文件里写成字符串字面量）
// 断言：simulator.unavailable 的 action == .run(["simctl","delete","unavailable"])；只有一个 simulator.device.<udid>，而且 title 里有 "iOS 27.0"；Booted 那台不在结果里
@Test func simctlFailureYieldsNothing()
@Test func keepsNewestDeviceSupportPerPlatform()   // "iOS DeviceSupport/17.5 (21F79)"、"…/iPhone17,1 18.2 (22C152)" → paths == [17.5 那个]
@Test func oldInstallersOnly()                     // a.dmg 修改于 8 天前、b.PKG 修改于 30 天前、c.dmg 修改于 1 天前、d.txt 修改于 30 天前 → paths == [a.dmg, b.PKG]
```
- [ ] **Step 2：运行** `swift test --filter "SimulatorProviderTests|DeviceSupportProviderTests|DownloadsInstallersProviderTests"`，Expected：FAIL
- [ ] **Step 3：实现三个 provider**
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：Commit** `"simulator, device support, downloads providers"`

---

### Task 6：真实环境装配和 dcscan 只读验收

**Files：** Create `Environment/InstalledApps.swift`、`Environment/Permissions.swift`、`Environment/VolumeInfo.swift`；Modify `Scan/Scanner.swift`（加上 `Scanner.live()`）、`Sources/dcscan/main.swift`；Test `InstalledAppsTests.swift`、`PermissionsTests.swift`

**Interfaces：**
- Produces：
```swift
public enum InstalledApps {
  public static func scan(dirs: [URL]) -> [InstalledApp]        // 每个目录往下看两层（覆盖 /Applications/Utilities），名字以 .app 结尾的就读它的 Info.plist
  public static func lastUsedDate(_ url: URL) -> Date? }        // MDItemCreateWithURL + kMDItemLastUsedDate
public struct WorkspaceRunningApps: RunningAppsProviding { public init() }   // NSWorkspace.shared.runningApplications 的 bundleIdentifier
public enum Permissions {
  public static func hasFullDiskAccess(probes: [URL]) -> Bool   // 有任意一个探测路径存在且能列目录 → true；全部 EPERM/EACCES → false；全都不存在 → false
  public static func liveProbes(home: URL) -> [URL]             // ~/Library/Safari、~/Library/Mail、~/Library/Messages
  public static let fullDiskAccessSettings: URL; public static let appManagementSettings: URL }
public struct VolumeInfo: Sendable { public var total: Int64; public var available: Int64   // available 用 ImportantUsage
  public static func current() throws -> VolumeInfo }
extension ScanEnvironment { public static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ScanEnvironment }
// applicationsDirs = ["/Applications", home/Applications]
extension Scanner { public static func live(includeCommands: Bool = true) -> Scanner }
// 顺序：StaticRuleProvider(BuiltInRules.all), JetBrainsProvider, SimulatorProvider（只在 includeCommands 为 true 时加入）,
//       DeviceSupportProvider, DownloadsInstallersProvider, LibraryCachesProvider
```
- [ ] **Step 1：写失败的测试**
```swift
@Test func readsBundleIDAndName()        // 在临时目录里造 Foo.app/Contents/Info.plist（CFBundleIdentifier=com.foo.Foo，CFBundleName=Foo）和 Utilities/Bar.app → 2 个应用，字段都正确
@Test func fdaProbeDeniedWhenUnreadable()   // 探测路径存在但被 chmod 000 → false
@Test func fdaProbeGrantedWhenReadable()
```
- [ ] **Step 2：运行**，Expected：FAIL
- [ ] **Step 3：实现上面的类型，再写 `dcscan`**：跑 `Scanner.live()` 加 `ProtectionPolicy(home:applicationsDirs:)`，按类别分组打印，每行是 `[安全|需判断] [无法恢复?] 大小  标题  (路径数)`。最后打印默认勾选的合计、需判断的合计、跳过的数量、耗时，以及是否有 FDA。
- [ ] **Step 4：运行** `swift test`，Expected：PASS
- [ ] **Step 5：真机只读验收**：运行 `time swift run -c release dcscan`，Expected：
  - 总耗时（不算编译）少于 60 秒
  - 能看到这几项，大小和设计 §1 大致相符（±15%）：
    - Chrome · Service Worker 缓存 约 8.9G（安全）
    - PyCharm 2026.2 旧版本数据 ≥ 3.5G（安全）
    - 飞书更新包 约 2.4G（安全）
    - VSCode 更新缓存 约 0.9G（安全）
    - Claude 虚拟机镜像 约 11G（需判断）
    - Chrome · 端侧 AI 模型 约 4G（需判断）
    - 11 台模拟器各自一项（需判断）
  - 输出里**不能**出现任何 `Documents`、`Desktop`、`Cookies`、`History`、`sdk_storage` 路径
  - 有出入时先查规则，不要去改设计里的数字。把输出贴进这次的 commit message 正文
- [ ] **Step 6：Commit** `"live environment and dcscan read-only report"`

---

### Task 7：清理器（废纸篓、命令、日志）

**Files：** Create `Clean/Trasher.swift`、`Clean/HistoryStore.swift`、`Clean/Cleaner.swift`；Test `CleanerTests.swift`、`HistoryStoreTests.swift`

**Interfaces：**
- Consumes：`ProtectionPolicy`、`DeleteOrigin`、`CleanItem`、`RunningAppsProviding`、`CommandRunning`、`DiskUsage`
- Produces：
```swift
public protocol Trasher: Sendable { func trash(_ url: URL) throws -> URL }   // 返回它在废纸篓里的位置
public struct SystemTrasher: Trasher { public init() }                     // FileManager.trashItem(at:resultingItemURL:)
public struct DirectoryTrasher: Trasher { public init(trashDirectory: URL) } // 移进指定目录；重名时用 "name 2"、"name 3"（扩展名之前加编号）
public struct HistoryRecord: Codable, Hashable, Sendable, Identifiable {
  public enum Kind: String, Codable, Sendable { case trashed, commandRun, evicted, restored, purged, failed }
  public var id: UUID; public var sessionID: UUID; public var date: Date; public var kind: Kind
  public var ruleID: String?; public var title: String
  public var originalPath: String?; public var trashPath: String?; public var bytes: Int64; public var message: String? }
public actor HistoryStore {
  public init(fileURL: URL)
  public func append(_ records: [HistoryRecord]) throws    // JSONL 格式，日期用 ISO8601，需要时自动建上级目录
  public func all() throws -> [HistoryRecord]              // 解析不了的行直接跳过
  public static func defaultURL(home: URL) -> URL }        // home/Library/Application Support/Deep Clean/history.jsonl
public enum SkipReason: Hashable, Sendable { case appRunning([String]), protected(URL) }
public enum CleanStatus: Hashable, Sendable { case done(bytes: Int64), skipped(SkipReason), failed(String) }
public struct CleanOutcome: Sendable { public var item: CleanItem; public var status: CleanStatus }
public struct CleanReport: Sendable { public var sessionID: UUID; public var outcomes: [CleanOutcome]; public var bytes: Int64 }
public struct Cleaner: Sendable {
  public init(policy: ProtectionPolicy, trasher: any Trasher, history: HistoryStore,
              runningApps: any RunningAppsProviding, commandRunner: any CommandRunning)
  public func clean(_ items: [CleanItem], origin: DeleteOrigin) async -> CleanReport }
```
**每个 item 的处理顺序：**
1. 有关联应用在运行（不区分大小写）→ `.skipped(.appRunning)`，什么都不动。
2. `.trash` 类：逐个路径处理。
   - 路径已经不存在（用 lstat 判断）→ 静默跳过这一条
   - `!policy.permits(path, origin)` → 这条路径跳过，记为 protected
   - 否则先用 `DiskUsage` 测一次大小，再 `trasher.trash`，然后记一条 `.trashed`（带原路径和废纸篓路径）
   - 抛错 → 记一条 `.failed`
   - 整项的结果：至少一条路径成功 → `.done`；全部被保护 → `.skipped(.protected(第一条))`；全部失败 → `.failed`；所有路径都已经不存在 → `.done(bytes: 0)`
3. `.run` 类：执行命令。退出码 0 → `.done(bytes: item.bytes)`，记 `.commandRun`；否则 `.failed(stderr)`，记 `.failed`。

- [ ] **Step 1：写失败的测试**（全部用 TempHome、`DirectoryTrasher(<tmp>/.Trash)`、FakeRunningApps、FakeCommandRunner）
```swift
@Test func trashesPathsAndRecordsHistory()   // 原路径不在了，废纸篓里有；history 里每条路径一条 .trashed，原路径和废纸篓路径都对；report.bytes > 0
@Test func skipsItemWhenOwnerStartedAfterScan()   // FakeRunningApps 里是 "com.google.chrome"，item 的关联应用是 "com.google.Chrome" → .skipped(.appRunning)，一个文件都没动
@Test func vanishedPathIsNotAFailure()       // 两条路径删掉一条 → .done，剩下那条被移走
@Test func hardProtectedRefusedEvenManual()  // ~/Library/Keychains/x，origin 为 .manual → 没移走，.skipped(.protected)
@Test func softRefusedForRuleAllowedForManual()
@Test func trashesSymlinkNotTarget()         // 路径是指向 ~/Documents/a.txt 的符号链接 → 链接被移走，a.txt 还在
@Test func commandItemRunsAndRecords()       // FakeCommandRunner 记录到了这次调用；history 里有 .commandRun
@Test func failedCommandReportsStderr()
@Test func trashNameCollisionsGetNumbered()  // 两个不同 profile 的 Cache → 废纸篓里是 "Cache" 和 "Cache 2"
// HistoryStoreTests
@Test func skipsCorruptLines()               // 两条合法记录中间夹一行乱码 → all().count == 2
@Test func unicodePathsRoundTrip()           // "…/飞书 资料/缓存" 写进去再读出来完全一致
```
- [ ] **Step 2：运行** `swift test --filter "CleanerTests|HistoryStoreTests"`，Expected：FAIL
- [ ] **Step 3：实现**
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：Commit** `"cleaner with trash, commands, history"`

---

### Task 8：废纸篓管理（恢复、清空、统计大小）

**Files：** Create `Clean/TrashManager.swift`；Test `TrashManagerTests.swift`

**Interfaces：**
- Consumes：`HistoryStore`、`HistoryRecord`、`DiskUsage`
- Produces：
```swift
public enum RestoreOutcome: Hashable, Sendable { case restored(HistoryRecord), conflict(HistoryRecord), missing(HistoryRecord), failed(HistoryRecord, String) }
public struct TrashManager: Sendable {
  public init(history: HistoryStore, trashDirectory: URL)               // 真实环境下是 ~/.Trash
  public func deepCleanItemsInTrash() async throws -> [HistoryRecord]    // .trashed 记录里，之后没有被 .restored/.purged、而且废纸篓路径还在的
  public func deepCleanTrashSize() async throws -> Int64
  public func restore(_ records: [HistoryRecord], sessionID: UUID) async -> [RestoreOutcome]
  public func purgeDeepCleanItems(sessionID: UUID) async throws -> Int64
  public func entireTrashSize() -> Int64?                                // 读不了废纸篓目录（没有 FDA）时返回 nil
  public func emptyEntireTrash(sessionID: UUID) async throws -> Int64 }
```
规则：
- 一条记录的当前状态，按 `trashPath` 归组，取最后一条记录的 kind。
- 恢复：自动建原位置的上级目录，然后 `moveItem(废纸篓路径 → 原路径)`。原路径已经存在 → `.conflict`，不覆盖；废纸篓路径不在了 → `.missing`。成功的记一条 `.restored`。
- 清空 Deep Clean 的项目：只删 `deepCleanItemsInTrash()` 里的路径，每条记一条 `.purged`，返回释放的字节数。
- 清空整个废纸篓：删掉 trashDirectory 下的所有子项，其中属于 Deep Clean 的同样记 `.purged`。

- [ ] **Step 1：写失败的测试**
```swift
@Test func restorePutsItemBack()
@Test func restoreRefusesWhenOriginalRecreated()   // 原位置又出现了一个 Cache → .conflict，废纸篓里那份还在，原位置的新文件没被动过
@Test func restoreReportsMissingWhenGone()
@Test func purgeOnlyRemovesDeepCleanItems()        // 用户自己放进假废纸篓的 mine.txt 清空后还在
@Test func restoredOrPurgedNotListed()
@Test func entireTrashSizeNilWhenUnreadable()      // 假废纸篓被 chmod 000 → nil
@Test func emptyEntireTrashRemovesEverything()
```
- [ ] **Step 2：运行** `swift test --filter TrashManagerTests`，Expected：FAIL
- [ ] **Step 3：实现**
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：Commit** `"trash manager: restore, purge, sizes"`

---

### Task 9：应用外壳、概览、打包脚本、假家目录

**Files：** Create `Environment/AppEnvironment.swift`、`Sources/DeepClean/AppModel.swift`、`Views/OverviewView.swift`、`scripts/Info.plist`、`scripts/build-app.sh`、`scripts/make-fixture-home.sh`；Modify `Sources/DeepClean/DeepCleanApp.swift`；Test `AppEnvironmentTests.swift`

**Interfaces：**
- Consumes：前面所有 Core 类型
- Produces：
```swift
public struct AppEnvironment: Sendable {
  public var home: URL; public var scanEnvironment: ScanEnvironment; public var policy: ProtectionPolicy
  public var scanner: Scanner; public var trasher: any Trasher; public var trashDirectory: URL
  public var history: HistoryStore; public var commandRunner: any CommandRunning
  public var runningApps: any RunningAppsProviding; public var isFixture: Bool      // 两种模式都用 WorkspaceRunningApps
  public static func make(processEnvironment: [String: String]) -> AppEnvironment }
// 设置了 DEEPCLEAN_HOME：home 用它；trasher = DirectoryTrasher(home/.Trash)；trashDirectory = home/.Trash；
//   scanner = Scanner.live(includeCommands: false)；isFixture = true；applicationsDirs = [home/Applications]
// 没设置：真实家目录、SystemTrasher、~/.Trash、Scanner.live()
// （DeepClean 这个 target）
enum SidebarSection: Hashable, CaseIterable { case overview, smartScan, developer, appCaches, largeFiles, uninstall, spaceLens, trash, history
  var title: String }   // 概览 智能扫描 开发者垃圾 应用缓存 大文件与旧文件 应用卸载 空间透视 废纸篓 清理记录
enum ScanState { case idle, scanning(ScanProgress), done(ScanResult) }
@MainActor @Observable final class AppModel {
  init(env: AppEnvironment)
  var section: SidebarSection; var volume: VolumeInfo?; var hasFullDiskAccess: Bool
  var scanState: ScanState; var selection: Set<CleanItem.ID>; var runningBundleIDs: Set<String>
  var deepCleanTrashBytes: Int64; var lastClean: (date: Date, bytes: Int64)?
  func refreshOverview() async; func startScan(); func cancelScan()
  func clean(_ items: [CleanItem], origin: DeleteOrigin) async -> CleanReport
  // 每次调用都新建 Cleaner，policy 用 env.policy.adding(softPaths: 最近一次 ScanResult.softPaths)，
  // 这样 JetBrains 当前版本的设置在手动删除时也算 soft
  func quitApps(_ bundleIDs: [String]) }   // NSRunningApplication.terminate()；监听 NSWorkspace 的启动/退出通知来更新 runningBundleIDs
```
- [ ] **Step 1：写失败的测试** `@Test func fixtureHomeUsesDirectoryTrasherAndNoCommands()`：设置 `DEEPCLEAN_HOME=<tmp>` → `isFixture == true`，`trashDirectory == <tmp>/.Trash`，history 的路径在 `<tmp>` 下面。
- [ ] **Step 2：运行**，Expected：FAIL
- [ ] **Step 3：实现 `AppEnvironment.make`**
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：写应用外壳**：`NavigationSplitView`，侧栏分组和设计 §7 的草图一致，"废纸篓"那一行显示 Deep Clean 放进去的大小。最小窗口 900×600。fixture 模式下，窗口标题后面加上 `（测试家目录）`。
- [ ] **Step 6：写概览页**，按设计 §8.1 和 §7：
  - 顶部一行：`Macintosh HD  总量  已用  可用`
  - 占用条：已用 | 可用 两段，已用里再按 `CleanCategory` 分颜色标出可清理部分，数据来自最近一次扫描
  - "开始智能扫描"按钮
  - "上次清理：…，回收 …"，从 history 里最近一个 session 读
  - 没有 FDA 时显示 `⚠ 未获得"完全磁盘访问权限"  [去设置]`，按钮用 `NSWorkspace.open(Permissions.fullDiskAccessSettings)` 打开设置
  - 磁盘数字旁边放一个 ⓘ 说明（设计 §11 要求写一句）：`显示的是文件实际占用的空间。APFS 上复制出来的文件可能共享同一份数据，所以清理后实际释放的空间可能比显示的略少。`
- [ ] **Step 7：写 `scripts/Info.plist`**：`CFBundleIdentifier local.deepclean.app`、`CFBundleName Deep Clean`、`CFBundleExecutable DeepClean`、`LSMinimumSystemVersion 26.0`、`LSApplicationCategoryType public.app-category.utilities`、`NSHighResolutionCapable true`。
- [ ] **Step 8：写 `scripts/build-app.sh`**：
  - `swift build -c release --arch arm64`
  - 组装 `build/Deep Clean.app/Contents/{MacOS/DeepClean,Info.plist}`
  - 如果 `security find-identity -p codesigning` 的输出里有 `Deep Clean Local Signing`，就用它签名；否则用 `-` 签名，并打印 `警告：使用 ad-hoc 签名，每次重新编译后需要重新授予完全磁盘访问权限`
  - 最后 `ditto` 到 `/Applications/Deep Clean.app`
- [ ] **Step 9：写 `scripts/make-fixture-home.sh <目录>`**：照着设计 §1 的结构，造一个小号的假家目录，每个文件几十 KB 的随机内容。要包括：Chrome 的 Default 和 Profile 1（各有 Cache、Service Worker/CacheStorage、Cookies、History）、`OptGuideOnDeviceModel`、JetBrains 的 2025.2、2026.2、2026.3、`LarkShell/update/update.noindex`、`LarkShell/sdk_storage`、`Library/Caches/com.microsoft.VSCode.ShipIt`、`Library/Caches/com.apple.helpd`、`Library/Logs/foo`、`Downloads/old.dmg`（修改时间设为 30 天前）、`Documents/big.bin`（2MB）、`Applications/Foo.app`（带 Info.plist），以及 `Library/Application Support/com.foo.Foo`。
- [ ] **Step 10：验证**
  - 运行 `scripts/build-app.sh`，Expected：退出码 0；`codesign -dv "/Applications/Deep Clean.app" 2>&1 | grep Identifier=local.deepclean.app` 能匹配到
  - 运行 `scripts/make-fixture-home.sh "$SCRATCH/fixture-home"`，然后 `DEEPCLEAN_HOME="$SCRATCH/fixture-home" "/Applications/Deep Clean.app/Contents/MacOS/DeepClean" &`，截图确认窗口标题里有"（测试家目录）"，概览页正常显示
  - 关掉这个进程（只关自己启动的这个 PID）
- [ ] **Step 11：Commit** `"app shell, overview, build and fixture scripts"`

---

### Task 10：扫描结果页和清理流程

**Files：** Create `Views/ScanResultsView.swift`、`Views/CleanItemRow.swift`；Modify `AppModel.swift`、`DeepCleanApp.swift`

**Interfaces：**
- Consumes：`AppModel`（Task 9）、`CleanItem`、`CleanReport`、`SkipReason`
- Produces：`struct ScanResultsView: View { init(categories: Set<CleanCategory>?) }`
  - 智能扫描传 `nil`（显示全部）
  - 开发者垃圾传 `[.developer]`
  - 应用缓存传 `[.browser, .apps, .systemCache]`

开发者垃圾和应用缓存两页的"扫描"按钮，跑的是完整的智能扫描，然后只显示对应的类别。完整扫描在 60 秒以内，没必要做单独按类别扫描（计划的决定）。

- [ ] **Step 1：实现 `CleanItemRow`**，对照设计 §7 的扫描结果草图：
  - 一行里有：勾选框、标题、大小、安全等级标签（安全为绿色、需判断为橙色）、`.run` 类的"无法恢复"标签、灰色小字的 consequence
  - 关联应用在运行时：勾选框禁用，显示 `需退出 <应用名>` 和一个"退出"按钮（应用名从 `installedApps` 里按 bundle ID 查）
  - 展开后列出所有路径，每条都有"在 Finder 中显示"（`NSWorkspace.activateFileViewerSelecting`）
- [ ] **Step 2：实现 `ScanResultsView`**：
  - 按类别分组，组标题右边写这一组的合计
  - 扫描完成时，按 `isDefaultSelected(running:)` 初始化勾选；之后 `runningBundleIDs` 变化时，把刚开始运行的应用的项取消勾选
  - 扫描中显示进度，可以取消
  - 底部依次是：`ⓘ 移到废纸篓后，要清空废纸篓才会真正释放空间`、`已选 X`、`[ 移到废纸篓 ]`
  - 勾选里有 `.run` 类的项时，先弹确认框：`以下项目会被直接删除，无法恢复：` 加上它们的标题
  - `skipped` 不为空时，列表最后折叠显示 `N 个位置无权限，已跳过`
- [ ] **Step 3：清理完成后弹一个结果框**：
  - 分别列出完成、跳过（写明原因：需先退出 X / 受保护）、失败（写明错误）
  - 两个按钮：`去废纸篓清空`（切换到废纸篓页）和`好`
  - 关掉之后自动重新扫描
- [ ] **Step 4：在假家目录里验证完整流程**：
  - 用 `make-fixture-home.sh` 新造一个假家目录，`DEEPCLEAN_HOME=…` 启动应用，点智能扫描
  - 核对：Chrome 的两项、JetBrains 的旧版本、飞书、VSCode 默认勾选；Chrome 端侧模型、JetBrains 当前缓存、`com.apple.helpd`、旧安装包不勾选；列表里没有 Cookies、History、sdk_storage 和 Documents
  - 点"移到废纸篓"，确认 `<fixture>/.Trash` 里出现了这些项、原位置没了，而 `Cookies` 和 `Documents/big.bin` 还在
  - 真实家目录下的应用只点扫描，核对结果和 dcscan 一致，**不点**移到废纸篓
- [ ] **Step 5：Commit** `"scan results and clean flow"`

---

### Task 11：废纸篓页和清理记录页

**Files：** Create `Views/TrashView.swift`、`Views/HistoryView.swift`；Modify `AppModel.swift`

**Interfaces：**
- Consumes：`TrashManager`（Task 8）、`HistoryStore`、`RestoreOutcome`、`Permissions`

- [ ] **Step 1：实现 `TrashView`**，对照设计 §8.7：
  - 两行数字：`Deep Clean 放进去的：X`，`整个废纸篓：Y`（返回 nil 时显示 `需要完全磁盘访问权限才能查看`）
  - 按钮`清空 Deep Clean 的项目`，确认框文案：`将永久删除 X，无法恢复。`
  - 按钮`清空整个废纸篓`：没有 FDA 时禁用，并显示去设置的按钮；确认框文案：`将永久删除废纸篓里的全部 Y（包括不是 Deep Clean 放进去的文件），无法恢复。`
  - 操作完成后刷新侧栏上的大小
  - 清空前后各读一次 `VolumeInfo.current().available`。如果增加的量少于清空字节数的一半，就提示（设计 §5）：`可用空间可能会延迟更新：系统的本地快照还占着这部分空间（常见于系统更新或 Time Machine 之后），过一段时间会自动释放。`
- [ ] **Step 2：实现 `HistoryView`**，对照设计 §8.8：
  - 按 sessionID 分组，按时间倒序；每组显示日期、回收大小、项数，展开后看每条记录
  - 每组有一个"恢复"按钮，只对还在废纸篓里的记录有效
  - 恢复完弹框，按"已恢复 / 原位置已有同名项目，未覆盖 / 已不在废纸篓"分别列出
- [ ] **Step 3：在假家目录里验证**：接着 Task 10 清理后的状态，先恢复一次清理，核对文件回到原位；再清理一次，点`清空 Deep Clean 的项目`，核对 `<fixture>/.Trash` 里只剩下非 Deep Clean 的文件（事先手动放一个进去）。
- [ ] **Step 4：Commit** `"trash and history views"`

---

### Task 12：大文件与旧文件

**Files：** Create `Files/LargeFileScanner.swift`、`Views/LargeFilesView.swift`、`Views/ManualDeleteConfirm.swift`；Test `LargeFileScannerTests.swift`

**Interfaces：**
- Consumes：`ProtectionPolicy`、`DiskUsage`、`InstalledApps.lastUsedDate`、`HistoryStore`、`Cleaner`
- Produces：
```swift
public struct LargeFileCriteria: Sendable { public var minBytes: Int64 = 500_000_000; public var staleMinBytes: Int64 = 100_000_000
  public var staleAfter: TimeInterval = 180 * 86_400; public init() }
public struct LargeFile: Identifiable, Hashable, Sendable { public var url: URL; public var bytes: Int64; public var lastUsed: Date
  public var isPackage: Bool; public var isUbiquitous: Bool; public var protection: Protection; public var id: URL { url } }
public protocol UbiquityInspecting: Sendable { func isUbiquitous(_ url: URL) -> Bool; func evict(_ url: URL) throws }
public struct SystemUbiquity: UbiquityInspecting { public init() }   // .isUbiquitousItemKey；FileManager.evictUbiquitousItem
public struct LargeFileScanner: Sendable {
  public init(criteria: LargeFileCriteria = .init(), ubiquity: any UbiquityInspecting,
              lastUsed: @escaping @Sendable (URL) -> Date? = InstalledApps.lastUsedDate)
  public func scan(home: URL, policy: ProtectionPolicy, now: Date,
                   progress: @escaping @Sendable (Int) -> Void = { _ in }) async -> [LargeFile] }   // progress 报告已检查的文件数；结果按 bytes 从大到小
public struct Evictor: Sendable { public init(ubiquity: any UbiquityInspecting, history: HistoryStore)
  public func evict(_ files: [LargeFile]) async -> CleanReport }   // 每个文件记一条 .evicted
// （DeepClean 这个 target）
struct ManualDeleteConfirm  // 手动删除的确认框，规则按优先级：
//   hard → 不允许删，只有"在 Finder 中显示"
//   iCloud 文件 → "会从你所有设备的 iCloud 中删除"
//   soft → "这是你的个人文件，确定要移到废纸篓吗？"
//   其他 → "移到废纸篓？"
// 大文件页和空间透视页共用这一套
```
扫描规则（设计 §8.4）：
- 遍历家目录的子项，跳过 `Library` 和以 `.` 开头的名字；递归时同样跳过隐藏文件
- 遇到包（`.isPackageKey` 为 true）就整体测量，然后 `skipDescendants`
- `lastUsed = max(修改时间, Spotlight 的最后使用时间 ?? .distantPast)`
- 入选条件：`bytes ≥ minBytes`，或者 `bytes ≥ staleMinBytes && now - lastUsed > staleAfter`
- 只在云端、本地不占空间的文件，分配大小是 0，自然不会入选

- [ ] **Step 1：写失败的测试**（criteria 调小：`minBytes = 200_000`，`staleMinBytes = 50_000`）
```swift
@Test func findsBigFiles()                // 300KB 的文件入选，40KB 的不入选
@Test func staleMediumFilesByDate()       // 60KB、200 天前修改的入选；60KB、昨天修改的不入选
@Test func skipsLibraryAndDotDirs()       // Library/big.bin 和 .cache/big.bin 都不入选
@Test func packageIsOneItem()             // Foo.app 里有 300KB 的文件 → 结果只有 Foo.app 这一项，isPackage == true
@Test func photosLibraryMarkedHard()      // Pictures/X.photoslibrary（300KB）→ protection == .hard
@Test func documentsMarkedSoft()
@Test func ubiquityFlagPassedThrough()    // 用 FakeUbiquity 标记某个文件 → isUbiquitous == true
@Test func evictorRecordsHistory()        // FakeUbiquity 记录到了 evict 调用，history 里有 .evicted
```
- [ ] **Step 2：运行** `swift test --filter LargeFileScannerTests`，Expected：FAIL
- [ ] **Step 3：实现 Core 部分**
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：实现 `LargeFilesView`**：
  - 表格列：名称、大小、最后使用、位置；扫描时显示已检查的文件数
  - **永远不自动勾选**
  - 选中的项里有 iCloud 文件时，主按钮是 `移除下载`（走 `Evictor`），次按钮是 `移到废纸篓`
  - 移到废纸篓：先过 `ManualDeleteConfirm`，再把每个 `LargeFile` 转成 `CleanItem(ruleID: "manual.largeFile", action: .trash, paths: [url], safety: .review)`，以 `.manual` 调 `Cleaner`
- [ ] **Step 6：在假家目录里验证**：`Documents/big.bin` 被列出来但没有勾选；移到废纸篓时出现 soft 确认框；确认后进了 `<fixture>/.Trash`。
- [ ] **Step 7：Commit** `"large and old files"`

---

### Task 13：空间透视

**Files：** Create `Files/SpaceLens.swift`、`Views/SpaceLensView.swift`；Test `SpaceLensTests.swift`

**Interfaces：**
- Consumes：`DiskUsage`、`ManualDeleteConfirm`、`Cleaner`、`Evictor`
- Produces：
```swift
public struct SpaceNode: Identifiable, Hashable, Sendable { public var url: URL; public var name: String; public var bytes: Int64
  public var isDirectory: Bool; public var isPackage: Bool; public var id: URL { url }
  public var canDrillIn: Bool }                               // isDirectory && !isPackage
public struct SpaceSlice: Identifiable, Hashable, Sendable { public var id: String; public var name: String; public var bytes: Int64; public var node: SpaceNode? }  // node 为 nil 表示"其他"
public enum SpaceLens {
  public static func children(of url: URL) async -> (nodes: [SpaceNode], unreadable: [URL])   // 直接子项，各自递归测量（并发），按大小倒序
  public static func slices(_ nodes: [SpaceNode], maxSlices: Int = 12, minFraction: Double = 0.01) -> [SpaceSlice] }
```
- [ ] **Step 1：写失败的测试**
```swift
@Test func childrenSortedBySizeDesc()
@Test func packageNotDrillable()          // Foo.app → canDrillIn == false
@Test func slicesGroupRemainderIntoOther()   // 15 个子项，maxSlices = 12 → 结果有 12 项，最后一项 name == "其他"，并且所有 bytes 之和等于全部子项之和
@Test func tinyNodesGoToOther()           // 占比小于 1% 的归入"其他"
```
- [ ] **Step 2：运行** `swift test --filter SpaceLensTests`，Expected：FAIL
- [ ] **Step 3：实现**
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：实现 `SpaceLensView`**：
  - 顶部是面包屑，默认从家目录开始
  - 左边用 Swift Charts 的 `SectorMark(angle:innerRadius: .ratio(0.5))` 画环形图，右边是同样数据的列表
  - 点能进入的扇区或行就进下一层，已经算过的层缓存在视图模型里
  - 右键或按钮：在 Finder 中显示、移到废纸篓（走 `ManualDeleteConfirm` 和 `Cleaner(.manual)`）、iCloud 文件可以"移除下载"
  - 底部显示 `N 个位置无权限，已跳过`
- [ ] **Step 6：验证**：在真实家目录下打开空间透视，**只看不删**，核对 `Library` 是最大的一块，往下点能看到 `Application Support/Google` 约 16G。
- [ ] **Step 7：Commit** `"space lens"`

---

### Task 14：应用卸载

**Files：** Create `Uninstall/LeftoverFinder.swift`、`Views/UninstallView.swift`；Test `LeftoverFinderTests.swift`

**Interfaces：**
- Consumes：`InstalledApp`、`InstalledApps.scan` 和 `lastUsedDate`、`ProtectionPolicy`、`Cleaner`、`Permissions.appManagementSettings`
- Produces：
```swift
public struct Leftover: Identifiable, Hashable, Sendable {
  public enum Match: Sendable { case bundleID, name }
  public var url: URL; public var bytes: Int64; public var match: Match; public var protection: Protection; public var id: URL { url }
  public var isDefaultSelected: Bool }          // match == .bundleID && protection == .none
public struct LeftoverFinder: Sendable { public init(home: URL)
  public func leftovers(for app: InstalledApp, policy: ProtectionPolicy) -> [Leftover] }
public enum UninstallFailureHint: Sendable { case ownedByRoot, needsAppManagement, other(String)
  public static func classify(_ error: Error, appURL: URL) -> UninstallFailureHint }
// 根据 NSCocoaErrorDomain 513 或 POSIX EPERM/EACCES，再加上 .fileOwnerAccountID == 0 来判断
```
匹配规则（设计 §8.5）：
- 搜索的目录：`~/Library/` 下的 `Application Support`、`Caches`、`Preferences`、`Containers`、`Group Containers`、`Saved Application State`、`HTTPStorages`、`WebKit`、`Logs`、`LaunchAgents`
- 对每个直接子项的名字 n 做比较，不区分大小写，B 是应用的 bundle ID：
  - 算 bundleID 匹配：`n == B`、`n == B + ".plist"`、`n == B + ".savedState"`、`n.hasPrefix(B + ".")`；在 Group Containers 里还有 `n.hasSuffix("." + B)`；在 LaunchAgents 里还有 `n.hasPrefix(B)`
  - 算名字匹配：`n == 应用名`，而且应用名至少 3 个字符
- 列表里不显示 Apple 自己的应用

- [ ] **Step 1：写失败的测试**
```swift
@Test func bundleIDMatchesAcrossLibraryDirs()
// 给 com.foo.App 准备：AppSupport/com.foo.App、Preferences/com.foo.App.plist、Saved Application State/com.foo.App.savedState、
//   Group Containers/TEAM123.com.foo.App、Containers/com.foo.App
// 断言：5 项都是 .bundleID，并且都是默认勾选
@Test func nameMatchNotSelected()          // AppSupport/FooApp，应用名是 "FooApp" → .name，不勾选
@Test func similarPrefixIgnored()          // AppSupport/com.foo.AppOther 不算匹配
@Test func softLeftoverNotSelected()       // 通过 extraSoftPaths 标为 soft 的残留 → isDefaultSelected == false
@Test func classifiesRootOwnedFailure()    // 构造一个 NSCocoaErrorDomain 513 错误，配上 owner == 0 的路径 → .ownedByRoot
```
- [ ] **Step 2：运行** `swift test --filter LeftoverFinderTests`，Expected：FAIL
- [ ] **Step 3：实现**
- [ ] **Step 4：运行**，Expected：PASS
- [ ] **Step 5：实现 `UninstallView`**：
  - 应用列表显示图标、名称、大小（`DiskUsage` 测 `.app`，后台并发测量）、最后使用时间，可以按大小或最后使用时间排序
  - 选中一个应用后，右边列出 `.app` 本身（始终勾选）和它的残留（按 `isDefaultSelected` 预勾），合计大小随勾选变化
  - 应用正在运行时，先要求退出
  - 点"卸载"后，以 `.uninstall` 调 `Cleaner`
  - `.app` 删除失败时按 `UninstallFailureHint` 提示：
    - `.ownedByRoot`：`这个应用属于系统管理员（通常是 App Store 安装的），请在 Finder 或启动台里删除`
    - `.needsAppManagement`：`需要在"系统设置 › 隐私与安全性 › App 管理"里允许 Deep Clean`，再加一个打开设置的按钮
- [ ] **Step 6：在假家目录里验证**：卸载 `Applications/Foo.app`，核对 `.app` 和 `Library/Application Support/com.foo.Foo` 都进了 `<fixture>/.Trash`。
- [ ] **Step 7：Commit** `"app uninstaller with leftovers"`

---

### Task 15：固定签名证书、安装和交付

**Files：** Create `scripts/create-signing-cert.sh`、`README.md`（中文，写明构建、安装、授权、假家目录测试、规则在哪个文件）

- [ ] **Step 1：写 `scripts/create-signing-cert.sh`**：
  - 明确用 `/usr/bin/openssl`（LibreSSL 3.3.6，避开 Homebrew 的 OpenSSL 3），配一个临时 config：`CN=Deep Clean Local Signing`、`basicConstraints=critical,CA:false`、`keyUsage=critical,digitalSignature`、`extendedKeyUsage=critical,codeSigning`，有效期 3650 天
  - 导出成 p12，用 `security import … -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign` 导入
  - 证书的 PEM 保存到 `~/Library/Application Support/Deep Clean/signing-cert.pem`，其他临时文件删掉
  - 如果证书已经存在，直接退出，什么都不做
- [ ] **Step 2：⛔ 检查点。这一步会改用户的钥匙串**（设计 §5 要求先问）。停下来问用户：`要在你的登录钥匙串里创建一个叫 "Deep Clean Local Signing" 的自签名代码签名证书吗？`。用户同意后再运行脚本。
- [ ] **Step 3：验证签名**：运行 `scripts/build-app.sh`，Expected：
  - 没有 ad-hoc 警告
  - `codesign -dr - "/Applications/Deep Clean.app"` 输出的 designated requirement 里有 `certificate leaf = H"…"`
  - 重新编译一次，这个 requirement 不变
  - 如果 codesign 因为证书不受信任而拒绝签名，就告诉用户自己执行 `security add-trusted-cert -p codeSign -k ~/Library/Keychains/login.keychain-db "~/Library/Application Support/Deep Clean/signing-cert.pem"`（会要求输入密码），然后再验证一次
- [ ] **Step 4：交给用户授权**：请用户在"系统设置 › 隐私与安全性"里给 `Deep Clean` 打开"完全磁盘访问权限"和"App 管理"，然后重新打开应用。
- [ ] **Step 5：最终只读验收**：
  - 打开应用点智能扫描，核对概览页没有 FDA 提示；结果和 Task 6 的 dcscan 一致，另外多了 `containerCaches.*` 这些项；"废纸篓"页能显示整个废纸篓的大小
  - 不点任何清理按钮
  - 截图发给用户，告诉用户默认勾选了多少 G、需要判断的有多少 G，以及第一次清理建议先看哪几项
- [ ] **Step 6：Commit** `"signing cert script, README"`
